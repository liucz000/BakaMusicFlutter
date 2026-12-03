import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';

void main() {
  test('prepared source owns one lease across its compatibility candidate', () {
    final source = MediaSource.fromJson({
      'url': 'http://127.0.0.1/primary.wav',
      '_playbackLease': 'original-owner',
      'audioInfo': {'decoder': 'rust-vorbis-pcm'},
      'compatibilitySource': {
        'url': 'http://127.0.0.1/fallback.wav',
        '_playbackLease': 'not-an-independent-owner',
      },
    });
    expect(source.playbackLease, 'original-owner');
    expect(source.compatibilitySource!.playbackLease, isNull);
    expect(source.audioInfo.containsKey('_playbackLease'), isFalse);
  });

  test(
    'string duration patterns retain exact syntax and fallback behavior',
    () {
      for (final value in [
        '',
        ' ',
        '-1',
        '+1',
        '.5',
        '1.',
        '1e3',
        '1:2.5',
        '1::2',
        '1: 2',
        '1:2:3:4',
        'NaN',
        'Infinity',
        '１２:３４',
        '١:٢',
      ]) {
        final track = Track.fromJson({
          'id': 'invalid',
          'duration': value,
          'interval': 7,
        }, providerId: 'fixture');
        expect(track.durationMs, 7000, reason: value);
      }
      for (final (value, expected) in [
        (' 01:02 ', 62000),
        ('1:2:3', 3723000),
        ('00:00', 0),
        ('001.250', 1250),
        ('2:90', 210000),
      ]) {
        final track = Track.fromJson({
          'id': 'valid',
          'duration': value,
        }, providerId: 'fixture');
        expect(track.durationMs, expected, reason: value);
      }
    },
  );

  test('batch string-duration decoding host benchmark', () {
    final samples = <int>[];
    final metadata = [
      {'id': 'a', 'duration': '04:29'},
      {'id': 'b', 'duration': '1:02:03'},
      {'id': 'c', 'duration': '269.125'},
      {'id': 'd', 'duration': 'invalid', 'durationMs': '12345'},
    ];
    for (var run = 0; run < 9; run++) {
      final watch = Stopwatch()..start();
      var total = 0;
      for (var i = 0; i < 20000; i++) {
        total += Track.fromJson(
          metadata[i % 4],
          providerId: 'fixture',
        ).durationMs!;
      }
      watch.stop();
      expect(total, 5000 * (269000 + 3723000 + 269125 + 12345));
      if (run >= 2) samples.add(watch.elapsedMicroseconds);
    }
    samples.sort();
    debugPrint('20000 string-duration tracks: ${samples[3]} us (median of 7)');
  }, skip: !const bool.fromEnvironment('BAKA_DURATION_BENCHMARK'));

  test(
    'lyric search joins artists with an ideographic comma and preserves titles',
    () {
      final track = Track(
        providerId: 'KG',
        id: '123',
        title: '測試歌曲',
        artists: ['测试歌手甲', '测试歌手乙'],
      );
      expect(track.lyricSearchArtist, '测试歌手甲、测试歌手乙');
      expect(track.lyricSearchKeyword, '测试歌手甲、测试歌手乙 - 測試歌曲');
      expect(
        Track(providerId: 'KG', id: '1', title: 'Song').lyricSearchKeyword,
        'Song',
      );
      expect(
        Track(
          providerId: 'KG',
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
        }, providerId: 'qq');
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
            'id': 'duration',
            'duration': invalid,
            'interval': 269,
          }, providerId: 'qq').durationMs,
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
      }, providerId: 'wy');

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
      }, providerId: 'test');

      expect(track.artists, ['Artist A', 'Artist B']);
      expect(track.album, 'Album');
      expect(track.durationMs, 180123);
    });
  });
}
