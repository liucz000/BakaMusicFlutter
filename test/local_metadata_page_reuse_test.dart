import 'dart:async';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show IndexedArtworkLibrary, entry;
import 'support/local_collection_setup.dart';

class _Library extends IndexedArtworkLibrary {
  bool missingFirst = false;
  Completer<void>? pendingLater;

  @override
  Map<String, dynamic> index() {
    final result = super.index();
    for (final row in result['entries'] as List) {
      (row as Map)['trackId'] = 'track-${row['assetId']}';
    }
    return result;
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    metadataReads.add(List.of(ids));
    if (int.parse(ids.first) >= 50 && pendingLater != null) {
      await pendingLater!.future;
    }
    return [
      for (final id in ids)
        if (!missingFirst || id != '0') entry(id),
    ];
  }
}

Widget _host(_Library library, {bool detail = false, int revision = 0}) =>
    MiuixSystemTheme(
      child: MaterialApp(
        home: Scaffold(
          body: LocalTrackList(
            library: library,
            source: 's',
            collectionDetail: detail,
            revision: revision,
            onPlay: (_) async {},
          ),
        ),
      ),
    );

void _jump(WidgetTester tester, int index, {bool detail = false}) {
  if (detail) {
    tester
        .widget<CollectionView>(find.byType(CollectionView))
        .onAlphabeticSelect!(index);
  } else {
    tester.widget<AlphabeticRail>(find.byType(AlphabeticRail)).onSelect(index);
  }
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  for (final detail in [false, true]) {
    testWidgets('loaded page revisits do no metadata work: detail=$detail', (
      tester,
    ) async {
      final library = _Library();
      await tester.pumpWidget(_host(library, detail: detail));
      await tester.pumpAndSettle();
      final before = library.metadataReads.length;
      final tracks = detail
          ? tester.widget<CollectionView>(find.byType(CollectionView)).tracks
          : null;
      for (var i = 0; i < 20; i++) {
        _jump(tester, 0, detail: detail);
        await tester.pumpAndSettle();
      }
      final redundant = library.metadataReads.length - before;
      debugPrint(
        '20 loaded-page revisits, detail=$detail: '
        '$redundant metadata calls (${redundant * 50} requested rows)',
      );
      expect(redundant, 0);
      if (detail) {
        expect(
          tester.widget<CollectionView>(find.byType(CollectionView)).tracks,
          same(tracks),
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'later page shares pending read, reuses it and refreshes: detail=$detail',
      (tester) async {
        final library = _Library()..pendingLater = Completer<void>();
        addTearDown(() {
          if (!library.pendingLater!.isCompleted) {
            library.pendingLater!.complete();
          }
        });
        await tester.pumpWidget(_host(library, detail: detail));
        await tester.pumpAndSettle();
        for (var i = 0; i < 3; i++) {
          _jump(tester, 80, detail: detail);
          await tester.pump(const Duration(milliseconds: 100));
        }
        int laterReads() =>
            library.metadataReads.where((ids) => ids.contains('80')).length;
        expect(laterReads(), 1);
        library.pendingLater!.complete();
        await tester.pumpAndSettle();
        final loaded = laterReads();
        for (final index in [0, 80, 0, 80]) {
          _jump(tester, index, detail: detail);
          await tester.pumpAndSettle();
        }
        expect(laterReads(), loaded);
        await tester.pumpWidget(_host(library, detail: detail, revision: 1));
        await tester.pumpAndSettle();
        expect(laterReads(), greaterThan(loaded));
        final refreshed = laterReads();
        _jump(tester, 80, detail: detail);
        await tester.pumpAndSettle();
        expect(laterReads(), refreshed);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'partial pages remain retryable instead of being treated as loaded',
    (tester) async {
      final library = _Library()..missingFirst = true;
      await tester.pumpWidget(_host(library));
      await tester.pumpAndSettle();
      final before = library.metadataReads.length;
      expect(find.text(tr('读取失败，点击重试')), findsOneWidget);
      library.missingFirst = false;
      await tester.tap(find.text(tr('读取失败，点击重试')));
      await tester.pumpAndSettle();
      expect(library.metadataReads.length, before + 1);
      expect(find.text(tr('读取失败，点击重试')), findsNothing);
      _jump(tester, 0);
      await tester.pumpAndSettle();
      expect(library.metadataReads.length, before + 1);
      expect(tester.takeException(), isNull);
    },
  );
}
