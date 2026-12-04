import 'dart:async';

import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_collection_artwork.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_albums_page_test.dart' show Albums;
import 'local_track_list_test.dart' show entry;

class _Catalog extends Albums {
  _Catalog({this.collectionCount = 4});

  final int collectionCount;
  final preparing = Completer<List<LocalMetadataEntry>>();
  final metadataBatches = <List<String>>[];
  int opens = 0;
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async => [
    for (var i = 0; i < collectionCount; i++)
      LocalCollectionSummary.fromJson({
        'key': '$i',
        'sourceId': 's',
        'sourceLabel': 'Source',
        'title': 'Collection $i',
        'trackCount': 2,
        'firstAssetId': '$i',
        'relativeDirectory': 'Collection $i',
        if (kind == 'albums')
          'album': {
            'key': '$i',
            'candidate': {
              'kind': 'tagged',
              'sourceId': 's',
              'album': 'Collection $i',
              'albumArtists': <String>[],
            },
            'displayAlbum': 'Collection $i',
            'trackCount': 2,
          },
      }),
  ];
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    metadataBatches.add(List.of(ids));
    return ids.map(entry).toList();
  }

  Future<List<LocalMetadataEntry>> _prepare() {
    opens++;
    return preparing.future;
  }

  @override
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
  @override
  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
  @override
  Future<List<LocalMetadataEntry>> folderTracks(
    String source,
    String folder, {
    String? afterId,
    int limit = 50,
  }) => _prepare();
}

Future<void> _settleCatalog(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('visible artwork metadata batches respect the native ID bound', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 20000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _Catalog(collectionCount: 67);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalBrowsePage(
              embedded: true,
              library: library,
              kind: LocalBrowseKind.albums,
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );
    await _settleCatalog(tester);

    expect(library.metadataBatches.length, greaterThan(1));
    expect(
      library.metadataBatches.every((batch) => batch.length <= 64),
      isTrue,
    );
    expect(library.metadataBatches.map((batch) => batch.length), [64, 3]);
    final requested = library.metadataBatches.expand((batch) => batch).toList();
    expect(requested.toSet(), {for (var i = 0; i < 67; i++) '$i'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('category artwork metadata remains lazy while scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _Catalog(collectionCount: 67);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalBrowsePage(
              embedded: true,
              library: library,
              kind: LocalBrowseKind.albums,
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );
    await _settleCatalog(tester);

    final initiallyRequested = library.metadataBatches
        .expand((batch) => batch)
        .toSet();
    expect(initiallyRequested, isNotEmpty);
    expect(initiallyRequested.length, lessThan(67));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -20000));
    await tester.pumpAndSettle();
    await _settleCatalog(tester);

    final afterScroll = library.metadataBatches
        .expand((batch) => batch)
        .toSet();
    expect(afterScroll.length, greaterThan(initiallyRequested.length));
    expect(afterScroll, contains('66'));
    expect(tester.takeException(), isNull);
  });

  for (final kind in LocalBrowseKind.values) {
    testWidgets(
      '${kind.value} keeps rows and artwork mounted while preparing details',
      (tester) async {
        final library = _Catalog();
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: LocalBrowsePage(
                  embedded: true,
                  library: library,
                  kind: kind,
                  onPlay: (_) async {},
                ),
              ),
            ),
          ),
        );
        await _settleCatalog(tester);
        final rows = [
          for (var i = 0; i < 4; i++) find.byKey(ValueKey(('s', '$i'))),
        ];
        final rowElements = [for (final row in rows) row.evaluate().single];
        final positions = [for (final row in rows) tester.getTopLeft(row)];
        final covers = find.byType(LocalCollectionArtwork).evaluate().toList();
        expect(covers, hasLength(4));
        expect(library.metadataBatches, [
          ['0', '1', '2', '3'],
        ]);
        await tester.tap(find.text('Collection 0').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(library.opens, 1);
        expect([for (final row in rows) row.evaluate().single], rowElements);
        expect([for (final row in rows) tester.getTopLeft(row)], positions);
        expect(find.byType(LocalCollectionArtwork).evaluate().toList(), covers);
        for (final row in rows) {
          final action = find.descendant(
            of: row,
            matching: find.byType(InkWell),
          );
          expect(tester.widget<InkWell>(action).onTap, isNotNull);
        }
        await tester.tap(find.text('Collection 1').first);
        await tester.pump();
        expect(library.opens, 1);
        await tester.pumpWidget(const SizedBox());
        library.preparing.complete([]);
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
