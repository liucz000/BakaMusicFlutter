import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_track_filter.dart';
import 'package:baka_music/rust/search_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Track _track(String title, {Object? id, List<String> artists = const []}) =>
    Track(
      providerId: 'test',
      id: id ?? (title.isEmpty ? 'empty-title' : title),
      title: title,
      artists: artists,
      album: '葉惠美 LIVE🎵',
    );

List<Track> _reference(List<Track> tracks, String query) => tracks
    .where(
      (track) =>
          query.isEmpty ||
          NativeSearchText.fold(
            '${track.title} ${track.artists.join(' ')} ${track.album ?? ''}',
          ).contains(NativeSearchText.fold(query)),
    )
    .toList();

void main() {
  test('cached searches preserve native matching and original track order', () {
    final tracks = [
      _track('後來的愛與樂', id: 7, artists: ['周杰倫']),
      _track('后来的爱与乐', id: '7', artists: ['周杰伦']),
      _track('ΣΟΣ İ I ı i Cafe\u0301 Café カタカナ'),
      _track('愛%_\\歌\u0000 LIVE🎵'),
      _track(''),
    ];
    final filter = CollectionTrackFilter();
    for (final query in [
      '后来',
      '後來',
      '後来',
      '愛与樂',
      '周杰倫',
      '周杰伦',
      '葉惠美',
      '叶惠美',
      'LIVE',
      'σος',
      'İ',
      'Cafe\u0301',
      'カタカナ',
      '%_',
      '\\',
      '\u0000',
      ' ',
      '不存在',
      '',
    ]) {
      expect(
        filter.filter(tracks, query),
        _reference(tracks, query),
        reason: query,
      );
    }
    expect(tracks[0].id, 7);
    expect(tracks[1].id, '7');
    expect(tracks[0].title, '後來的愛與樂');
  });

  test('normalizes the query once and reuses more than 2048 track texts', () {
    final folded = <String>[];
    final filter = CollectionTrackFilter(
      foldText: (text) {
        folded.add(text);
        return NativeSearchText.fold(text);
      },
    );
    final tracks = List.generate(5000, (index) => _track('愛樂$index'));
    expect(filter.filter(tracks, '愛樂'), tracks);
    expect(folded.length, tracks.length + 1);
    folded.clear();
    expect(filter.filter(tracks, '樂4999'), [tracks.last]);
    expect(folded, ['樂4999']);
    folded.clear();
    expect(filter.filter(tracks.reversed.toList(), '愛樂'), tracks.reversed);
    expect(folded, ['愛樂']);
  });

  test('deduplicates text without dropping repeated queue identities', () {
    final folded = <String>[];
    final filter = CollectionTrackFilter(
      foldText: (text) {
        folded.add(text);
        return NativeSearchText.fold(text);
      },
    );
    final tracks = [_track('愛', id: 1), _track('愛', id: '1')];
    expect(filter.filter(tracks, '愛'), tracks);
    expect(folded.length, 2);
  });

  test('invalidates removed or changed metadata on the same mutable list', () {
    final folded = <String>[];
    final filter = CollectionTrackFilter(
      foldText: (text) {
        folded.add(text);
        return NativeSearchText.fold(text);
      },
    );
    final artists = ['舊歌手'];
    final original = _track('愛', id: 1, artists: artists);
    final removed = _track('樂', id: 2);
    final tracks = [original, removed];
    filter.filter(tracks, '愛');
    artists[0] = '新歌手';
    tracks.removeLast();
    folded.clear();
    expect(filter.filter(tracks, '新歌手'), [original]);
    expect(folded.length, 2);
    expect(filter.filter(tracks, '舊歌手'), isEmpty);
    tracks.add(removed);
    folded.clear();
    expect(filter.filter(tracks, '樂'), [removed]);
    expect(folded.length, 2);
    tracks[0] = _track('替換標題', id: 1);
    expect(filter.filter(tracks, '替换'), [tracks.first]);
    expect(filter.filter(tracks, '新歌手'), isEmpty);
  });

  test('empty query returns an independent list and releases cached texts', () {
    var calls = 0;
    final filter = CollectionTrackFilter(
      foldText: (text) {
        calls++;
        return NativeSearchText.fold(text);
      },
    );
    final tracks = [_track('愛')];
    filter.filter(tracks, '愛');
    calls = 0;
    final result = filter.filter(tracks, '');
    expect(result, tracks);
    expect(identical(result, tracks), isFalse);
    expect(calls, 0);
    result.clear();
    expect(tracks, hasLength(1));
    filter.filter(tracks, '愛');
    expect(calls, 2);
    filter.filter([], '愛');
    calls = 0;
    filter.filter(tracks, '愛');
    expect(calls, 2);
  });

  test('oversized metadata remains searchable without being retained', () {
    final folded = <String>[];
    final filter = CollectionTrackFilter(
      foldText: (text) {
        folded.add(text);
        return NativeSearchText.fold(text);
      },
    );
    final tracks = [_track('愛' * 4097)];
    expect(filter.filter(tracks, '爱'), tracks);
    folded.clear();
    expect(filter.filter(tracks, '愛'), tracks);
    expect(folded.length, 2);
  });

  test('collection search host measurement', () {
    for (final count in [1000, 5000, 10000]) {
      final tracks = List.generate(count, (index) => _track('愛與樂$index'));
      final filter = CollectionTrackFilter();
      List<Track> legacy() => _reference(tracks, '爱与乐');
      List<Track> cached() => filter.filter(tracks, '爱与乐');
      for (var warmup = 0; warmup < 3; warmup++) {
        legacy();
        cached();
      }
      final before = <int>[];
      final after = <int>[];
      void measure(List<Track> Function() operation, List<int> samples) {
        final watch = Stopwatch()..start();
        final result = operation();
        watch.stop();
        samples.add(watch.elapsedMicroseconds);
        expect(result, tracks);
      }

      for (var sample = 0; sample < 7; sample++) {
        if (sample.isEven) {
          measure(legacy, before);
          measure(cached, after);
        } else {
          measure(cached, after);
          measure(legacy, before);
        }
      }
      before.sort();
      after.sort();
      debugPrint(
        'collection search $count tracks: legacy ${before[3]} us, '
        'cached ${after[3]} us (median of 7)',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_COLLECTION_SEARCH_BENCHMARK'));
}
