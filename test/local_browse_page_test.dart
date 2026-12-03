import 'package:baka_music/widgets/baka_pull_to_refresh.dart';

import 'dart:async';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/local_collection_setup.dart';

class BrowseLibrary extends Fake implements LocalLibraryService {
  final calls = <(String, String?)>[];
  bool failing = false;
  Completer<List<LocalCollectionSummary>>? pending;
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async {
    calls.add((kind, source));
    if (pending != null) return pending!.future;
    if (failing) throw StateError('private/path');
    return [
      for (final id in source == null ? ['a', 'b'] : [source])
        LocalCollectionSummary.fromJson({
          'key': kind == 'albums'
              ? '{"kind":"asset","sourceId":"$id","assetId":"asset-$id"}'
              : 'same',
          'title': '同名收藏',
          'sourceId': id,
          'sourceLabel': '目录 $id',
          'trackCount': 2,
          'availability': 'available',
          'firstAssetId': 'asset-$id',
          'relativeDirectory': kind == 'folders' ? 'same' : '',
          'album': kind != 'albums'
              ? null
              : {
                  'key':
                      '{"kind":"asset","sourceId":"$id","assetId":"asset-$id"}',
                  'candidate': {
                    'kind': 'asset',
                    'sourceId': id,
                    'assetId': 'asset-$id',
                  },
                  'trackCount': 2,
                  'displayAlbum': '同名收藏',
                  'displayAlbumArtists': <String>[],
                },
        }),
    ];
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async => [];
  @override
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) async => [];
  @override
  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) async => [];
  @override
  Future<List<LocalMetadataEntry>> folderTracks(
    String source,
    String folder, {
    String? afterId,
    int limit = 50,
  }) async => [];
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': '目录 $id',
    'kind': 'directory',
    'grantRef': id,
    'generation': '1',
    'availability': 'available',
  });
}

Widget host(
  BrowseLibrary library,
  LocalBrowseKind kind, {
  String? source,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: LocalBrowsePage(
        library: library,
        kind: kind,
        source: source,
        onPlay: (_) async {},
      ),
    ),
  ),
);

Future<void> _settleCatalog(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
  }
  expect(
    find.byType(LinearProgressIndicator),
    findsNothing,
    reason: 'Native catalog ordering must finish before UI assertions',
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);
  for (final kind in LocalBrowseKind.values) {
    testWidgets(
      '${kind.value} spans directories and opens exact shared collection',
      (tester) async {
        final library = BrowseLibrary();
        await tester.pumpWidget(host(library, kind));
        await _settleCatalog(tester);
        expect(library.calls, [(kind.value, null)]);
        expect(find.text('目录 a'), findsOneWidget);
        expect(find.text('目录 b'), findsOneWidget);
        final label = kind == LocalBrowseKind.folders ? 'same' : '同名收藏';
        await tester.tap(find.text(label).last);
        await _settleCatalog(tester);
        final detail = tester.widget<LocalTrackList>(
          find.byType(LocalTrackList),
        );
        expect(detail.source, 'b');
        expect(detail.collectionDetail, isTrue);
        expect(find.byType(CollectionView), findsOneWidget);
        if (kind == LocalBrowseKind.albums) {
          expect(detail.album!.candidate.sourceId, 'b');
        }
        if (kind == LocalBrowseKind.artists) expect(detail.artist, 'same');
        if (kind == LocalBrowseKind.folders) {
          expect(detail.folder!.directoryId, 'same');
        }
        await tester.binding.handlePopRoute();
        await _settleCatalog(tester);
        expect(find.text('目录 b'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'failed catalog can retry without leaking paths and scopes are forwarded',
    (tester) async {
      final library = BrowseLibrary()..failing = true;
      await tester.pumpWidget(
        host(library, LocalBrowseKind.artists, source: 'b'),
      );
      await _settleCatalog(tester);
      expect(find.textContaining('private/path'), findsNothing);
      library.failing = false;
      await tester.tap(find.text('读取失败，点击重试'));
      await _settleCatalog(tester);
      expect(library.calls, [('artists', 'b'), ('artists', 'b')]);
      expect(find.text('目录 a'), findsNothing);
      expect(find.text('目录 b'), findsOneWidget);
    },
  );

  testWidgets('late catalog cannot update a replaced owner or disposed route', (
    tester,
  ) async {
    final first = BrowseLibrary()..pending = Completer();
    final second = BrowseLibrary();
    await tester.pumpWidget(host(first, LocalBrowseKind.albums));
    await tester.pumpWidget(host(second, LocalBrowseKind.folders, source: 'b'));
    await _settleCatalog(tester);
    first.pending!.completeError(StateError('private/path'));
    await _settleCatalog(tester);
    expect(find.text('读取失败，点击重试'), findsNothing);
    expect(find.text('目录 b'), findsOneWidget);
    final pending = Completer<List<LocalCollectionSummary>>();
    second.pending = pending;
    final refreshing = tester
        .widget<BakaPullToRefresh>(find.byType(BakaPullToRefresh))
        .onRefresh();
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpWidget(const SizedBox());
    pending.complete([]);
    await refreshing;
    await _settleCatalog(tester);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 700), const Size(844, 390)]) {
      testWidgets('catalog stays usable at large type $brightness $size', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = BrowseLibrary();
        await tester.pumpWidget(
          host(
            library,
            LocalBrowseKind.albums,
            scale: 2,
            brightness: brightness,
          ),
        );
        await _settleCatalog(tester);
        expect(find.text('目录 a'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
