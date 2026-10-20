// Opt-in offline observations, not assertions preserving known defects.
// flutter test --dart-define=BAKA_DIAGNOSE_NETWORK=true \
//   test/diagnostics/network_followup_diagnosis_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'observe partial metadata and independent lyric network lifetime',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({
        'fixture': r'''
          const axios = require('axios');
          module.exports = {
            platform: 'Followup', supportedQualities: ['flac'],
            getMusicInfo: async () => ({title: 'Updated', token: null,
              qualities: {flac: {size: 42, hash: null}},
              source: {flac: {size: 84, url: null}}}),
            getMediaSource: async t => {
              if (t.token !== 'keep' || t.qualities.flac.hash !== 'HASH'
                  || t.source.flac.url !== 'https://example.test/original') {
                throw Error('missing original source fields');
              }
              return {url: 'https://example.test/audio.flac'};
            },
            getLyric: async t => {
              await axios.get(t.api, {timeout: 10000});
              return {rawLrc: '[00:01.00]offline lyric'};
            }
          };
        ''',
      });
      final original = Track.fromJson({
        'id': 42,
        'title': 'Original',
        'token': 'keep',
        'qualities': {
          'flac': {'hash': 'HASH'},
        },
        'source': {
          'flac': {'url': 'https://example.test/original'},
        },
      }, platform: 'Followup');
      Future<bool> playable(Track track) async {
        try {
          await bridge.getMediaSource(track, quality: 'flac');
          return true;
        } catch (_) {
          return false;
        }
      }

      final before = await playable(original);
      final enriched = await bridge.getMusicInfo(original);
      final after = await playable(enriched);

      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      Socket? connection;
      var peerClosed = false;
      final ready = Completer<void>();
      final subscription = server.listen((socket) {
        connection = socket;
        var sent = false;
        final headers = <int>[];
        socket.listen(
          (bytes) {
            headers.addAll(bytes);
            if (!sent && utf8.decode(headers).contains('\r\n\r\n')) {
              sent = true;
              socket.add(
                ascii.encode(
                  'HTTP/1.1 200 OK\r\nContent-Length: 2\r\n'
                  'Connection: close\r\n\r\n',
                ),
              );
              unawaited(socket.flush().then((_) => ready.complete()));
            }
          },
          onDone: () {
            peerClosed = true;
            socket.destroy();
          },
          onError: (Object error, StackTrace stack) {
            peerClosed = true;
            socket.destroy();
          },
        );
      });
      addTearDown(() async {
        connection?.destroy();
        await subscription.cancel();
        await server.close();
      });
      final playbackToken = bridge.beginPlaybackRequest();
      final lyric = bridge
          .getLyric(
            Track(
              platform: 'Followup',
              id: 'lyric',
              title: 'Lyric',
              raw: {'api': 'http://127.0.0.1:${server.port}/lyric'},
            ),
            playbackToken: playbackToken,
          )
          .then<Object>((value) => value, onError: (Object error) => error);
      await ready.future.timeout(const Duration(seconds: 3));
      bridge.beginPlaybackRequest();
      // This is an observation window, not a production timeout or speed gain.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final retained = !peerClosed;
      if (retained) {
        connection!.add(ascii.encode('{}'));
        await connection!.flush();
        await connection!.close();
      }
      final result = await lyric.timeout(const Duration(seconds: 3));
      if (result is LyricText) expect(result.parsedLines, isNotEmpty);
      // This opt-in diagnostic emits fixture booleans, never URLs or payloads.
      // ignore: avoid_print
      print(
        jsonEncode({
          'metadata': {
            'originalPlayable': before,
            'enrichedPlayable': after,
            'qualityHashRetained':
                (enriched.raw['qualities'] as Map)['flac']['hash'] == 'HASH',
            'sourceUrlRetained':
                (enriched.raw['source'] as Map)['flac']['url'] ==
                'https://example.test/original',
            'tokenRetained': enriched.raw['token'] == 'keep',
          },
          'lyrics': {
            'socketRetainedAfterSelection': retained,
            'oldEntryCancelled':
                result is RustBridgeException &&
                result.toString().contains('superseded'),
          },
        }),
      );
    },
    skip: !const bool.fromEnvironment('BAKA_DIAGNOSE_NETWORK'),
  );
}
