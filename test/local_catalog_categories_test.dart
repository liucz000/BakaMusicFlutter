import 'dart:async';

import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_catalog_controls.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/baka_pull_to_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Catalog extends Fake implements LocalLibraryService {
  int indexReads = 0;
  int metadataReads = 0;
  bool empty = false;
  bool failing = false;
  bool tiedCounts = false;
  Completer<List<LocalCollectionSummary>>? pending;

  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async {
    indexReads++;
    if (pending != null) return pending!.future;
    if (failing) throw StateError('catalog unavailable');
    if (empty) return [];
    return [
      for (final (name, count) in [('Zulu', 8), ('Alpha', 2), ('Middle', 5)])
        LocalCollectionSummary.fromJson({
          'key': name,
          'sourceId': 'source',
          'sourceLabel': 'Music',
          'title': name,
          'trackCount': tiedCounts ? 5 : count,
          'firstAssetId': name,
          'relativeDirectory': 'Music/$name',
        }),
    ];
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    metadataReads++;
    return [];
  }
}

Widget _host(_Catalog library, LocalBrowseKind kind, {int revision = 0}) =>
    MiuixSystemTheme(
      child: MaterialApp(
        home: Scaffold(
          body: LocalBrowsePage(
            library: library,
            kind: kind,
            embedded: true,
            revision: revision,
            onPlay: (_) async {},
          ),
        ),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  // Native ordering runs in an isolate, outside the fake widget-test clock.
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

List<String> _titles(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((text) => text.data)
    .whereType<String>()
    .where((text) => ['Alpha', 'Middle', 'Zulu'].contains(text))
    .toList();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'filter reindexes retained cards without reloading their artwork',
    (tester) async {
      final library = _Catalog();
      await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
      await _settle(tester);
      final middle = find.byKey(const ValueKey(('source', 'Middle')));
      final element = middle.evaluate().single;
      final reads = library.metadataReads;
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'middle');
      await tester.pumpAndSettle();
      expect(_titles(tester), ['Middle']);
      expect(middle.evaluate().single, same(element));
      expect(library.metadataReads, reads);
      final delegate =
          tester.widget<SliverGrid>(find.byType(SliverGrid)).delegate
              as SliverChildBuilderDelegate;
      expect(
        delegate.findChildIndexCallback!(const ValueKey(('source', 'Middle'))),
        0,
      );
      expect(
        delegate.findChildIndexCallback!(const ValueKey(('source', 'Alpha'))),
        isNull,
      );
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await tester.pumpAndSettle();
      expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
      expect(middle.evaluate().single, same(element));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'category sort reuses the index while refresh and revision read fresh data',
    (tester) async {
      final library = _Catalog();
      await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
      await _settle(tester);

      expect(library.indexReads, 1);
      final sort = tester.widget<LocalCatalogSortMenu>(
        find.byType(LocalCatalogSortMenu),
      );
      sort.onChanged('countDesc');
      await _settle(tester);

      expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
      expect(library.indexReads, 1);

      library.empty = true;
      final refresh = tester
          .widget<BakaPullToRefresh>(find.byType(BakaPullToRefresh))
          .onRefresh();
      await tester.pump(const Duration(milliseconds: 1100));
      await _settle(tester);
      await refresh;
      expect(library.indexReads, 2);
      expect(_titles(tester), isEmpty);

      library.empty = false;
      await tester.pumpWidget(
        _host(library, LocalBrowseKind.albums, revision: 1),
      );
      await _settle(tester);
      expect(library.indexReads, 3);
      expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cached category sorts retain native order for tied keys', (
    tester,
  ) async {
    final library = _Catalog()..tiedCounts = true;
    await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
    await _settle(tester);
    expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
    tester
        .widget<LocalCatalogSortMenu>(find.byType(LocalCatalogSortMenu))
        .onChanged('titleDesc');
    await _settle(tester);
    expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
    tester
        .widget<LocalCatalogSortMenu>(find.byType(LocalCatalogSortMenu))
        .onChanged('countDesc');
    await _settle(tester);
    expect(_titles(tester), ['Zulu', 'Alpha', 'Middle']);
    expect(library.indexReads, 1);
  });

  testWidgets(
    'category search starts closed and clearing empty results restores rows',
    (tester) async {
      final library = _Catalog();
      await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
      await _settle(tester);
      expect(find.byType(TextField), findsNothing);
      expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump();
      expect(_titles(tester), isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '',
      );
    },
  );

  for (final kind in LocalBrowseKind.values) {
    for (final size in [const Size(320, 700), const Size(844, 390)]) {
      testWidgets('${kind.value} grid adapts to $size at 200 percent text', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = _Catalog();
        await LocalCatalogPreferences.writeLayout(kind.value, 'grid');
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: const TextScaler.linear(2),
                ),
                child: Scaffold(
                  body: LocalBrowsePage(
                    library: library,
                    kind: kind,
                    embedded: true,
                    onPlay: (_) async {},
                  ),
                ),
              ),
            ),
          ),
        );
        await _settle(tester);
        expect(
          find.byKey(const ValueKey('local-category-grid')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey(('source', 'Zulu'))),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final scroll = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        scroll.position.jumpTo(0);
        await tester.pumpAndSettle();
        final toggle = find.byKey(
          const ValueKey('local-category-search-toggle'),
        );
        final layout = find.byKey(ValueKey('local-${kind.value}-layout'));
        final sort = find.byKey(ValueKey('local-${kind.value}-sort'));
        final count = find.byKey(const ValueKey('local-category-count'));
        expect(
          tester.getCenter(count).dx,
          lessThan(tester.getCenter(toggle).dx),
        );
        expect(
          tester.getCenter(toggle).dx,
          lessThan(tester.getCenter(layout).dx),
        );
        expect(
          tester.getCenter(layout).dx,
          lessThan(tester.getCenter(sort).dx),
        );
        expect(
          tester.getCenter(layout).dy,
          closeTo(tester.getCenter(toggle).dy, 1),
        );
        expect(
          tester.getCenter(sort).dy,
          closeTo(tester.getCenter(toggle).dy, 1),
        );
        expect(tester.getRect(sort).right, lessThanOrEqualTo(size.width));
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);
        expect(
          tester.getTopLeft(find.byType(TextField)).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(toggle).dy),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('${kind.value} layout switches and persists independently', (
      tester,
    ) async {
      final library = _Catalog();
      final defaultLayout = kind == LocalBrowseKind.folders ? 'list' : 'grid';
      final nextLayout = defaultLayout == 'grid' ? 'list' : 'grid';
      await tester.pumpWidget(_host(library, kind));
      await _settle(tester);
      final menu = tester.widget<LocalCatalogLayoutMenu>(
        find.byType(LocalCatalogLayoutMenu),
      );
      expect(menu.value, defaultLayout);
      await tester.tap(find.byKey(ValueKey('local-${kind.value}-layout')));
      await _settle(tester);
      expect(
        find.byKey(ValueKey('local-category-$nextLayout')),
        findsOneWidget,
      );
      expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
      expect(await LocalCatalogPreferences.readLayout(kind.value), nextLayout);
      for (final other in LocalBrowseKind.values.where(
        (other) => other != kind,
      )) {
        expect(
          await LocalCatalogPreferences.readLayout(other.value),
          other == LocalBrowseKind.folders ? 'list' : 'grid',
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(library, kind));
      await _settle(tester);
      expect(
        tester
            .widget<LocalCatalogLayoutMenu>(find.byType(LocalCatalogLayoutMenu))
            .value,
        nextLayout,
      );
      await tester.tap(find.byKey(ValueKey('local-${kind.value}-layout')));
      await _settle(tester);
      expect(
        find.byKey(ValueKey('local-category-$defaultLayout')),
        findsOneWidget,
      );
      expect(
        await LocalCatalogPreferences.readLayout(kind.value),
        defaultLayout,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('held catalog refresh cannot overwrite a newer saved layout', (
    tester,
  ) async {
    final library = _Catalog();
    final items = await library.collectionIndex('albums');
    await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
    await _settle(tester);
    library.pending = Completer<List<LocalCollectionSummary>>();
    await tester.pumpWidget(
      _host(library, LocalBrowseKind.albums, revision: 1),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('local-albums-layout')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump();
    expect(await LocalCatalogPreferences.readLayout('albums'), 'list');
    library.pending!.complete(items);
    await _settle(tester);
    expect(
      tester
          .widget<LocalCatalogLayoutMenu>(find.byType(LocalCatalogLayoutMenu))
          .value,
      'list',
    );
    expect(find.byKey(const ValueKey('local-category-list')), findsOneWidget);
  });

  testWidgets(
    'category order persists independently and survives page recreation',
    (tester) async {
      await LocalCatalogPreferences.write('albums', 'countDesc');
      await LocalCatalogPreferences.write('artists', 'titleDesc');
      final library = _Catalog();
      await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
      await _settle(tester);
      expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
      await tester.pumpWidget(_host(library, LocalBrowseKind.artists));
      await _settle(tester);
      expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
      final menu = tester.widget<LocalCatalogSortMenu>(
        find.byType(LocalCatalogSortMenu),
      );
      menu.onChanged('countAsc');
      await _settle(tester);
      expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
      expect(await LocalCatalogPreferences.read('artists'), 'countAsc');
      expect(await LocalCatalogPreferences.read('albums'), 'countDesc');
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(library, LocalBrowseKind.albums));
      await _settle(tester);
      expect(_titles(tester), ['Zulu', 'Middle', 'Alpha']);
    },
  );

  testWidgets('empty catalog recovers after revision and retires stale loads', (
    tester,
  ) async {
    final first = _Catalog()..pending = Completer();
    final next = _Catalog()..empty = true;
    await tester.pumpWidget(_host(first, LocalBrowseKind.folders));
    await tester.pumpWidget(_host(next, LocalBrowseKind.folders));
    await _settle(tester);
    expect(_titles(tester), isEmpty);
    next.empty = false;
    await tester.pumpWidget(_host(next, LocalBrowseKind.folders, revision: 1));
    await _settle(tester);
    first.pending!.complete([]);
    await _settle(tester);
    expect(_titles(tester), ['Alpha', 'Middle', 'Zulu']);
    expect(tester.takeException(), isNull);
  });
}
