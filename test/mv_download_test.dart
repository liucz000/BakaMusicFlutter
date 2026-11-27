import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:baka_music/download/native_download_coordinator.dart';

import 'dart:typed_data';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/video_download.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<int> movie() {
  final bytes = <int>[];
  for (final box in {
    'ftyp': 'isom0000',
    'moov': 'fixture',
    'mdat': 'video bytes',
  }.entries) {
    final data = ascii.encode(box.value);
    bytes.addAll(
      (ByteData(4)..setUint32(0, data.length + 8)).buffer.asUint8List(),
    );
    bytes.addAll(ascii.encode(box.key));
    bytes.addAll(data);
  }
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('legacy tasks default to audio; video identity and labels survive copy/restore', () {
    final task = DownloadTask(
      id: 'mv:1',
      track: Track(providerId: 'test', id: 1, title: 'MV'),
      url: '',
      quality: '1080p_hfr',
      qualityLabel: '1080P 高帧率',
      requestedQuality: '1080p_hfr',
      isVideo: true,
      filePath: '/video.mp4',
      state: DownloadTaskState.queued,
      receivedBytes: 0,
      totalBytes: 0,
    );
    final restored = DownloadTask.fromJson(
      task.copyWith(state: DownloadTaskState.failed).toJson(),
    );
    expect(restored.isVideo, isTrue);
    expect(restored.qualityLabel, '1080P 高帧率');
    expect(restored.requestedQuality, '1080p_hfr');
    final legacy = task.toJson()
      ..remove('kind')
      ..remove('qualityLabel');
    expect(DownloadTask.fromJson(legacy).isVideo, isFalse);
  });

  test('native MV queue owns transfers, quality isolation, cancellation and persisted tasks', () async {
    HttpOverrides.global = null;
    final dir = await Directory.systemTemp.createTemp('baka-mv-download-');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (call) async => dir.path);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, null),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var slowRequests = 0;
    final slowStarted = Completer<void>();
    server.listen((request) async {
      try {
        if (request.uri.path == '/dash.m4s' ||
            request.uri.path == '/audio.m4s') {
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.add(
            await File(
              'test/fixtures/mv/${request.uri.path == '/dash.m4s' ? 'video' : 'audio'}-fragmented.mp4',
            ).readAsBytes(),
          );
        } else if (request.uri.path == '/mg.m3u8') {
          request.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          request.response.write(
            '#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\n/segment.ts\n#EXT-X-ENDLIST\n',
          );
        } else if (request.uri.path == '/segment.ts') {
          final ts = List.filled(376, 0);
          ts[0] = 0x47;
          ts[188] = 0x47;
          request.response.add(ts);
        } else if (request.uri.path == '/song') {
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
        } else {
          expect(request.headers.value('referer'), 'https://mv.test/');
          request.response.headers.contentType = ContentType('video', 'mp4');
          final payload = movie();
          request.response.contentLength = payload.length;
          if (request.uri.path == '/slow' && slowRequests++ == 0) {
            request.response.add(payload.sublist(0, 16));
            await request.response.flush();
            slowStarted.complete();
            await Future<void>.delayed(const Duration(seconds: 1));
            request.response.add(payload.sublist(16));
          } else if (request.uri.path == '/invalid') {
            request.response.add(List.filled(payload.length, 32));
          } else {
            request.response.add(payload);
          }
        }
        await request.response.close();
      } catch (_) {
        /* Cancellation can close the fixture connection. */
      }
    });
    SharedPreferences.setMockInitialValues({
      'download.directory': dir.path,
      'download.writeMetadata': false,
      'download.writeCover': false,
      'download.writeLyrics': false,
      'download.writeLyricFile': false,
    });
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin(
      'mv-download-fixture.js',
      v2Fixture(
        id: 'fixture.mvdownload',
        capabilities: ['media.video', 'media.resolve', 'auth.status'],
        metadata: {
          'supportedVideoQualities': ['1080p', '4k'],
        },
        prelude: 'let calls=[];',
        handlers:
            """media:{video:async({entity:t,quality:q})=>{calls.push([t.id,q]);return {
        url:'http://127.0.0.1:${server.port}/'+t.id,videoQuality:t.id==='fallback'?'1080p':q,
        headers:{Referer:'https://mv.test/'},mimeType:t.id==='manifest'?'application/vnd.apple.mpegurl':'video/mp4',
        availableVideoQualities:[{key:'1080p',label:'1080P'},{key:'4k',label:'4K'}]};},
        resolve:async({entity:t})=>({url:'http://127.0.0.1:${server.port}/'+(t.id==='dash.m4s'?'audio.m4s':'song')})},
        auth:{status:()=>calls}""",
      ),
    );
    final platform = bridge.pluginCatalog.single.id;
    Track track(String id) =>
        Track(providerId: platform, id: id, title: id, raw: {'mv': id});
    final service = await DownloadService.open(
      QualityResolver(bridge, preferredQuality: '128k'),
      bridge,
    );
    const high = VideoQuality(key: '4k', label: '4K');
    const normal = VideoQuality(key: '1080p', label: '1080P');
    Future<void> settle() async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (service.tasksNotifier.value.any(
        (t) =>
            t.state == DownloadTaskState.queued ||
            t.state == DownloadTaskState.downloading,
      )) {
        if (DateTime.now().isAfter(deadline)) fail('MV queue timed out');
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    expect(await service.enqueueVideo(track('good'), high), isTrue);
    expect(await service.enqueueVideo(track('good'), high), isFalse);
    expect(await service.enqueueVideo(track('good'), normal), isTrue);
    expect(await service.enqueue(track('good'), quality: '128k'), isTrue);
    await settle();
    expect(
      service.tasksNotifier.value.where(
        (t) => t.state == DownloadTaskState.completed,
      ),
      hasLength(3),
    );
    for (final task in service.tasksNotifier.value.where((t) => t.isVideo)) {
      expect(task.filePath, endsWith('.mp4'));
      expect(await File(task.filePath).readAsBytes(), movie());
      expect(task.warnings, isEmpty); // No audio tagging/lyric sidecars.
    }
    expect(await service.enqueueVideo(track('fallback'), high), isTrue);
    expect(await service.enqueueVideo(track('manifest'), high), isTrue);
    expect(await service.enqueueVideo(track('invalid'), high), isTrue);
    await settle();
    for (final id in ['fallback', 'manifest', 'invalid']) {
      expect(
        service.videoTask(track(id), '4k')!.state,
        DownloadTaskState.failed,
      );
      expect(
        File(service.videoTask(track(id), '4k')!.filePath).existsSync(),
        isFalse,
      );
    }
    expect(await service.enqueueVideo(track('slow'), high), isTrue);
    await slowStarted.future.timeout(const Duration(seconds: 5));
    final slowId = service.videoTask(track('slow'), '4k')!.id;
    await service.cancel(slowId);
    await service.retry(
      slowId,
    ); // Must wait for the cancelled generation to finish.
    await settle();
    expect(
      service.videoTask(track('slow'), '4k')!.state,
      DownloadTaskState.completed,
    );
    expect(slowRequests, 2);
    expect(
      dir.listSync().whereType<File>().where(
        (file) => file.path.endsWith('.mp4') || file.path.endsWith('.mp3'),
      ),
      hasLength(4),
    );
    expect(await service.enqueueVideo(track('dash.m4s'), high), isTrue);
    await settle();
    final muxed = service.videoTask(track('dash.m4s'), '4k')!;
    expect(muxed.state, DownloadTaskState.completed);
    final muxBytes = await File(muxed.filePath).readAsBytes();
    final muxText = latin1.decode(muxBytes);
    expect('trak'.allMatches(muxText), hasLength(2));
    expect(muxText, contains('vide'));
    expect(muxText, contains('soun'));
    final fixtures = jsonDecode(
      await File('test/fixtures/mv/plugin_sources.json').readAsString(),
    ) as List;
    for (final fixture in fixtures) {
      final raw = Map<String, dynamic>.from(fixture['source'] as Map);
      final isHls = fixture['plugin'] == 'mg';
      final video = VideoSource.fromJson({
        ...raw,
        'url':
            'http://127.0.0.1:${server.port}/${isHls ? 'mg.m3u8' : fixture['plugin']}',
        'backupUrls': <String>[],
      });
      final path = await downloadVideoFile(
        bridge: bridge,
        source: video,
        destination: '${dir.path}/contracts/${fixture['plugin']}.mp4',
        isCancelled: () => false,
        onProgress: (_, _) {},
      );
      expect(path, endsWith(isHls ? '.ts' : '.mp4'));
      expect(await File(path).length(), greaterThan(0));
    }
    await service.persistForTesting();
    final persisted = await NativeDownloadCoordinator(
      '${dir.path}/download-v2.sqlite',
    ).send('list');
    expect(
      (persisted['jobs'] as List).where((e) => e['artifactKind'] == 'video'),
      hasLength(7),
    );
    expect(
      (await bridge.callEntry(platform, 'auth.status', [{}]) as List)
          .where((e) => e[0] == 'good')
          .map((e) => e[1])
          .toSet(),
      {'1080p', '4k'},
    );
    await service.closeForTesting();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });
}
