import 'support/v2_fixture.dart';

import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/features/mv/mv_player_page.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'MV detection matches desktop flags without confusing audio capabilities',
    () {
      Track track(Map<String, dynamic> raw) =>
          Track(providerId: 'test', id: 42, title: 'Track', raw: raw);
      for (final key in [
        'mv',
        'mvId',
        'mvid',
        'mvHash',
        'mvVid',
        'mvCopyrightId',
        'videoId',
        'is_video',
        'bvid',
      ]) {
        expect(hasMusicVideo(track({key: 123})), isTrue, reason: key);
        for (final empty in [null, false, 0, '']) {
          expect(hasMusicVideo(track({key: empty})), isFalse);
        }
      }
      expect(
        hasMusicVideo(
          track({
            'qualities': {'flac': {}},
          }),
        ),
        isFalse,
      );
    },
  );

  test(
    'Rust MV resolves plugin contract and probes HEAD, ranges and streams',
    () async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <String>[];
      server.listen((request) async {
        requests.add('${request.method} ${request.uri.path}');
        if (request.headers.value('referer') != 'https://mv.test/' ||
            request.headers.value('user-agent') != 'MVFixture') {
          request.response.statusCode = 403;
        } else if (request.uri.path == '/range' && request.method == 'HEAD') {
          request.response.statusCode = 405;
        } else if (request.uri.path == '/unknown') {
          request.response.statusCode = 403;
        } else if (request.uri.path == '/manifest') {
          request.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          request.response.contentLength = 64;
        } else if (request.uri.path == '/range') {
          expect(request.headers.value('range'), 'bytes=0-0');
          request.response.statusCode = 206;
          request.response.headers.set('content-range', 'bytes 0-0/20971520');
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.contentLength = 1;
          request.response.add([0]);
        } else {
          request.response.headers.contentType = ContentType('video', 'mp4');
          request.response.contentLength = 10485760;
        }
        await request.response.close();
      });
      addTearDown(() => server.close(force: true));
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'mv-fixture.js',
        v2Fixture(
          id: 'fixture.mv',
          capabilities: ['media.video'],
          metadata: {
            'supportedVideoQualities': ['1080p', '720p'],
          },
          handlers:
              """media:{video:async({entity:t,quality:q})=>{
          if(typeof t.id!=='number'||t.mvHash!=='private')throw Error('lost identity');
          return {url:'http://127.0.0.1:${server.port}/'+t.path,videoQuality:q,headers:{Referer:'https://mv.test/'},userAgent:'MVFixture',availableVideoQualities:[{key:'1080p',size:'10485760'},{key:'720p'}]};
        }}""",
        ),
      );
      final id = bridge.pluginCatalog.single.id;
      addTearDown(() => bridge.removePlugin(id));
      Track track(String path) => Track(
        providerId: id,
        id: 42,
        title: 'MV',
        raw: {'mvHash': 'private', 'path': path},
      );
      expect(bridge.canPlayMusicVideo(track('head')), isTrue);
      final head = await bridge.getMvSource(track('head'));
      expect(head.quality, '1080p');
      expect(head.qualities.first.sizeText, '10.0 MB');
      expect(await bridge.videoSizeText(track('head'), head), '10.0 MB');
      final ranged = await bridge.getMvSource(track('range'), quality: '720p');
      expect(await bridge.videoSizeText(track('range'), ranged), '20.0 MB');
      expect(
        requests,
        containsAll(['HEAD /head', 'HEAD /range', 'GET /range']),
      );
      final stream = await bridge.getMvSource(track('manifest'));
      expect(await bridge.videoSizeText(track('manifest'), stream), '流媒体');
      final unknown = await bridge.getMvSource(track('unknown'));
      expect(await bridge.videoSizeText(track('unknown'), unknown), '大小未知');
      await bridge.setPluginEnabled(id, false);
      expect(bridge.canPlayMusicVideo(track('head')), isFalse);
    },
  );

  testWidgets('quality sizes and long labels fit narrow and landscape sheets', (
    tester,
  ) async {
    final source = VideoSource.fromJson({
      'url': 'https://video.test/mv.mp4',
      'headers': <String, String>{},
      'backupUrls': <String>[],
      'videoQuality': '1080p',
      'availableVideoQualities': [
        {
          'key': '1080p',
          'label': '1080p 超清 超长清晰度名称 H.265',
          'sizeText': '123.4 MB',
        },
        {'key': '720p', 'label': '720p 高清', 'sizeText': '56.7 MB'},
      ],
    });
    final track = Track(providerId: 'fixture', id: 1, title: 'MV 标题');
    for (final size in [const Size(320, 640), const Size(900, 360)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: MvQualitySheet(
                key: ValueKey(size),
                track: track,
                source: source,
              ),
            ),
          ),
        ),
      );
      expect(find.text('123.4 MB'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('shared track tile renders factual MV badge beside audio badge', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await tester.runAsync(
      () => bridge.importPlugin(
        'mv-badge.js',
        v2Fixture(
          id: 'fixture.badge',
          capabilities: ['media.video'],
          handlers: 'media:{video:async()=>null}',
        ),
      ),
    );
    final id = bridge.pluginCatalog.single.id;
    final track = Track(
      providerId: id,
      id: 1,
      title: 'Title',
      raw: {
        'mv': 123,
        'qualities': {'flac': {}},
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicTrackTile(track: track, onTap: () {}),
        ),
      ),
    );
    expect(find.text('MV'), findsOneWidget);
    expect(find.text('SQ'), findsOneWidget);
    await tester.runAsync(() => bridge.setPluginEnabled(id, false));
    await tester.pump();
    expect(find.text('MV'), findsNothing);
    await tester.runAsync(() => bridge.removePlugin(id));
  });
}
