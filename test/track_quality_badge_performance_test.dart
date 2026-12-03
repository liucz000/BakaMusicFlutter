import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

String? _reference(Track track) {
  if (track.isLocal) {
    final value = track.raw['localQuality'];
    return const {'LQ', 'MQ', 'HQ', 'SQ', 'HR'}.contains(value)
        ? value as String
        : null;
  }
  final q = track.raw['qualities'];
  final source = track.raw['source'];
  final keys = <String>{
    if (q is Map) ...q.keys.map((k) => k.toString()),
    if (source is Map) ...source.keys.map((k) => k.toString()),
  };
  if (keys.contains('dolby')) return 'DB';
  if (keys.contains('vinyl')) return 'VN';
  if (keys.contains('hires') || keys.contains('flac24bit')) return 'HR';
  if (keys.contains('flac')) return 'SQ';
  if (keys.contains('320k')) return 'HQ';
  return null;
}

Track _track(Object? qualities, Object? source) => Track(
  providerId: 'fixture',
  id: 1,
  title: 'Song',
  raw: {'qualities': qualities, 'source': source},
);

void main() {
  test('badge priority matches every combination and distribution of keys', () {
    const keys = ['dolby', 'vinyl', 'hires', 'flac24bit', 'flac', '320k'];
    for (var mask = 0; mask < 1 << keys.length; mask++) {
      for (
        var distribution = 0;
        distribution < 1 << keys.length;
        distribution++
      ) {
        final qualities = <String, Object?>{'unknown': null};
        final source = <String, Object?>{'128k': false};
        for (var i = 0; i < keys.length; i++) {
          if (mask & (1 << i) != 0) {
            (distribution & (1 << i) != 0 ? qualities : source)[keys[i]] = null;
          }
        }
        final track = _track(qualities, source);
        expect(trackQualityBadge(track), _reference(track));
      }
    }
    for (final value in [
      null,
      false,
      'flac',
      ['dolby'],
      {1: 'dolby', 'FLAC': 1},
    ]) {
      final track = _track(value, value);
      expect(trackQualityBadge(track), _reference(track));
    }
  });

  test(
    'mutated metadata remains live and local quality follows native tiers',
    () {
      final qualities = <String, Object?>{'320k': null};
      final track = _track(qualities, {'320k': false});
      expect(trackQualityBadge(track), 'HQ');
      qualities['dolby'] = false;
      expect(trackQualityBadge(track), 'DB');
      qualities.remove('dolby');
      expect(trackQualityBadge(track), 'HQ');
      for (final quality in [
        'HR',
        'SQ',
        'HQ',
        'MQ',
        'LQ',
        'standard',
        'DB',
        'flac',
        null,
      ]) {
        final local = Track(
          providerId: Track.localProviderId,
          id: 'local',
          title: 'Local',
          raw: {
            'localQuality': quality,
            'qualities': {'dolby': true},
          },
        );
        expect(trackQualityBadge(local), _reference(local));
      }
    },
  );

  test('quality badge host benchmark', () {
    final tracks = [
      _track(null, null),
      _track({'320k': true, 'flac': true}, {'hires': true, '128k': true}),
      _track(
        {'320k': false, 'vinyl': null},
        {'dolby': false, 'flac24bit': true},
      ),
    ];
    int measure(String? Function(Track) lookup) {
      final watch = Stopwatch()..start();
      var matches = 0;
      for (var i = 0; i < 100000; i++) {
        if (lookup(tracks[i % tracks.length]) != null) matches++;
      }
      watch.stop();
      expect(matches, 66666);
      return watch.elapsedMicroseconds;
    }

    measure(_reference);
    measure(trackQualityBadge);
    final before = <int>[], after = <int>[];
    for (var i = 0; i < 7; i++) {
      if (i.isEven) {
        before.add(measure(_reference));
        after.add(measure(trackQualityBadge));
      } else {
        after.add(measure(trackQualityBadge));
        before.add(measure(_reference));
      }
    }
    before.sort();
    after.sort();
    debugPrint(
      '100000 quality badge reads: ${before[3]} -> ${after[3]} us (median of 7)',
    );
  }, skip: !const bool.fromEnvironment('BAKA_QUALITY_BADGE_BENCHMARK'));
}
