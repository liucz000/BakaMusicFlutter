import 'package:baka_music/widgets/baka_pull_to_refresh.dart';

import 'support/local_collection_setup.dart'
    show reachCollectionEnd, resetCollectionScroll;

import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/widgets/music_track_row.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';

import 'support/local_favorite_action.dart';

import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_body.dart';
import 'package:baka_music/ui/adaptive/adaptive_layout.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

LocalMetadataEntry entry(
  String id, {
  String sourceId = 's',
  bool available = true,
  bool favorite = false,
}) => LocalMetadataEntry.fromJson({
  'asset': {
    'id': id,
    'trackId': 'track-$id',
    'sourceId': sourceId,
    'available': available,
    'metadataRevision': 0,
    'observed': {'locator': 'private/$id.flac', 'size': 1, 'modifiedMs': 0},
  },
  'metadata': null,
  'stale': true,
  'favorite': favorite,
});

class Library extends Fake implements LocalLibraryService {
  String? snapshotSource;
  int browseSnapshots = 0;
  @override
  Future<LocalPlaylistPlayback> browsePlayback({
    String? source,
    String? query,
    Map<String, Object?>? scope,
  }) {
    browseSnapshots++;
    snapshotSource = (scope?['source'] as String?) ?? source;
    return favoritesPlayback(query: (scope?['query'] as String?) ?? query);
  }

  String? snapshotQuery;
  Completer<LocalPlaylistPlayback>? snapshotPending;
  bool emptySnapshot = false;
  @override
  Future<LocalPlaylistPlayback> favoritesPlayback({String? query}) async {
    snapshotQuery = query;
    if (snapshotPending != null) return snapshotPending!.future;
    return LocalPlaylistPlayback.fromJson({
      'tracks': emptySnapshot
          ? []
          : List.generate(
              60,
              (i) => {
                'asset': {
                  'id': '$i',
                  'trackId': 'track-$i',
                  'sourceId': 's',
                  'available': true,
                  'metadataRevision': 0,
                  'observed': {
                    'locator': '$i.flac',
                    'size': 1,
                    'modifiedMs': 0,
                  },
                },
                'metadata': null,
                'stale': true,
                'favorite': true,
              },
            ),
      'skipped': 2,
    });
  }

  final favorites = <String>{};
  bool favoriteFailing = false;
  Completer<void>? favoritePending;
  final favoriteRequests = <(String, String?, String?, int)>[];
  @override
  Future<LocalAsset> asset(String id) async => entry(id).asset;
  @override
  Future<Map<String, dynamic>> trackDetails(String id) async => {
    'asset': {'id': id, 'trackId': 'track-$id', 'sourceId': 's'},
    'metadata': {'fileName': '$id.flac'},
    'albumGroup': null,
  };
  @override
  Future<bool> isFavorite(String trackId) async =>
      favorites.contains(trackId.replaceFirst('track-', ''));
  @override
  Future<void> setFavorite({
    required String trackId,
    required String assetId,
    required bool favorite,
  }) async {
    if (favoritePending != null) await favoritePending!.future;
    if (favoriteFailing) throw StateError('private/path');
    if (favorite) {
      favorites.add(assetId);
    } else {
      favorites.remove(assetId);
    }
    LocalLibraryService.favoritesRevision.value++;
  }

  @override
  Future<List<LocalMetadataEntry>> favoritePage(
    String source, {
    String? query,
    String? afterId,
    int limit = 100,
  }) async {
    favoriteRequests.add((source, query, afterId, limit));
    return favorites
        .where((id) => query == null || id.contains(query))
        .map((id) => entry(id, favorite: true))
        .toList();
  }

  @override
  Future<List<LocalMetadataEntry>> allFavoritesPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) => favoritePage('all', query: query, afterId: afterId, limit: limit);
  final requests = <(String, String?, int)>[];
  final searchRequests = <(String, String, String?, int)>[];
  bool failing = false;
  bool offline = false;
  Completer<List<LocalMetadataEntry>>? pending;
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': 'Source $id',
    'kind': 'directory',
    'grantRef': 'fixture',
    'availability': offline ? 'offline' : 'available',
    'generation': '1',
  });
  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async {
    requests.add((source, afterId, limit));
    if (failing) throw StateError('private/path');
    if (pending != null) return pending!.future;
    if (source == 'other') {
      return [entry('other', favorite: favorites.contains('other'))];
    }
    if (afterId != null) return [entry('last', available: false)];
    return List.generate(
      50,
      (i) => entry('$i', favorite: favorites.contains('$i')),
    );
  }

  @override
  Future<List<LocalMetadataEntry>> searchMetadata(
    String source,
    String query, {
    String? afterId,
    int limit = 100,
  }) async {
    searchRequests.add((source, query, afterId, limit));
    if (afterId != null) return [entry('search-next', available: false)];
    return List.generate(50, (i) => entry('search-$i'));
  }
}

