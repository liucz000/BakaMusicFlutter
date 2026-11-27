import 'support/v2_fixture.dart';

import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/rust/download_quality.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('FFI quality metadata and queue honor explicit quality independently of playback', () async {
    HttpOverrides.global = null;
    final dir = await Directory.systemTemp.createTemp('baka-quality-');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (call) async => dir.path);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, null),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('audio', 'mpeg');
      request.response.add([
        0x49,
        0x44,
        0x33,
        3,
        0,
        0,
        0,
        0,
        0,
        0,
        ...List.filled(1024, 0),
      ]);
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({
      'download.directory': dir.path,
      'download.writeMetadata': false,
      'download.writeLyricFile': false,
    });
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin(
      'quality-fixture.js',
      v2Fixture(
        id: 'fixture.quality',
        capabilities: ['entities.get', 'media.resolve', 'auth.status'],
        metadata: {
          'supportedQualities': ['128k', 'flac'],
        },
        prelude: 'let calls=[];',
        handlers:
            """entities:{get:async()=>({id:'wrong',qualities:{flac:{fileSize:'20971520'},'128k':{size:'3.5 MB'}}})},
      media:{resolve:async({entity:t,quality:q})=>{calls.push([t.id,q]);if(t.id==='fail')throw Error('selected quality unavailable');return {url:'http://127.0.0.1:${server.port}/song.mp3'};}},
      auth:{status:()=>calls}""",
      ),
    );
    final platform = bridge.pluginCatalog.single.id;
    Track track(String id) => Track(providerId: platform, id: id, title: id);
    final (detail, choices) = await bridge.qualityChoicesFor(track('ok'));
    expect(detail.id, 'ok');
    expect(choices.map((c) => c.value), ['flac', '128k']);
    expect(choices.first.sizeText, '20.00 MB');
    expect(choices.last.sizeText, '3.5 MB');
    final resolver = QualityResolver(bridge, preferredQuality: '128k');
    final service = await DownloadService.open(resolver, bridge);
    addTearDown(service.closeForTesting);
    expect(await service.enqueue(detail, quality: 'flac'), isTrue);
    expect(await service.enqueue(track('fail'), quality: 'flac'), isTrue);
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (service.tasksNotifier.value.any(
      (t) =>
          t.state == DownloadTaskState.queued ||
          t.state == DownloadTaskState.downloading,
    )) {
      if (DateTime.now().isAfter(deadline)) fail('queue timed out');
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final tasks = service.tasksNotifier.value;
    expect(
      tasks.firstWhere((t) => t.track.id == 'ok').state,
      DownloadTaskState.completed,
    );
    expect(tasks.firstWhere((t) => t.track.id == 'ok').quality, 'flac');
    expect(
      tasks.firstWhere((t) => t.track.id == 'fail').state,
      DownloadTaskState.failed,
    );
    expect(resolver.preferredQuality, '128k');
    final calls = await bridge.callEntry(platform, 'auth.status', [{}]) as List;
    expect(calls, hasLength(2));
    expect(calls.every((c) => c[1] == 'flac'), isTrue);
    for (final policy in [
      DownloadQualityPolicy.lower,
      DownloadQualityPolicy.higher,
    ]) {
      await service.setQualityPolicy(policy);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'download.whenQualityMissing',
        ),
        policy.name,
      );
      expect(service.settingsNotifier.value.qualityPolicy, policy);
      // A failing song in the same batch must not stop the remaining tasks.
      final batch = await service.enqueueBatch([
        track('fail'),
        track(policy.name),
        track('${policy.name}-next'),
      ], quality: '320k');
      expect(batch.queued, 3);
      final timeout = DateTime.now().add(const Duration(seconds: 15));
      while (service.tasksNotifier.value.any(
        (t) =>
            t.state == DownloadTaskState.queued ||
            t.state == DownloadTaskState.downloading,
      )) {
        if (DateTime.now().isAfter(timeout)) fail('batch timed out');
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(
        service.tasksNotifier.value
            .firstWhere((t) => t.track.id == 'fail')
            .state,
        DownloadTaskState.failed,
      );
      expect(
        service.tasksNotifier.value
            .firstWhere((t) => t.track.id == '${policy.name}-next')
            .state,
        DownloadTaskState.completed,
      );
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    await bridge.removePlugin(platform);
  });
}
