import 'support/local_collection_setup.dart';
import 'support/local_favorite_action.dart';

import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_artists_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library, entry;

class Artists extends Library {
  final snapshots = <(String, String)>[];
  bool tooLarge = false;
  @override
  Future<LocalPlaylistPlayback> artistPlayback(String source, String artist) {
    snapshots.add((source, artist));
    if (tooLarge) throw RustBridgeException('local_library_artist_too_large');
    return super.favoritesPlayback();
  }

  final cursors = <String?>[];
  String? selected;
  bool populated = false;
  final detailRequests = <(String, String, String?, int)>[];
  bool failPage = false;
  Completer<List<LocalArtist>>? artistPending;
  final artistSources = <String>[];
  @override
  Future<List<LocalArtist>> artistsPage(
    String source, {
    String? afterName,
    int limit = 50,
  }) async {
    cursors.add(afterName);
    artistSources.add(source);
    if (artistPending != null) return artistPending!.future;
    if (failPage) throw StateError('private/path');
    return afterName == null
        ? List.generate(
            50,
            (i) => LocalArtist.fromJson({'name': 'Artist $i', 'trackCount': 2}),
          )
        : [
            LocalArtist.fromJson({'name': 'Last artist', 'trackCount': 1}),
          ];
  }

  @override
  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) async {
    selected = artist;
    detailRequests.add((source, artist, afterId, limit));
    if (!populated) return [];
    return afterId == null
        ? List.generate(
            50,
            (i) => entry('a$i', favorite: favorites.contains('a$i')),
          )
        : [entry('last', favorite: favorites.contains('last'))];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);
  testWidgets('artist whole queue confirms cancels and rechecks source', (
    tester,
  ) async {
    final library = Artists();
    final queues = <List<Track>>[];
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalArtistsPage(
            library: library,
            source: 's',
            onPlay: (_) async {},
            onPlayQueue: (tracks) async => queues.add(tracks),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Artist 0'));
    await tester.pumpAndSettle();
    final button = collectionPlayAll();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(library.snapshots.single, ('s', 'Artist 0'));
    expect(find.textContaining('60 首歌曲，跳过 2 首'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(queues, isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始播放'));
    await tester.pumpAndSettle();
    expect(
      queues.single.map((t) => t.id),
      List.generate(60, (i) => 'track-$i'),
    );
    expect(queues.single.every((t) => t.isLocal), isTrue);
    expect(queues.single.last.raw['assetId'], '59');
    await tester.tap(button);
    await tester.pumpAndSettle();
    library.offline = true;
    await tester.tap(find.text('开始播放'));
    await tester.pumpAndSettle();
    expect(queues, hasLength(1));
    expect(find.text('本地播放失败，请检查原文件的访问状态。'), findsOneWidget);
    library.emptySnapshot = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('艺术家曲目为空或来源暂不可用，当前队列保持不变。'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    library.tooLarge = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('艺术家曲目过多，请选择单曲播放。当前队列保持不变。'));
    expect(find.text('艺术家曲目过多，请选择单曲播放。当前队列保持不变。'), findsOneWidget);
    expect(queues, hasLength(1));
  });

  testWidgets(
    'late artist snapshot cannot replace queue after category change',
    (tester) async {
      final library = Artists()
        ..snapshotPending = Completer<LocalPlaylistPlayback>();
      var plays = 0;
      Widget host(String artist) => MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalTrackList(
              library: library,
              source: 's',
              artist: artist,
              onPlay: (_) async {},
              onPlayQueue: (_) async {
                plays++;
              },
            ),
          ),
        ),
      );
      await tester.pumpWidget(host('Ann'));
      await tester.pumpAndSettle();
      await tester.tap(collectionPlayAll());
      await tester.pump();
      await tester.pumpWidget(host('Anna'));
      await tester.pumpAndSettle();
      library.snapshotPending!.completeError(StateError('private/path'));
      await tester.pumpAndSettle();
      expect(plays, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('本地播放失败，请检查原文件的访问状态。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'artist detail preserves exact category across paging favorites and playback',
    (tester) async {
      final library = Artists()..populated = true;
      final played = <Track>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalArtistsPage(
              library: library,
              source: 's',
              onPlay: (track) async => played.add(track),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Artist 0'));
      await tester.pumpAndSettle();
      expect(played, isEmpty);
      await tapCollectionText(tester, '下一页');
      await tester.pumpAndSettle();
      expect(library.detailRequests.last, ('s', 'Artist 0', 'a49', 50));

      await tapLocalFavorite(tester, '收藏');
      await tester.pumpAndSettle();
      expect(library.favorites, contains('last'));
      expect(library.detailRequests.last, ('s', 'Artist 0', 'a49', 50));
      expect(find.byTooltip('歌曲选项'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('播放'));
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(played.single.platform, Track.localPlatform);
      expect(played.single.id, 'track-last');
      expect(played.single.raw['assetId'], 'last');
      library.offline = true;
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      expect(find.text('本地播放失败，请检查原文件的访问状态。'), findsOneWidget);
      expect(library.searchRequests, isEmpty);
      expect(library.requests, isEmpty);
      expect(library.favoriteRequests, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'source and owner changes reset cursors and reject late results',
    (tester) async {
      final first = Artists();
      final second = Artists();
      Widget host(Artists library, String source) => MiuixSystemTheme(
        child: MaterialApp(
          home: LocalArtistsPage(
            library: library,
            source: source,
            onPlay: (_) async {},
          ),
        ),
      );
      await tester.pumpWidget(host(first, 'one'));
      await tester.pumpAndSettle();
      first.artistPending = Completer<List<LocalArtist>>();
      await tapCollectionText(tester, '下一页');
      await tester.pump();
      expect(first.cursors.last, 'Artist 49');
      final old = first.artistPending!;
      first.artistPending = null;
      await tester.pumpWidget(host(first, 'two'));
      await tester.pumpAndSettle();
      expect(first.artistSources.last, 'two');
      expect(first.cursors.last, isNull);
      old.complete([
        LocalArtist.fromJson({'name': 'Stale', 'trackCount': 1}),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Stale'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('上一页'),
        500,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 100,
      );
      expect(
        tester
            .widget<MiuixTextButton>(
              find.widgetWithText(MiuixTextButton, '上一页'),
            )
            .onPressed,
        isNull,
      );
      first.artistPending = Completer<List<LocalArtist>>();
      await tester.tap(find.text('刷新'));
      await tester.pump();
      await tester.pumpWidget(host(second, 'two'));
      await tester.pumpAndSettle();
      first.artistPending!.completeError(StateError('old owner'));
      await tester.pumpAndSettle();
      expect(second.cursors, [null]);
      expect(find.text('曲目读取失败，请重试。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'artist paging retries cursor and exact detail never uses search',
    (tester) async {
      final library = Artists();
      var plays = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalArtistsPage(
              library: library,
              source: 's',
              onPlay: (_) async => plays++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      library.failPage = true;
      await tapCollectionText(tester, '下一页');
      await tester.pumpAndSettle();
      expect(library.cursors.last, 'Artist 49');
      expect(find.textContaining('private/path'), findsNothing);
      library.failPage = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(library.cursors.last, 'Artist 49');
      await tester.tap(find.text('Last artist'));
      await tester.pumpAndSettle();
      expect(library.selected, 'Last artist');
      expect(find.byType(LocalTrackList), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(library.searchRequests, isEmpty);
      expect(plays, 0);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tapCollectionText(tester, '上一页');
      await tester.pumpAndSettle();
      expect(library.cursors.last, isNull);
      await tapCollectionText(tester, '下一页');
      await tester.pumpAndSettle();
      expect(library.cursors.last, 'Artist 49');
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(library.cursors.last, isNull);
      await tester.scrollUntilVisible(
        find.text('上一页'),
        500,
        scrollable: find.byType(Scrollable).first,
        maxScrolls: 100,
      );
      expect(
        tester
            .widget<MiuixTextButton>(
              find.widgetWithText(MiuixTextButton, '上一页'),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
