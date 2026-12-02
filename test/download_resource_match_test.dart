import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Track track(Object id, [String provider = 'fixture']) =>
    Track(providerId: provider, id: id, title: 'Song');

DownloadTask task(Track track, {bool video = false, String? quality}) =>
    DownloadTask(
      id: 'task',
      track: track,
      url: '',
      quality: 'flac',
      filePath: '',
      state: DownloadTaskState.queued,
      receivedBytes: 0,
      totalBytes: 0,
      isVideo: video,
      requestedQuality: quality,
    );

String key(Track track, String kind, String? quality) => jsonEncode([
  track.providerId,
  normalizeEntityId(track.id),
  kind,
  if (kind == 'video') quality,
]);

void main() {
  test(
    'direct matching retains encoded identity and audio/video quality rules',
    () {
      for (final id in <Object>[1, 1.0, '1', 'a:b', 'a"b', '中文']) {
        for (final provider in ['fixture', 'other']) {
          for (final video in [false, true]) {
            for (final requested in <String?>[null, 'flac', '1080p']) {
              final stored = task(
                track(id, provider),
                video: video,
                quality: requested,
              );
              for (final candidateId in <Object>[
                1,
                1.0,
                '1',
                'a:b',
                'a"b',
                '中文',
              ]) {
                for (final kind in ['audio', 'video', 'unknown']) {
                  for (final quality in <String?>[null, 'flac', '1080p']) {
                    final candidate = track(candidateId);
                    expect(
                      stored.matchesResource(
                        candidate,
                        kind: kind,
                        quality: quality,
                      ),
                      key(stored.track, video ? 'video' : 'audio', requested) ==
                          key(candidate, kind, quality),
                    );
                  }
                }
              }
            }
          }
        }
      }
    },
  );

  test('download lookup host benchmark', () {
    final tasks = List.generate(1000, (i) => task(track(i)));
    final candidate = track(999);
    final candidateKey = key(candidate, 'audio', null);
    DownloadTask old() => tasks.firstWhere(
      (task) =>
          key(
            task.track,
            task.isVideo ? 'video' : 'audio',
            task.requestedQuality,
          ) ==
          candidateKey,
    );
    DownloadTask direct() =>
        tasks.firstWhere((task) => task.matchesResource(candidate));
    int measure(DownloadTask Function() find) {
      final watch = Stopwatch()..start();
      for (var i = 0; i < 100; i++) {
        expect(find(), same(tasks.last));
      }
      return watch.elapsedMicroseconds;
    }

    old();
    direct();
    final before = <int>[], after = <int>[];
    for (var i = 0; i < 7; i++) {
      if (i.isEven) {
        before.add(measure(old));
        after.add(measure(direct));
      } else {
        after.add(measure(direct));
        before.add(measure(old));
      }
    }
    before.sort();
    after.sort();
    debugPrint(
      '100 lookups in 1000 tasks: ${before[3]} -> ${after[3]} us (median of 7)',
    );
  }, skip: !const bool.fromEnvironment('BAKA_DOWNLOAD_LOOKUP_BENCHMARK'));
}
