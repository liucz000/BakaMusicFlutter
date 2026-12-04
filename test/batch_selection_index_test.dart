import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/rust/collection_order.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/batch_selection.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/local_collection_setup.dart';

class _CountingTrack extends Track {
  _CountingTrack(int value)
    : super(providerId: 'fixture', id: value, title: 'Song $value');

  static int identityReads = 0;
  @override
  Object? get id {
    identityReads++;
    return super.id;
  }
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  testWidgets('selection rebuilds do not rescan all song identities', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final tracks = List.generate(1000, _CountingTrack.new);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: CollectionPage(
            entity: const MusicEntity(
              providerId: 'fixture',
              kind: SearchKind.sheet,
              raw: {'id': 'indexed-selection', 'title': 'Playlist'},
            ),
            localLoader: () async => tracks,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    CollectionView view() =>
        tester.widget<CollectionView>(find.byType(CollectionView));
    view().onSelectionStart!();
    await tester.pumpAndSettle();
    _CountingTrack.identityReads = 0;
    final row = find.byType(MusicTrackTile).first;
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(view().selectedCount, 1);
    expect(view().allSelected, isFalse);
    expect(_CountingTrack.identityReads, lessThan(100));
    _CountingTrack.identityReads = 0;
    view().onSelectAll!();
    await tester.pumpAndSettle();
    expect(view().selectedCount, 1000);
    expect(view().allSelected, isTrue);
    expect(_CountingTrack.identityReads, lessThan(100));
    view().onSelectionDone!();
    await tester.pumpAndSettle();
    view().onSelectionStart!();
    await tester.pumpAndSettle();
    expect(view().selectedCount, 0);
    expect(view().allSelected, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  test(
    'index preserves typed IDs, duplicate first positions and range order',
    () {
      final tracks = [
        Track(providerId: 'one', id: 1, title: 'Number'),
        Track(providerId: 'one', id: '1', title: 'String'),
        Track(providerId: 'two', id: 1, title: 'Other source'),
        Track(providerId: 'one', id: 1, title: 'Duplicate'),
      ];
      final keys = tracks.map(NativeCollectionOrder.identity).toList();
      final index = BatchSelectionIndex(keys);
      expect(index.uniqueCount, 3);
      for (final key in [...keys, 'missing']) {
        expect(index.indexOf(key), keys.indexOf(key));
      }
      for (var start = 0; start < keys.length; start++) {
        for (var end = start; end < keys.length; end++) {
          expect(
            index.keys.getRange(start, end + 1),
            keys.sublist(start, end + 1),
          );
        }
      }
      keys.clear();
      expect(index.keys, hasLength(4));
      expect(() => index.keys.clear(), throwsUnsupportedError);
      expect(BatchSelectionIndex<String>([]).indexOf('missing'), -1);
      expect(BatchSelectionIndex<String>([]).uniqueCount, 0);
    },
  );

  test(
    'local identities include the original asset and do not retain entries',
    () {
      const keys = [('song', 'file-a'), ('song', 'file-b'), ('song', 'file-a')];
      final index = BatchSelectionIndex(keys);
      expect(index.uniqueCount, 2);
      expect(index.indexOf(('song', 'file-a')), 0);
      expect(index.indexOf(('song', 'file-b')), 1);
      expect(index.indexOf(('song', 'missing')), -1);
    },
  );

  test('frozen selection computes keys once across repeated UI queries', () {
    var visits = 0;
    final index = BatchSelectionIndex(
      Iterable.generate(10000, (i) {
        visits++;
        return 'song-$i';
      }),
    );
    expect(visits, 10000);
    for (var rebuild = 0; rebuild < 100; rebuild++) {
      expect(index.uniqueCount, 10000);
      expect(index.indexOf('song-9999'), 9999);
      expect(index.keys.last, 'song-9999');
    }
    expect(visits, 10000);
    final remaining = BatchSelectionIndex(index.keys.skip(1));
    expect(remaining.indexOf('song-0'), -1);
    expect(remaining.indexOf('song-9999'), 9998);
    expect(index.indexOf('song-0'), 0);
  });

  test('batch selection identity host measurement', () {
    for (final count in [1000, 10000]) {
      final tracks = List.generate(
        count,
        (i) => Track(providerId: 'fixture', id: i, title: 'Song $i'),
      );
      final index = BatchSelectionIndex(
        tracks.map(NativeCollectionOrder.identity),
      );
      final lastKey = NativeCollectionOrder.identity(tracks.last);
      int reference() =>
          tracks.map(NativeCollectionOrder.identity).toSet().length +
          tracks.indexWhere(
            (track) => NativeCollectionOrder.identity(track) == lastKey,
          );
      int indexed() => index.uniqueCount + index.indexOf(lastKey);
      final before = <int>[];
      final after = <int>[];
      void measure(int Function() operation, List<int> samples) {
        final watch = Stopwatch()..start();
        var result = 0;
        for (var i = 0; i < 50; i++) {
          result += operation();
        }
        watch.stop();
        expect(result, (count * 2 - 1) * 50);
        samples.add(watch.elapsedMicroseconds);
      }

      reference();
      indexed();
      for (var sample = 0; sample < 7; sample++) {
        if (sample.isEven) {
          measure(reference, before);
          measure(indexed, after);
        } else {
          measure(indexed, after);
          measure(reference, before);
        }
      }
      before.sort();
      after.sort();
      debugPrint(
        'batch selection $count songs, 50 count/endpoint queries: '
        '${before[3]} -> ${after[3]} us (median of 7, index setup excluded)',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_BATCH_SELECTION_BENCHMARK'));

  test('local range endpoint lookup host measurement', () {
    for (final count in [1000, 10000]) {
      final tracks = List.generate(
        count,
        (i) => Track(providerId: 'fixture', id: 'song-$i', title: 'Song $i'),
      );
      final index = BatchSelectionIndex<String>(
        tracks.map((track) => track.id as String),
      );
      final targetKey = tracks.last.id as String;
      final anchorKey = tracks[count ~/ 2].id as String;
      int reference() =>
          tracks.indexWhere((track) => track.id == targetKey) +
          tracks.indexWhere((track) => track.id == anchorKey);
      int indexed() => index.indexOf(targetKey) + index.indexOf(anchorKey);
      final before = <int>[];
      final after = <int>[];
      void measure(int Function() operation, List<int> samples) {
        final watch = Stopwatch()..start();
        var result = 0;
        for (var i = 0; i < 50; i++) {
          result += operation();
        }
        watch.stop();
        expect(result, ((count - 1) + (count ~/ 2)) * 50);
        samples.add(watch.elapsedMicroseconds);
      }

      reference();
      indexed();
      for (var sample = 0; sample < 7; sample++) {
        if (sample.isEven) {
          measure(reference, before);
          measure(indexed, after);
        } else {
          measure(indexed, after);
          measure(reference, before);
        }
      }
      before.sort();
      after.sort();
      debugPrint(
        'local range $count songs, 50 endpoint pairs: '
        '${before[3]} -> ${after[3]} us '
        '(median of 7, index setup excluded)',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_BATCH_SELECTION_BENCHMARK'));
}
