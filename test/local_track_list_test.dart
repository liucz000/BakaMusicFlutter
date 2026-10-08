import 'support/local_collection_setup.dart'
    show reachCollectionEnd, resetCollectionScroll;

import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/widgets/music_track_row.dart';

import 'support/local_favorite_action.dart';

import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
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
  Future<void> Function(List<Track>)? playQueue,
  int revision = 0,
  bool allSources = false,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: LocalTrackList(
        library: library,
        source: source,
        revision: revision,
        allSources: allSources,
        onPlay: play ?? (_) async {},
        onPlayQueue: playQueue,
      ),
    ),
  ),
);

void main() {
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
                    platform: 'online',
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
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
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
          playQueue: (_) async => fail('must not use favorites snapshot'),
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
        playQueue: (_) async {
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
          playQueue: (tracks) async {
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
      expect(played!.platform, Track.localPlatform);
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
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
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
