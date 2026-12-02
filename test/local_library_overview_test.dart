import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/features/local_music/local_collection_artwork.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/library/library_stat_card.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';

import 'support/local_collection_setup.dart';

class Covers extends Fake implements LocalLibraryService {
  final resolved = <String>[];
  @override
  Future<String?> resolveArtwork(String assetId) async {
    resolved.add(assetId);
    return null;
  }
}

class OverviewLibrary extends Covers {
  OverviewLibrary({this.items = const []});

  final List<LocalPlaylist> items;

  @override
  Future<int> favoriteCount() async => 0;

  @override
  Future<List<LocalPlaylist>> playlists({
    String? afterId,
    int limit = 50,
  }) async => items;

  @override
  Future<List<LocalPlaylistEntry>> playlistPage(
    String id, {
    String afterPosition = '0',
    int limit = 50,
  }) async => [];
}

LocalMetadataEntry member(String id) => LocalMetadataEntry.fromJson({
  'asset': {
    'id': id,
    'trackId': 'track-$id',
    'sourceId': 's',
    'locator': id,
    'available': true,
    'metadataRevision': 1,
    'observed': {'locator': id, 'size': 10, 'modifiedMs': 1},
  },
  'metadata': null,
  'stale': false,
  'favorite': false,
});
void main() {
  setUpAll(initializeLocalCollectionPlayer);
  for (final populated in [false, true]) {
    testWidgets('library overview has no alphabetic rail: $populated', (
      tester,
    ) async {
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalPlaylistsPage(
              root: true,
              library: OverviewLibrary(
                items: populated
                    ? [
                        LocalPlaylist.fromJson({
                          'id': 'overview-playlist',
                          'title': 'Weekend',
                          'trackCount': 0,
                        }),
                      ]
                    : [],
              ),
              onPlay: (_) async {},
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlphabeticRail), findsNothing);
      expect(find.byIcon(Icons.sort_by_alpha), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(find.byTooltip(tr('刷新')), findsNothing);
      expect(find.byTooltip(tr('创建歌单')), findsOneWidget);
      expect(find.byType(LibraryStatCard), findsWidgets);
      if (populated) {
        await tester.scrollUntilVisible(
          find.text('Weekend'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Weekend'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
  test('local overview history and totals exclude online records', () async {
    final library = await LibraryService.open();
    final local = Track.fromJson({
      'id': 'local-ui',
      'title': 'Original song',
      'assetId': 'asset-ui',
    }, providerId: Track.localProviderId);
    final online = Track.fromJson({
      'id': 'remote-ui',
      'title': 'Online song',
    }, providerId: 'fixture-online');
    final historyRevision = LibraryService.historyRevision.value;
    final listeningRevision = LibraryService.listeningRevision.value;
    await library.recordPlayed(local);
    await library.recordPlayed(online);
    expect(LibraryService.historyRevision.value, historyRevision + 2);
    await library.recordPlayStarted(local);
    await library.recordPlayStarted(online);
    await library.recordPlayStarted(online);
    await library.addListenedDuration(local, 61000);
    await library.addListenedDuration(online, 300000);
    expect(LibraryService.historyRevision.value, historyRevision + 2);
    expect(LibraryService.listeningRevision.value, listeningRevision + 7);
    expect((await library.history(localOnly: true)).map((t) => t.id), [
      'local-ui',
    ]);
    expect((await library.history()).length, 2);
    final stats = await library.listeningStatsSummary(localOnly: true);
    expect(stats.totalPlayCount, 1);
    expect(stats.totalListenedMs, 61000);
    expect(stats.uniqueTrackCount, 1);
    expect(stats.topTrack?.id, 'local-ui');
    expect((await library.listeningStatsSummary()).totalPlayCount, 3);
  });
  test(
    'local history persists resolved presentation and original identity',
    () async {
      final library = await LibraryService.open();
      final track = Track(
        providerId: Track.localProviderId,
        id: 'with-cover',
        title: 'Resolved title',
        artists: ['Artist'],
        album: 'Album',
        artwork: 'file:///artwork/cache.jpg',
        raw: {'assetId': 'original-asset'},
      );
      await library.recordPlayed(track);
      final stored = (await library.history(localOnly: true)).first;
      expect(stored.id, track.id);
      expect(stored.title, track.title);
      expect(stored.artists, track.artists);
      expect(stored.album, track.album);
      expect(stored.artwork, track.artwork);
      expect(stored.raw['assetId'], 'original-asset');
      await library.removeFromHistory(track);
    },
  );
  testWidgets('overview duration refresh reads stats without querying history', (
    tester,
  ) async {
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    final first = Track(
      providerId: Track.localProviderId,
      id: 'history-first',
      title: 'First',
      raw: {'assetId': 'first'},
    );
    final second = Track(
      providerId: Track.localProviderId,
      id: 'history-second',
      title: 'Second',
      raw: {'assetId': 'second'},
    );
    await tester.runAsync(() async {
      await library.clearHistory();
      await db.delete('listening_stats');
      await library.recordPlayed(first);
      await library.recordPlayStarted(first);
      await library.addListenedDuration(first, 60000);
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalPlaylistsPage(
            root: true,
            library: OverviewLibrary(),
            onPlay: (_) async {},
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    // Drain the serialized SQLite queue and the two independent overview
    // refreshes before reading the rendered cards.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() async {
        await db.rawQuery('SELECT 1');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      });
      await tester.pump();
    }
    Future<String?> value(String label) async {
      await tester.scrollUntilVisible(
        find.text(tr(label)),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      return tester
          .widgetList<LibraryStatCard>(find.byType(LibraryStatCard))
          .singleWhere((card) => card.label == tr(label))
          .value;
    }

    expect(await value('最近播放'), tr('{0} 首', [1]));
    expect(await value('累计聆听'), tr('{0} 分钟', [1]));

    // A history read now fails at SQL preparation. Duration notifications must
    // still refresh the visible total and never enter that query/decode path.
    await tester.runAsync(
      () => db.execute('ALTER TABLE history RENAME TO history_held_for_test'),
    );
    try {
      await tester.runAsync(() async {
        await library.addListenedDuration(first, 60000);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(await value('累计聆听'), tr('{0} 分钟', [2]));
      expect(await value('最近播放'), tr('{0} 首', [1]));
      expect(find.text(tr('重试')), findsNothing);
    } finally {
      await tester.runAsync(
        () => db.execute('ALTER TABLE history_held_for_test RENAME TO history'),
      );
    }

    Future<void> change(Future<void> Function() action) async {
      await tester.runAsync(() async {
        await action();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
    }

    await change(() => library.recordPlayed(second));
    expect(await value('最近播放'), tr('{0} 首', [2]));
    await change(() => library.removeFromHistory(first));
    expect(await value('最近播放'), tr('{0} 首', [1]));
    await change(() async {
      await db.delete('history');
      LibraryService.notifyPluginIdentitiesMigrated();
    });
    expect(await value('最近播放'), tr('{0} 首', [0]));
    await change(() => library.recordPlayed(second));
    expect(await value('最近播放'), tr('{0} 首', [1]));
    await change(library.clearHistory);
    expect(await value('最近播放'), tr('{0} 首', [0]));
    expect(await value('累计聆听'), tr('{0} 分钟', [2]));
    expect(tester.takeException(), isNull);
  });
  testWidgets('late representative cover cannot use the replacement library', (
    tester,
  ) async {
    final first = Covers(), second = Covers();
    final pending = Completer<List<LocalMetadataEntry>>();
    Widget host(
      LocalLibraryService library,
      String key,
      Future<List<LocalMetadataEntry>> Function() load,
    ) => MiuixSystemTheme(
      child: MaterialApp(
        home: LocalCollectionArtwork(
          library: library,
          identity: key,
          loadFirst: load,
          label: key,
        ),
      ),
    );
    await tester.pumpWidget(host(first, 'old', () => pending.future));
    await tester.pumpWidget(
      host(second, 'new', () async => [member('new-asset')]),
    );
    await tester.pumpAndSettle();
    pending.complete([member('old-asset')]);
    await tester.pumpAndSettle();
    expect(first.resolved, ['old-asset']);
    expect(second.resolved, ['new-asset']);
    expect(
      tester.widget<TrackArtwork>(find.byType(TrackArtwork)).placeholderLabel,
      'new',
    );
    expect(tester.takeException(), isNull);
  });
}
