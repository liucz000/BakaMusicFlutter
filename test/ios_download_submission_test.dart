import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;

class _Resolver extends QualityResolver {
  _Resolver(super.bridge, this.url);
  final String url;
  int calls = 0;
  @override
  Future<MediaSource> resolveOnce(Track track, String quality) async {
    calls++;
    return MediaSource(url: url, headers: {'X-App-Fixture': 'retained'});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('iOS queue downloads proxy source in-app with one resolution', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global =
        null; // Real loopback server, not widget HTTP's 400 stub.
    addTearDown(() => HttpOverrides.global = overrides);
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('baka-ios-submit-');
    final support = Directory(
      p.join(directory.path, 'Library', 'Application Support'),
    );
    final documents = Directory(p.join(directory.path, 'Documents'));
    await support.create(recursive: true);
    await documents.create();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final payload = [0x49, 0x44, 0x33, 3, ...List.filled(128, 0)];
    var requests = 0;
    String? retainedHeader;
    server.listen((request) async {
      requests++;
      retainedHeader = request.headers.value('X-App-Fixture');
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.contentLength = payload.length;
      request.response.add(payload);
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await directory.delete(recursive: true);
    });
    final calls = <MethodCall>[];
    const channel = MethodChannel('cc.baka.music/background_download');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          throw StateError('Local proxy must not enter URLSession');
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    final bridge = await RustBridge.ensure({});
    final resolver = _Resolver(
      bridge,
      'http://127.0.0.1:${server.port}/decoded',
    );
    final service = await DownloadService.openForTesting(
      resolver,
      bridge,
      iosStorage: storage,
      startQueue: true,
      useIosBackgroundDownloads: true,
    );
    await service.setPostprocessOptions(
      const DownloadPostprocessOptions(
        writeMetadata: false,
        writeCover: false,
        writeLyrics: false,
        writeLyricFile: false,
      ),
    );
    final completed = Completer<DownloadTask>();
    void onTask() {
      final tasks = service.tasksNotifier.value;
      if (tasks.isNotEmpty &&
          !completed.isCompleted &&
          [
            DownloadTaskState.completed,
            DownloadTaskState.failed,
          ].contains(tasks.single.state)) {
        completed.complete(tasks.single);
      }
    }

    service.tasksNotifier.addListener(onTask);
    addTearDown(() async {
      service.tasksNotifier.removeListener(onTask);
      await service.closeForTesting();
    });
    expect(
      await service.enqueue(
        Track(providerId: 'org.example.fixture', id: 1, title: 'song'),
        quality: '128k',
      ),
      isTrue,
    );
    final task = await completed.future.timeout(const Duration(seconds: 10));
    // Drain the queue runner's whenComplete before closing the service.
    await Future<void>.delayed(Duration.zero);
    expect(task.state, DownloadTaskState.completed, reason: task.error);
    expect(task.nativePhase, DownloadNativePhase.completed);
    expect(task.quality, '128k');
    expect(task.generation, '1');
    expect(task.error, isNull);
    expect(await File(task.filePath).readAsBytes(), payload);
    expect(resolver.calls, 1);
    expect(requests, 1);
    expect(retainedHeader, 'retained');
    expect(calls, isEmpty);
  });
}
