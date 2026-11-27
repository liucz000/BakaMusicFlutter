import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_track_filter.dart';
import 'package:baka_music/rust/search_text.dart';
import 'package:flutter_test/flutter_test.dart';

class _Member {
  _Member(this.assetId, this.title);

  final String assetId;
  String title;
  bool available = true;
}

Track _track(_Member member) => Track(
  providerId: Track.localProviderId,
  id: 'shared-track-id',
  title: member.title,
  artists: const ['歌手'],
  album: '專輯',
  raw: {'assetId': member.assetId, 'available': member.available},
);

void main() {
  test(
    'detail and playback queries preserve their exact original native matching',
    () {
      final entries = [
        for (final title in [
          'İ I i ı',
          'Cafe\u0301 Café',
          'Σ σ ς',
          '繁體音樂',
          'Straße STRASSE',
          '𠮷野家',
        ])
          _Member('asset-$title', title),
      ];
      final view = CollectionTrackView<_Member>(materialize: _track);
      for (final rawQuery in [
        ' İ ',
        'I\u0307',
        'ı',
        'CAFÉ',
        'Cafe\u0301',
        'Σ',
        'ς',
        '繁体',
        'STRASSE',
        '𠮷',
        '',
      ]) {
        for (final playback in [false, true]) {
          final query = playback
              ? rawQuery.trim()
              : rawQuery.trim().toLowerCase();
          final snapshot = view.update(
            entries: entries,
            revision: 1,
            locale: 'zh-Hans',
            query: query,
          );
          final expected = snapshot.tracks.where(
            (track) => collectionTrackMatches(track, query),
          );
          expect(
            snapshot.visibleTracks,
            expected,
            reason: 'playback=$playback; query=$rawQuery',
          );
          expect(
            snapshot.visibleEntries.map((entry) => entry.assetId),
            snapshot.visibleTracks.map((track) => track.raw['assetId']),
          );
        }
      }
    },
  );

  test('5000 members retain native folds and reuse unrelated rebuilds', () {
    var materializations = 0;
    final folds = <String>[];
    final filter = CollectionTrackFilter(
      foldText: (text) {
        folds.add(text);
        return NativeSearchText.fold(text);
      },
    );
    final view = CollectionTrackView<_Member>(
      materialize: (entry) {
        materializations++;
        return _track(entry);
      },
      filter: filter,
    );
    final entries = List.generate(
      5000,
      (index) => _Member('asset-$index', '繁體音樂$index'),
    );
    final first = view.update(
      entries: entries,
      revision: 1,
      locale: 'zh-Hans',
      query: '繁体音乐',
    );
    expect(first.visibleEntries, entries);
    expect(materializations, entries.length);
    expect(folds.length, entries.length + 1);
    folds.clear();
    for (var rebuild = 0; rebuild < 5; rebuild++) {
      final unchanged = view.update(
        entries: entries,
        revision: 1,
        locale: 'zh-Hans',
        query: '繁体音乐',
      );
      expect(unchanged, same(first));
      expect(unchanged.visibleTracks, same(first.visibleTracks));
    }
    expect(materializations, entries.length);
    expect(folds, isEmpty);

    final narrowed = view.update(
      entries: entries,
      revision: 1,
      locale: 'zh-Hans',
      query: '音乐4999',
    );
    expect(narrowed.visibleEntries, [entries.last]);
    expect(narrowed.visibleTracks.single, same(first.tracks.last));
    expect(materializations, entries.length);
    expect(folds, ['音乐4999']);

    folds.clear();
    final reversedEntries = entries.reversed.toList();
    final reordered = view.update(
      entries: reversedEntries,
      revision: 1,
      locale: 'zh-Hans',
      query: '繁体音乐',
    );
    expect(reordered.visibleEntries, reversedEntries);
    expect(reordered.visibleTracks.first, same(first.tracks.last));
    expect(materializations, entries.length);
    expect(folds, ['繁体音乐']);
  });

  test(
    'revision covers same-ID metadata, availability, order and duplicates',
    () {
      final first = _Member('original-asset', 'Old title');
      final other = _Member('other-original', 'Other title');
      final entries = [first, other, first];
      var materializations = 0;
      final view = CollectionTrackView<_Member>(
        materialize: (entry) {
          materializations++;
          return _track(entry);
        },
      );
      final original = view.update(
        entries: entries,
        revision: 1,
        locale: 'zh-Hans',
        query: '',
      );
      expect(original.visibleEntries, [first, other, first]);
      expect(original.visibleTracks.map((track) => track.raw['assetId']), [
        'original-asset',
        'other-original',
        'original-asset',
      ]);

      first.title = 'Fresh title';
      first.available = false;
      entries.setAll(0, [other, first, first]);
      final refreshed = view.update(
        entries: entries,
        revision: 2,
        locale: 'zh-Hans',
        query: 'fresh',
      );
      expect(refreshed.visibleEntries, [first, first]);
      expect(refreshed.tracks.first.title, 'Other title');
      expect(refreshed.visibleTracks.map((track) => track.title), [
        'Fresh title',
        'Fresh title',
      ]);
      expect(
        refreshed.visibleTracks.every(
          (track) => track.raw['available'] == false,
        ),
        isTrue,
      );
      expect(
        refreshed.visibleTracks.every(
          (track) => track.raw['assetId'] == 'original-asset',
        ),
        isTrue,
      );
      expect(original.tracks.first.title, 'Old title');
      expect(materializations, entries.length * 2);
      expect(
        view
            .update(
              entries: entries,
              revision: 2,
              locale: 'zh-Hans',
              query: 'old',
            )
            .visibleTracks,
        isEmpty,
      );
    },
  );

  test(
    'locale rematerializes placeholder text without changing identities',
    () {
      var locale = 'en';
      final entries = [_Member('asset', '')];
      final view = CollectionTrackView<_Member>(
        materialize: (entry) => Track(
          providerId: Track.localProviderId,
          id: 'same-id',
          title: locale == 'en' ? 'Unread title' : '未读取标题',
          raw: {'assetId': entry.assetId},
        ),
      );
      final english = view.update(
        entries: entries,
        revision: 1,
        locale: locale,
        query: 'Unread',
      );
      locale = 'zh-Hans';
      final chinese = view.update(
        entries: entries,
        revision: 1,
        locale: locale,
        query: '未读取',
      );
      expect(english.visibleTracks.single.title, 'Unread title');
      expect(chinese.visibleTracks.single.title, '未读取标题');
      expect(chinese.visibleTracks.single.raw['assetId'], 'asset');
      expect(chinese.visibleTracks.single.id, english.visibleTracks.single.id);
    },
  );

  test(
    '50000-member revision does no materialization or folding on rebuild',
    () {
      var materializations = 0, folds = 0;
      final entries = List.generate(
        50000,
        (index) => _Member('$index', 'Song $index'),
      );
      final view = CollectionTrackView<_Member>(
        materialize: (entry) {
          materializations++;
          return _track(entry);
        },
        filter: CollectionTrackFilter(
          foldText: (text) {
            folds++;
            return text.toLowerCase();
          },
        ),
      );
      final first = view.update(
        entries: entries,
        revision: 1,
        locale: 'en',
        query: 'song',
      );
      final rebuilt = view.update(
        entries: entries,
        revision: 1,
        locale: 'en',
        query: 'song',
      );
      expect(first.visibleTracks, hasLength(50000));
      expect(rebuilt, same(first));
      expect(materializations, 50000);
      expect(folds, 50001);
    },
  );
}
