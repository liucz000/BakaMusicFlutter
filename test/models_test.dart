import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'lyric search joins artists with an ideographic comma and preserves titles',
    () {
      final track = Track(
        platform: 'KG',
        id: '123',
        title: '測試歌曲',
        artists: ['测试歌手甲', '测试歌手乙'],
      );
      expect(track.lyricSearchArtist, '测试歌手甲、测试歌手乙');
      expect(track.lyricSearchKeyword, '测试歌手甲、测试歌手乙 - 測試歌曲');
      expect(
        Track(platform: 'KG', id: '1', title: 'Song').lyricSearchKeyword,
        'Song',
      );
      expect(
        Track(
          platform: 'KG',
          id: '1',
          title: 'Song',
          artists: ['Singer'],
        ).lyricSearchKeyword,
        'Singer - Song',
      );
    },
  );

  group('Track.fromJson', () {
    final cases = jsonDecode(
      File('test/fixtures/track_duration.json').readAsStringSync(),
    ) as List;
    for (final entry in cases) {
      final durationCase = entry as Map<String, dynamic>;
      test('desktop duration: ${durationCase['name']}', () {
        final metadata = Map<String, dynamic>.from(
          durationCase['metadata'] as Map,
        );
        final track = Track.fromJson({
          'id': 'song',
          ...metadata,
        }, platform: 'qq');
        expect(track.durationMs, durationCase['expectedMs']);
        for (final key in metadata.keys) {
          expect(track.toPluginJson()[key], metadata[key]);
        }
      });
    }

    test('rejects non-finite numbers and falls back to interval', () {
      for (final invalid in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        expect(
          Track.fromJson({
            'duration': invalid,
            'interval': 269,
          }, platform: 'qq').durationMs,
          269000,
        );
      }
    });

    test('normalizes LX singerList, string album and seconds', () {
      final track = Track.fromJson({
        'id': 35847388,
        'title': 'Hello',
        'artist': 'fallback',
        'singerList': [
          {'id': 46487, 'name': 'Adele'},
        ],
        'album': '25',
        'duration': 295,
      }, platform: 'wy');

      expect(track.artists, ['Adele']);
      expect(track.album, '25');
      expect(track.durationMs, 295000);
    });

    test('accepts normalized artists, album and millisecond duration', () {
      final track = Track.fromJson({
        'id': 'song',
        'name': 'Title',
        'artists': [
          {'name': 'Artist A'},
          'Artist B',
        ],
        'album': {'name': 'Album'},
        'duration_ms': 180123,
      }, platform: 'test');

      expect(track.artists, ['Artist A', 'Artist B']);
      expect(track.album, 'Album');
      expect(track.durationMs, 180123);
    });
  });
}