class IndexedArtworkLibrary extends Library {
  final coverReads = <String, int>{};
  final metadataReads = <List<String>>[];
  Completer<Map<String, dynamic>>? indexPending;
  Map<String, dynamic> index() => {
    'entries': List.generate(
      120,
      (index) => {'assetId': '$index', 'sourceId': 's', 'title': 'Song $index'},
    ),
    'sections': {'A': 0, 'B': 80},
  };
  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async =>
      indexPending == null ? index() : await indexPending!.future;
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    metadataReads.add(ids);
    return ids.map(entry).toList();
  }

  @override
  Future<String?> resolveArtwork(String id) async {
    coverReads.update(id, (count) => count + 1, ifAbsent: () => 1);
    return null;
  }
}

class PendingSearchLibrary extends Library {
  PendingSearchLibrary({required this.indexed});

  final bool indexed;
  final searches = <String, Completer<List<LocalMetadataEntry>>>{};

  List<LocalMetadataEntry> get initialRows =>
      List.generate(16, (index) => entry('initial-$index'));

  Future<List<LocalMetadataEntry>> result(String query) => searches
      .putIfAbsent(query, Completer<List<LocalMetadataEntry>>.new)
      .future;

  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async => initialRows;

  @override
  Future<List<LocalMetadataEntry>> searchMetadata(
    String source,
    String query, {
    String? afterId,
    int limit = 100,
  }) => result(query);

  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async {
    if (!indexed) throw UnimplementedError();
    final query = scope['query'] as String?;
    final rows = query == null ? initialRows : await result(query);
    return {
      'entries': [
        for (final row in rows)
          {
            'assetId': row.asset.id,
            'sourceId': row.asset.sourceId,
            'title': row.asset.id,
          },
      ],
      'sections': <String, int>{},
    };
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map(entry).toList();
}

Widget searchWorkspace(
  PendingSearchLibrary library, {
  Brightness brightness = Brightness.light,
  double scale = 1,
}) => MiuixTheme(
  data: brightness == Brightness.dark
      ? MiuixThemeData.dark()
      : MiuixThemeData.light(),
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: LocalWorkspaceShell(
      miniPlayer: const GlassDockSurface(
        child: SizedBox(height: 56, child: Text('player')),
      ),
      pageBuilder: (context, index, _) => WorkspacePageScaffold(
        title: 'Music',
        subtitle: 'Browse songs',
        compactHeader: AdaptiveLayout.of(context).searchCompactHeader,
        content: (padding) => AdaptivePageBody(
          padding: padding,
          builder: (_, insets) => Padding(
            padding: insets.copyWith(bottom: 0),
            child: LocalTrackList(
              library: library,
              source: 's',
              pinnedSearch: true,
              header: const Text('Source and categories'),
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    ),
  ),
);

class MixedFavorites extends Library {
  Completer<LocalSource>? sourcePending;
  bool revoked = false;
  @override
  Future<List<LocalMetadataEntry>> allFavoritesPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => [
    entry('a', sourceId: 'online-root', favorite: true),
    entry('b', sourceId: 'denied-root', favorite: true),
  ];
  @override
  Future<LocalSource> source(String id) async {
    if (sourcePending != null) return sourcePending!.future;
    return LocalSource.fromJson({
      'id': id,
      'label': id,
      'kind': 'directory',
      'grantRef': 'private',
      'generation': '1',
      'availability': revoked || id == 'denied-root'
          ? 'permissionRequired'
          : 'available',
    });
  }
}

class AllSourcesPagingLibrary extends AllSourcesLibrary {
  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async {
    allRequests.add((query, afterId, limit));
    if (afterId != null) {
      return [entry('last', sourceId: 'denied-root')];
    }
    return List.generate(50, (i) => entry('all-$i', sourceId: 'online-root'));
  }
}

class AllSourcesLibrary extends MixedFavorites {
  @override
  Future<LocalPlaylistPlayback> browsePlayback({
    String? source,
    String? query,
    Map<String, Object?>? scope,
  }) async => LocalPlaylistPlayback.fromJson({
    'tracks': [
      {
        'asset': {
          'id': 'a',
          'trackId': 'track-a',
          'sourceId': 'online-root',
          'available': true,
          'metadataRevision': 0,
          'observed': {'locator': 'a.flac', 'size': 1, 'modifiedMs': 0},
        },
        'metadata': null,
        'stale': true,
        'favorite': false,
      },
    ],
    'skipped': 1,
  });
  final allRequests = <(String?, String?, int)>[];
  Completer<List<LocalMetadataEntry>>? allPending;
  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async {
    allRequests.add((query, afterId, limit));
    if (allPending != null) return allPending!.future;
    if (afterId != null) return [];
    return [
      entry('a', sourceId: 'online-root'),
      entry('b', sourceId: 'denied-root'),
    ];
  }
}

Widget host(
  Library library, {
  String? source = 's',
  Future<void> Function(Track)? play,
  Future<void> Function(List<Track>, {int startIndex})? playQueue,
  int revision = 0,
  bool allSources = false,
  bool pinnedSearch = false,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: LocalTrackList(
        library: library,
        source: source,
        revision: revision,
        allSources: allSources,
        pinnedSearch: pinnedSearch,
        onPlay: play ?? (_) async {},
        onPlayQueue: playQueue,
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'short local song list refreshes by drag below workspace header',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = Library();
      final pending = Completer<void>();
      var refreshes = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalWorkspaceShell(
              miniPlayer: const SizedBox.shrink(),
              hasPlayer: false,
              pageBuilder: (context, index, _) => WorkspacePageScaffold(
                title: 'Music',
                subtitle: 'Browse songs',
                content: (padding) => AdaptivePageBody(
                  padding: padding,
                  builder: (_, insets) => Padding(
                    padding: insets.copyWith(bottom: 0),
                    child: LocalTrackList(
                      library: library,
                      source: 'other',
                      onPlay: (_) async {},
                      onRefresh: () async {
                        refreshes++;
                        await pending.future;
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final refresh = find.byType(BakaPullToRefresh);
      final list = find.descendant(
        of: refresh,
        matching: find.byType(ListView),
      );
      expect(
        tester.getRect(refresh).top,
        greaterThanOrEqualTo(
          tester.getRect(find.byType(WorkspaceTopAppBar)).bottom,
        ),
      );
      final before = tester.element(find.byType(MusicTrackTile));
      await tester.drag(list, const Offset(0, 400));
      for (var frame = 0; frame < 30 && refreshes == 0; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(refreshes, 1);
      expect(tester.element(find.byType(MusicTrackTile)), same(before));
      pending.complete();
      await tester.pump(const Duration(milliseconds: 1200));
      await tester.pumpAndSettle();
      expect(library.requests, [('other', null, 50), ('other', null, 50)]);
      expect(tester.element(find.byType(MusicTrackTile)), same(before));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'music play all snapshots the full result and requires queue confirmation',
    (tester) async {
      final library = Library();
      final queues = <List<Track>>[];
      await tester.pumpWidget(
        host(
          library,
          pinnedSearch: true,
          playQueue: (tracks, {int startIndex = 0}) async => queues.add(tracks),
        ),
      );
      await tester.pumpAndSettle();
      expect(queues, isEmpty);
      await tester.tap(find.byTooltip('播放全部'));
      await tester.pumpAndSettle();
      expect(find.textContaining('60 首歌曲，跳过 2 首'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(queues, isEmpty);
      final search = find.byKey(const ValueKey('local-library-search'));
      await tester.enterText(search, 'needle');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放搜索结果'));
      await tester.pumpAndSettle();
      expect(library.snapshotSource, 's');
      expect(library.snapshotQuery, 'needle');
      await tester.tap(find.text('开始播放'));
      await tester.pumpAndSettle();
      expect(queues.single.length, 60);
      expect(library.browseSnapshots, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving Music rejects a late play all snapshot', (tester) async {
    final library = Library()
      ..snapshotPending = Completer<LocalPlaylistPlayback>();
    var queues = 0;
    await tester.pumpWidget(
      host(
        library,
        pinnedSearch: true,
        playQueue: (_, {int startIndex = 0}) async => queues++,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('播放全部'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    library.snapshotPending!.complete(
      LocalPlaylistPlayback.fromJson({'tracks': [], 'skipped': 0}),
    );
    await tester.pumpAndSettle();
    expect(queues, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'alphabetic revisits and refresh reuse covers beyond the first page',
    (tester) async {
      final library = IndexedArtworkLibrary();
      await tester.pumpWidget(host(library));
      await tester.pumpAndSettle();
      void jump(int index) => tester
          .widget<AlphabeticRail>(find.byType(AlphabeticRail))
          .onSelect(index);
      jump(80);
      await tester.pumpAndSettle();
      expect(library.metadataReads.any((ids) => ids.contains('80')), isTrue);
      jump(0);
      await tester.pumpAndSettle();
      jump(80);
      await tester.pumpAndSettle();
      expect(library.coverReads.values.every((count) => count == 1), isTrue);
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final offset = scroll.position.pixels;
      final before = tester.element(find.byType(MusicTrackTile).first);
      library.indexPending = Completer<Map<String, dynamic>>();
      final refreshing = tester
          .widget<BakaPullToRefresh>(find.byType(BakaPullToRefresh))
          .onRefresh();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(tester.element(find.byType(MusicTrackTile).first), same(before));
      library.metadataReads.clear();
      library.indexPending!.complete(library.index());
      await tester.pumpAndSettle();
      await refreshing;
      expect(scroll.position.pixels, offset);
      expect(library.metadataReads.any((ids) => ids.contains('80')), isTrue);
      expect(tester.element(find.byType(MusicTrackTile).first), same(before));
      expect(find.text('正在读取曲目…'), findsNothing);
      expect(library.coverReads.values.every((count) => count == 1), isTrue);
    },
  );
  testWidgets('refresh retains visible songs while native rows are pending', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library));
    await tester.pumpAndSettle();
    final rows = find.byType(MusicTrackTile);
    expect(rows, findsWidgets);
    final before = tester.element(rows.first);
    library.pending = Completer<List<LocalMetadataEntry>>();
    final indicator = tester.widget<BakaPullToRefresh>(
      find.byType(BakaPullToRefresh),
    );
    final refreshing = indicator.onRefresh();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(rows, findsWidgets);
    expect(tester.element(rows.first), same(before));
    library.pending!.complete(List.generate(50, (index) => entry('$index')));
    await tester.pumpAndSettle();
    await refreshing;
    expect(tester.element(rows.first), same(before));
    expect(tester.takeException(), isNull);
  });
  for (final indexed in [true, false]) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        testWidgets(
          'pinned local search never moves across edits: $indexed $brightness $size',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.view.viewPadding = const FakeViewPadding(bottom: 24);
            addTearDown(tester.view.reset);
            final library = PendingSearchLibrary(indexed: indexed);
            await tester.pumpWidget(
              searchWorkspace(library, brightness: brightness),
            );
            await tester.pumpAndSettle();
            final search = find.byKey(const ValueKey('local-library-search'));
            final field = tester.widget<TextField>(search);
            final restingGeometry = tester.getRect(search);
            final restingPlayer = tester.getRect(find.text('player'));
            final header = find.byType(WorkspaceTopAppBar);
            expect(find.byType(MiuixSmallTopAppBar), findsNothing);
            expect(
              header,
              size.width < size.height ? findsOneWidget : findsNothing,
            );
            final headerRect = size.width < size.height
                ? tester.getRect(header)
                : null;
            await tester.tap(search);
            tester.view.viewInsets = FakeViewPadding(
              bottom: size.width < size.height ? 300 : 120,
            );
            await tester.pump();
            expect(tester.getRect(search).top, restingGeometry.top);
            expect(tester.getRect(search).height, restingGeometry.height);
            await tester.pumpAndSettle();
            final geometry = tester.getRect(search);
            final player = tester.getRect(find.text('player'));
            expect(geometry.top, restingGeometry.top);
            expect(geometry.height, restingGeometry.height);
            expect(player.top, restingPlayer.top);
            expect(player.bottom, restingPlayer.bottom);
            var retained = 'initial-0';
            for (final query in ['a', 'ab', 'abc']) {
              await tester.enterText(search, query);
              await tester.pump();
              expect(tester.getRect(search), geometry);
              expect(
                find.byKey(ValueKey('local-track-track-$retained')),
                findsOneWidget,
              );
              expect(
                tester
                    .widget<MusicTrackTile>(
                      find.byKey(ValueKey('local-track-track-$retained')),
                    )
                    .onTap,
                isNull,
              );
              await tester.pump(const Duration(milliseconds: 251));
              await tester.pump(const Duration(milliseconds: 80));
              expect(library.searches.containsKey(query), isTrue);
              expect(
                find.byKey(ValueKey('local-track-track-$retained')),
                findsOneWidget,
              );
              expect(tester.getRect(search), geometry);
              expect(tester.getRect(find.text('player')), player);
              if (headerRect != null) {
                expect(tester.getRect(header), headerRect);
              }
              library.searches[query]!.complete([entry(query)]);
              await tester.pump();
              expect(tester.getRect(search), geometry);
              await tester.pumpAndSettle();
              expect(tester.getRect(search), geometry);
              expect(
                tester.widget<TextField>(search).controller,
                same(field.controller),
              );
              expect(
                tester.widget<TextField>(search).focusNode,
                same(field.focusNode),
              );
              expect(field.focusNode!.hasFocus, isTrue);
              expect(
                find.byKey(ValueKey('local-track-track-$query')),
                findsOneWidget,
              );
              retained = query;
            }
            await tester.tap(find.byTooltip('清除'));
            await tester.pump(const Duration(milliseconds: 251));
            await tester.pumpAndSettle();
            expect(field.controller!.text, isEmpty);
            expect(tester.getRect(search), geometry);
            expect(
              find.byKey(const ValueKey('local-track-track-initial-0')),
              findsOneWidget,
            );
            await tester.enterText(search, 'missing');
            await tester.pump(const Duration(milliseconds: 251));
            await tester.pump();
            library.searches['missing']!.complete([]);
            await tester.pumpAndSettle();
            expect(find.text('没有找到匹配的歌曲'), findsOneWidget);
            expect(tester.getRect(search), geometry);
            expect(field.focusNode!.hasFocus, isTrue);
            await tester.tap(find.byTooltip('清除'));
            await tester.pump(const Duration(milliseconds: 251));
            await tester.pumpAndSettle();
            await tester.drag(find.byType(ListView), const Offset(0, -260));
            await tester.pumpAndSettle();
            if (size.width < size.height) {
              expect(tester.getRect(search).top, lessThan(geometry.top));
            } else {
              expect(tester.getRect(search), geometry);
            }
            final scrolledGeometry = tester.getRect(search);
            for (final count in [16, 1, 0]) {
              final query = 'scrolled-$count';
              await tester.enterText(search, query);
              await tester.pump(const Duration(milliseconds: 251));
              expect(tester.getRect(search), scrolledGeometry);
              library.searches[query]!.complete(
                List.generate(count, (index) => entry('$query-$index')),
              );
              await tester.pump();
              expect(tester.getRect(search), scrolledGeometry);
              await tester.pumpAndSettle();
              expect(tester.getRect(search), scrolledGeometry);
            }
            await tester.tap(find.byTooltip('清除'));
            await tester.pump(const Duration(milliseconds: 251));
            await tester.pumpAndSettle();
            expect(tester.getRect(search), scrolledGeometry);
            await tester.drag(find.byType(ListView), const Offset(0, 700));
            await tester.pumpAndSettle();
            tester.view.viewInsets = const FakeViewPadding();
            await tester.pumpAndSettle();
            expect(tester.getRect(search), restingGeometry);
            expect(tester.getRect(find.text('player')), restingPlayer);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }

  for (final indexed in [true, false]) {
    testWidgets(
      'pinned search rejects late replies and supports submit at large type: $indexed',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = PendingSearchLibrary(indexed: indexed);
        await tester.pumpWidget(searchWorkspace(library, scale: 2));
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('local-library-search'));
        final geometry = tester.getRect(search);
        await tester.enterText(search, 'old');
        await tester.pump(const Duration(milliseconds: 251));
        await tester.pump();
        await tester.enterText(search, 'new');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pump();
        library.searches['new']!.complete([entry('new')]);
        await tester.pumpAndSettle();
        library.searches['old']!.complete([entry('old')]);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('local-track-track-new')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('local-track-track-old')),
          findsNothing,
        );
        expect(tester.getRect(search), geometry);
        expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
        expect(library.searches.keys, ['old', 'new']);
        await tester.enterText(search, 'failure');
        await tester.pump(const Duration(milliseconds: 251));
        await tester.pump();
        library.searches['failure']!.completeError(StateError('private/path'));
        await tester.pumpAndSettle();
        expect(tester.getRect(search), geometry);
        expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
        expect(find.text('曲目读取失败，请重试。'), findsOneWidget);
        expect(find.textContaining('private/path'), findsNothing);
        expect(
          tester
              .widget<MusicTrackTile>(
                find.byKey(const ValueKey('local-track-track-new')),
              )
              .onTap,
          isNull,
        );
        await tester.tap(find.byTooltip('清除'));
        await tester.pump(const Duration(milliseconds: 251));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('local-track-track-initial-0')),
          findsOneWidget,
        );
        expect(tester.getRect(search), geometry);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'local song geometry matches online at large type $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        Widget frame(Widget body) => MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(body: body),
          ),
        );
        await tester.pumpWidget(
          frame(
            LocalTrackList(
              library: Library(),
              source: 'other',
              onPlay: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final localHeight = tester.getSize(find.byType(MusicTrackRow)).height;
        final localTitle = tester.widget<Text>(find.text('未读取标题'));
        expect(localTitle.maxLines, 1);
        expect(find.byTooltip('收藏'), findsNothing);
        expect(find.byTooltip('歌曲选项'), findsOneWidget);
        await tester.pumpWidget(
          frame(
            ListView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                MusicTrackTile(
                  track: Track(
                    providerId: 'online',
                    id: 'reference',
                    title: '未读取标题',
                    artists: const [],
                  ),
                  onTap: () {},
                  onMore: () {},
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getSize(find.byType(MusicTrackRow)).height, localHeight);
        expect(tester.widget<Text>(find.text('未读取标题')).style, localTitle.style);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('all-source search pages with the native asset cursor', (
    tester,
  ) async {
    final library = AllSourcesPagingLibrary();
    await tester.pumpWidget(host(library, source: null, allSources: true));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('local-library-search')),
      'shared',
    );
    await tester.pump(const Duration(milliseconds: 251));
    await tester.pumpAndSettle();
    expect(library.allRequests.last, ('shared', null, 50));
    await reachCollectionEnd(tester);
    await tester.pumpAndSettle();
    expect(library.allRequests.last, ('shared', 'all-49', 50));
    expect(find.textContaining('需要重新授予文件访问权限'), findsOneWidget);
    await resetCollectionScroll(tester);
    final refreshing = tester
        .widget<BakaPullToRefresh>(find.byType(BakaPullToRefresh))
        .onRefresh();
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpAndSettle();
    await refreshing;
    expect(library.allRequests.last, ('shared', null, 50));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'all locations preserve identities, mark offline rows and reject late searches',
    (tester) async {
      final library = AllSourcesLibrary();
      final played = <Track>[];
      await tester.pumpWidget(
        host(
          library,
          source: null,
          allSources: true,
          play: (track) async => played.add(track),
          playQueue: (tracks, {int startIndex = 0}) async =>
              played.add(tracks[startIndex]),
        ),
      );
      await tester.pumpAndSettle();
      expect(library.allRequests, [(null, null, 50)]);
      expect(find.text('全部本地音乐'), findsOneWidget);
      expect(find.textContaining('denied-root'), findsOneWidget);
      expect(find.textContaining('需要重新授予文件访问权限'), findsOneWidget);
      expect(find.text('播放全部收藏'), findsNothing);
      final buttons = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '播放',
      );
      expect(tester.widget<IconButton>(buttons.at(1)).onPressed, isNull);
      await tester.ensureVisible(buttons.first);
      await tester.tap(buttons.first);
      await tester.pumpAndSettle();
      expect(played.single.id, 'track-a');
      expect(played.single.raw['assetId'], 'a');
      final search = find.byKey(const ValueKey('local-library-search'));
      library.allPending = Completer<List<LocalMetadataEntry>>();
      await tester.enterText(search, 'pending');
      await tester.pump(const Duration(milliseconds: 260));
      expect(library.allRequests.last, ('pending', null, 50));
      await tester.pumpWidget(host(library, source: null, allSources: false));
      await tester.pumpAndSettle();
      library.allPending!.complete([entry('late')]);
      await tester.pumpAndSettle();
      expect(find.text('全部本地收藏'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('local-favorite-track-late')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('late favorites snapshot cannot play after leaving', (
    tester,
  ) async {
    final library = Library()
      ..snapshotPending = Completer<LocalPlaylistPlayback>();
    var calls = 0;
    await tester.pumpWidget(
      host(
        library,
        source: null,
        playQueue: (_, {int startIndex = 0}) async {
          calls++;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放全部收藏'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    library.snapshotPending!.complete(
      LocalPlaylistPlayback.fromJson({'tracks': [], 'skipped': 0}),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'favorites snapshot requires confirmation and includes all pages',
    (tester) async {
      final library = Library();
      final queues = <List<Track>>[];
      await tester.pumpWidget(
        host(
          library,
          source: null,
          playQueue: (tracks, {int startIndex = 0}) async {
            queues.add(tracks);
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放全部收藏'));
      await tester.pumpAndSettle();
      expect(find.textContaining('60 首歌曲，跳过 2 首'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(queues, isEmpty);
      await tester.tap(find.text('播放全部收藏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始播放'));
      await tester.pumpAndSettle();
      expect(
        queues.single.map((t) => t.id),
        List.generate(60, (i) => 'track-$i'),
      );
      expect(queues.single.every((t) => t.isLocal), isTrue);
      library.emptySnapshot = true;
      await tester.tap(find.text('播放全部收藏'));
      await tester.pumpAndSettle();
      expect(find.text('暂无可播放曲目'), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(queues, hasLength(1));
      await tester.enterText(find.byType(TextField), 'filtered');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('播放收藏结果'));
      await tester.pumpAndSettle();
      expect(library.snapshotQuery, 'filtered');
      expect(find.text('暂无可播放曲目'), findsOneWidget);
      expect(queues, hasLength(1));
    },
  );

  testWidgets('revoked source at click does not replace playback queue', (
    tester,
  ) async {
    final library = MixedFavorites();
    var plays = 0;
    await tester.pumpWidget(
      host(
        library,
        source: null,
        play: (_) async {
          plays++;
        },
      ),
    );
    await tester.pumpAndSettle();
    library.revoked = true;
    final button = find
        .byWidgetPredicate((w) => w is IconButton && w.tooltip == '播放')
        .first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(plays, 0);
    expect(find.text('本地播放失败，请检查原文件的访问状态。'), findsOneWidget);
    expect(tester.widget<IconButton>(button).onPressed, isNull);
  });
  testWidgets('leaving during source recheck prevents late playback', (
    tester,
  ) async {
    final library = MixedFavorites();
    var plays = 0;
    await tester.pumpWidget(
      host(
        library,
        source: null,
        play: (_) async {
          plays++;
        },
      ),
    );
    await tester.pumpAndSettle();
    final source = await library.source('online-root');
    library.sourcePending = Completer<LocalSource>();
    final button = find
        .byWidgetPredicate((w) => w is IconButton && w.tooltip == '播放')
        .first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    library.sourcePending!.complete(source);
    await tester.pumpAndSettle();
    expect(plays, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'global favorites check availability for each source and send stable identity',
    (tester) async {
      Track? played;
      await tester.pumpWidget(
        host(
          MixedFavorites(),
          source: null,
          play: (track) async {
            played = track;
          },
        ),
      );
      await tester.pumpAndSettle();
      final buttons = find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == '播放',
      );
      expect(tester.widget<IconButton>(buttons.at(0)).onPressed, isNotNull);
      expect(tester.widget<IconButton>(buttons.at(1)).onPressed, isNull);
      expect(find.textContaining('需要重新授予文件访问权限'), findsOneWidget);
      await tester.ensureVisible(buttons.first);
      await tester.pumpAndSettle();
      await tester.tap(buttons.first);
      await tester.pumpAndSettle();
      expect(played!.id, 'track-a');
      expect(played!.raw['assetId'], 'a');
      expect(played!.providerId, Track.localProviderId);
    },
  );

  testWidgets(
    'global favorites show source and prevent offline playback while allowing removal',
    (tester) async {
      final library = Library()..offline = true;
      library.favorites.add('saved');
      await tester.pumpWidget(host(library, source: null));
      await tester.pumpAndSettle();
      expect(find.text('全部本地收藏'), findsOneWidget);
      expect(find.textContaining('Source s'), findsOneWidget);
      expect(find.textContaining('来源离线'), findsOneWidget);
      expect(find.text('全部曲目'), findsNothing);
      expect(library.favoriteRequests.single.$1, 'all');
      final button = tester.widget<IconButton>(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '播放'),
      );
      expect(button.onPressed, isNull);
      await tapLocalFavorite(tester, '取消收藏');
      await tester.pumpAndSettle();
      expect(library.favorites, isEmpty);
      expect(find.text('这里还没有歌曲'), findsOneWidget);
    },
  );

  testWidgets(
    'pending favorite disables repeats and late failure cannot taint another source',
    (tester) async {
      final library = Library()..favoritePending = Completer<void>();
      await tester.pumpWidget(host(library));
      await tester.pumpAndSettle();
      final favorite = find.byKey(const ValueKey('local-favorite-track-0'));
      await tester.ensureVisible(favorite);
      await tapLocalFavorite(tester, '收藏', trackId: 'track-0');
      await tester.pump();
      expect(tester.widget<IconButton>(favorite).onPressed, isNull);
      await tester.pumpWidget(host(library, source: 'other'));
      await tester.pumpAndSettle();
      library.favoriteFailing = true;
      library.favoritePending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('收藏更新失败，请重试。'), findsNothing);
      expect(find.text('Source other'), findsOneWidget);
    },
  );
  testWidgets(
    'favorite persists in filtered browser, works offline and errors are inline',
    (tester) async {
      final library = Library()..offline = true;
      var played = 0;
      await tester.pumpWidget(
        host(
          library,
          source: 'other',
          play: (_) async {
            played++;
          },
        ),
      );
      await tester.pumpAndSettle();
      library.favoriteFailing = true;
      await tapLocalFavorite(tester, '收藏');
      await tester.pumpAndSettle();
      expect(find.text('收藏更新失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      expect(library.favorites, isEmpty);
      library.favoriteFailing = false;
      await tapLocalFavorite(tester, '收藏');
      await tester.pumpAndSettle();
      expect(find.byTooltip('歌曲选项'), findsOneWidget);
      expect(library.favorites, {'other'});
      await tester.pumpWidget(
        host(
          library,
          source: null,
          play: (_) async {
            played++;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(library.favoriteRequests.last, ('all', null, null, 50));
      await tester.enterText(
        find.byKey(const ValueKey('local-library-search')),
        'other',
      );
      await tester.pump(const Duration(milliseconds: 251));
      await tester.pumpAndSettle();
      expect(library.favoriteRequests.last, ('all', 'other', null, 50));
      await tapLocalFavorite(tester, '取消收藏');
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配的歌曲'), findsOneWidget);
      expect(played, 0);
    },
  );
  testWidgets(
    'bounded paging retries same cursor and sends stable local identity',
    (tester) async {
      final library = Library();
      Track? played;
      await tester.pumpWidget(
        host(
          library,
          play: (track) async {
            played = track;
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(library.requests.single, ('s', null, 50));
      await tester.tap(find.byTooltip('播放').first);
      await tester.pumpAndSettle();
      expect(played?.id, 'track-0');
      expect(played?.raw['assetId'], '0');
      expect(played?.isLocal, isTrue);
      library.failing = true;
      await reachCollectionEnd(tester);
      await tester.pumpAndSettle();
      await resetCollectionScroll(tester);
      expect(find.text('曲目读取失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      library.failing = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(library.requests.last, ('s', '49', 50));
      await reachCollectionEnd(tester);
      expect(find.text('文件缺失'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find
                  .byWidgetPredicate(
                    (w) => w is IconButton && w.tooltip == '播放',
                  )
                  .last,
            )
            .onPressed,
        isNull,
      );
      await resetCollectionScroll(tester);
      final refreshing = tester
          .widget<BakaPullToRefresh>(find.byType(BakaPullToRefresh))
          .onRefresh();
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      await refreshing;
      expect(library.requests.last, ('s', null, 50));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'old source response cannot replace new source and offline blocks play',
    (tester) async {
      final library = Library()
        ..pending = Completer<List<LocalMetadataEntry>>();
      final old = library.pending!;
      await tester.pumpWidget(host(library));
      await tester.pump();
      library.pending = null;
      library.offline = true;
      await tester.pumpWidget(host(library, source: 'other'));
      await tester.pumpAndSettle();
      old.complete([entry('old')]);
      await tester.pumpAndSettle();
      expect(find.text('Source other'), findsOneWidget);
      expect(find.textContaining('来源离线'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find
                  .byWidgetPredicate(
                    (w) => w is IconButton && w.tooltip == '播放',
                  )
                  .last,
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('search is debounced and preserves the keyset cursor', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('local-library-search')),
      'music',
    );
    await tester.pump(const Duration(milliseconds: 249));
    expect(library.searchRequests, isEmpty);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pumpAndSettle();
    expect(library.searchRequests, [('s', 'music', null, 50)]);

    await reachCollectionEnd(tester);
    await tester.pumpAndSettle();
    expect(library.searchRequests.last, ('s', 'music', 'search-49', 50));
    expect(find.text('文件缺失'), findsOneWidget);

    await resetCollectionScroll(tester);
    await tester.tap(find.byTooltip('清除'));
    await tester.pump(const Duration(milliseconds: 251));
    await tester.pumpAndSettle();
    expect(library.requests.last, ('s', null, 50));
  });

  testWidgets('play errors stay inline and 200 percent narrow layout fits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final library = Library();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: LocalTrackList(
                library: library,
                source: 'other',
                onPlay: (_) async {
                  throw StateError('private/path');
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('播放'));
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(find.text('本地播放失败，请检查原文件的访问状态。'), findsOneWidget);
    expect(find.textContaining('private/path'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
