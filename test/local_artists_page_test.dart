import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_artists_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library, entry;

class Artists extends Library {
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
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(library.detailRequests.last, ('s', 'Artist 0', 'a49', 50));
      await tester.ensureVisible(find.byTooltip('收藏'));
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(library.favorites, contains('last'));
      expect(library.detailRequests.last, ('s', 'Artist 0', 'a49', 50));
      expect(find.byTooltip('取消收藏'), findsOneWidget);
      await tester.ensureVisible(find.text('播放'));
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(played.single.platform, Track.localPlatform);
      expect(played.single.id, 'track-last');
      expect(played.single.raw['assetId'], 'last');
      library.offline = true;
      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      expect(find.text('本地播放失败，请检查文件和目录访问状态。'), findsOneWidget);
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
      await tester.tap(find.text('下一页'));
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
      await tester.tap(find.text('下一页'));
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
      await tester.tap(find.text('上一页'));
      await tester.pumpAndSettle();
      expect(library.cursors.last, isNull);
      await tester.tap(find.text('下一页'));
      await tester.pumpAndSettle();
      expect(library.cursors.last, 'Artist 49');
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      expect(library.cursors.last, isNull);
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
