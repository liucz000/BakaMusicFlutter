import 'package:baka_music/features/local_music/local_catalog_view.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

LocalCollectionSummary _item(
  String key, {
  String source = 's',
  String? title,
  List<String> artists = const [],
  String directory = '',
  String availability = 'available',
}) => LocalCollectionSummary.fromJson({
  'key': key,
  'sourceId': source,
  'sourceLabel': 'Music',
  'title': title ?? key,
  'trackCount': 2,
  'firstAssetId': key,
  'relativeDirectory': directory,
  'availability': availability,
  if (artists.isNotEmpty)
    'album': {
      'key': key,
      'trackCount': 2,
      'displayAlbumArtists': artists,
      'candidate': {'kind': 'tagged', 'sourceId': source},
    },
});

List<LocalCollectionSummary> _reference(
  List<LocalCollectionSummary> items,
  String query,
) => query.isEmpty
    ? items
    : items
          .where(
            (item) =>
                item.title.toLowerCase().contains(query) ||
                (item.album?.displayAlbumArtists
                        .join(' ')
                        .toLowerCase()
                        .contains(query) ??
                    false),
          )
          .toList();

void main() {
  test(
    'matches original filtering, caption flags and scoped child indices',
    () {
      final items = [
        _item('same', title: 'ALPHA'),
        _item('same', source: 'other', artists: ['Singer', 'Two']),
        _item('folder', directory: 'Music/A', availability: 'offline'),
        _item('中文', title: '音乐'),
        _item('same', title: 'duplicate'),
      ];
      final cache = LocalCatalogView();
      for (final query in ['', 'alpha', 'singer two', '音乐', 'missing', '']) {
        final expected = _reference(items, query);
        final view = cache.update(
          items: items,
          query: query,
          presentation: 'en',
          titleOf: (item) => item.title,
        );
        expect(view.items, expected);
        expect(
          view.hasAlbumArtists,
          expected.any(
            (item) => item.album?.displayAlbumArtists.isNotEmpty ?? false,
          ),
        );
        expect(
          view.hasDirectory,
          expected.any((i) => i.relativeDirectory.isNotEmpty),
        );
        expect(
          view.hasUnavailable,
          expected.any((i) => i.availability != 'available'),
        );
        for (final item in items) {
          final index = expected.indexWhere(
            (i) => (i.sourceId, i.key) == (item.sourceId, item.key),
          );
          expect(
            view.indexOf((item.sourceId, item.key)),
            index < 0 ? null : index,
          );
        }
        expect(view.indexOf(('missing', 'same')), isNull);
      }
    },
  );

  test(
    'rebuilds reuse snapshot; query, order, metadata and language invalidate',
    () {
      final cache = LocalCatalogView();
      var calls = 0;
      var unknownTitle = 'Unknown';
      String title(LocalCollectionSummary item) {
        calls++;
        return item.title.isEmpty ? unknownTitle : item.title;
      }

      var items = [_item('a', title: ''), _item('b', title: 'B')];
      LocalCatalogSnapshot update(String query, [String language = 'en']) =>
          cache.update(
            items: items,
            query: query,
            presentation: ('albums', language),
            titleOf: title,
          );
      final first = update('unknown');
      expect(first.items, [items.first]);
      calls = 0;
      for (var i = 0; i < 100; i++) {
        expect(identical(update('unknown'), first), isTrue);
      }
      expect(calls, 0);
      expect(update('b').items, [items.last]);
      unknownTitle = '未知专辑';
      expect(update('unknown', 'zh-Hans').items, isEmpty);
      expect(update('未知', 'zh-Hans').items, [items.first]);
      items = items.reversed.toList();
      expect(update('').indexOf(('s', 'a')), 1);
      items = [_item('a', availability: 'offline')];
      expect(update('').hasUnavailable, isTrue);
      expect(update('').indexOf(('s', 'b')), isNull);
      items = [];
      expect(update('').items, isEmpty);
      expect(update('').hasUnavailable, isFalse);
    },
  );

  test(
    'catalog host CPU measurement',
    () {
      // Manual timings of the original filter + retained-child lookup, excluding
      // native loading, text layout, rendering and actual device frame latency.
      for (final count in [1000, 10000, 50000]) {
        final items = [
          for (var i = 0; i < count; i++) _item('$i', title: 'Collection $i'),
        ];
        final cache = LocalCatalogView();
        LocalCatalogSnapshot update(String query) => cache.update(
          items: items,
          query: query,
          presentation: 'en',
          titleOf: (item) => item.title,
        );
        final samples = [<int>[], <int>[]];
        var checksum = 0;
        for (var round = 0; round < 13; round++) {
          for (var slot = 0; slot < 2; slot++) {
            final variant = (round + slot) % 2;
            // Alternate cold query changes and unchanged layout/theme rebuilds.
            update('collection');
            final timer = Stopwatch()..start();
            for (var rebuild = 0; rebuild < 20; rebuild++) {
              if (variant == 0) {
                final visible = _reference(items, 'collection');
                for (var offset = 1; offset <= 24; offset++) {
                  final target = items[count - offset];
                  checksum += visible.indexWhere(
                    (item) =>
                        (item.sourceId, item.key) ==
                        (target.sourceId, target.key),
                  );
                }
                checksum += visible.any((i) => i.availability != 'available')
                    ? 1
                    : 0;
              } else {
                final view = update('collection');
                for (var offset = 1; offset <= 24; offset++) {
                  checksum += view.indexOf(('s', '${count - offset}'))!;
                }
                checksum += view.hasUnavailable ? 1 : 0;
              }
            }
            timer.stop();
            if (round >= 3) samples[variant].add(timer.elapsedMicroseconds);
          }
        }
        for (final sample in samples) {
          sample.sort();
        }
        debugPrint(
          'catalog items=$count, 20 unchanged rebuilds / 24 child lookups: '
          'original=${samples[0][5]}us cached=${samples[1][5]}us',
        );
        expect(checksum, greaterThan(0));
        // Include a changed-query comparison to expose the cost of building
        // the position map; no timing thresholds in CI.
        final referenceTimer = Stopwatch()..start();
        final expected = _reference(items, 'collection 9');
        referenceTimer.stop();
        final timer = Stopwatch()..start();
        final cold = update('collection 9');
        timer.stop();
        expect(cold.items, expected);
        debugPrint(
          'catalog items=$count, changed query: '
          'original=${referenceTimer.elapsedMicroseconds}us '
          'indexed=${timer.elapsedMicroseconds}us',
        );
      }
    },
    skip: const bool.fromEnvironment('CATALOG_BENCHMARK')
        ? false
        : 'manual host timing',
  );
}
