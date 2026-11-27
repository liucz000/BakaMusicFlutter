import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/current_track_locator.dart';
import 'package:baka_music/widgets/floating_player.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_albums_page_test.dart' show Albums;
import 'local_artists_page_test.dart' show Artists;
import 'local_folders_page_test.dart' show Folders;
import 'local_playlists_page_test.dart' show Playlists;
import 'support/local_collection_setup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);
  testWidgets('untagged album preserves its collection title', (tester) async {
    final album = LocalAlbumGroup.fromJson({
      'key': 'opaque-unknown',
      'candidate': {'kind': 'untagged', 'sourceId': 's'},
      'displayAlbumArtists': <String>[],
      'trackCount': 51,
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: LocalTrackList(
            library: Albums(),
            source: 's',
            album: album,
            collectionDetail: true,
            onPlay: (_) async {},
            onPlayQueue: (_, {int startIndex = 0}) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<CollectionView>(find.byType(CollectionView)).title,
      '未知专辑',
    );
    expect(tester.takeException(), isNull);
  });
  for (final kind in ['album', 'artist', 'folder', 'playlist']) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          '$kind shares collection viewport, floating player and locator at $size / $brightness',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.platformDispatcher.platformBrightnessTestValue = brightness;
            addTearDown(
              tester.platformDispatcher.clearPlatformBrightnessTestValue,
            );
            addTearDown(tester.view.reset);
            final current = PlayerService.instance.currentTrack;
            current.value = Track(
              providerId: Track.localProviderId,
              id: kind == 'playlist'
                  ? 'track-a'
                  : kind == 'artist'
                  ? 'track-a0'
                  : 'track-0',
              title: 'Current song',
              artists: const [],
              raw: {'assetId': kind == 'playlist' ? 'a' : '0'},
            );
            addTearDown(() => current.value = null);
            late final Widget detail;
            switch (kind) {
              case 'album':
                final library = Albums();
                final group = (await library.albumGroupsPage('s')).first;
                detail = LocalTrackList(
                  library: library,
                  source: 's',
                  album: group,
                  collectionDetail: true,
                  onPlay: (_) async {},
                  onPlayQueue: (_, {int startIndex = 0}) async {},
                );
              case 'artist':
                detail = LocalTrackList(
                  library: Artists()..populated = true,
                  source: 's',
                  artist: 'Ann',
                  collectionDetail: true,
                  detailCount: 51,
                  onPlay: (_) async {},
                  onPlayQueue: (_, {int startIndex = 0}) async {},
                );
              case 'folder':
                final library = Folders();
                final group = (await library.foldersPage('s')).first;
                detail = LocalTrackList(
                  library: library,
                  source: 's',
                  folder: group,
                  collectionDetail: true,
                  onPlay: (_) async {},
                  onPlayQueue: (_, {int startIndex = 0}) async {},
                );
              case 'playlist':
                final library = Playlists()..titles['p'] = 'Evening';
                library.members.addAll(List.generate(48, (i) => 'more$i'));
                detail = LocalPlaylistsPage(
                  library: library,
                  initialPlaylist: await library.playlist('p'),
                  onPlay: (_) async {},
                  onPlayQueue: (_, {int startIndex = 0}) async {},
                );
            }
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  home: detail,
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byType(CollectionPageFrame), findsOneWidget);
            expect(find.byType(CollectionView), findsOneWidget);
            expect(find.byType(CurrentTrackLocator), findsOneWidget);
            expect(find.byType(FloatingPlayer), findsOneWidget);
            expect(find.byType(DraggablePlayerAnchor), findsOneWidget);
            expect(find.byType(MusicTrackTile), findsWidgets);
            final view = tester.widget<CollectionView>(
              find.byType(CollectionView),
            );
            expect(view.showDownload, isFalse);
            expect(view.currentTrack, same(current));
            expect(view.tracks.first.providerId, Track.localProviderId);
            expect(view.tracks.first.raw['assetId'], isNotNull);
            final scroll = view.controller!;
            scroll.jumpTo(scroll.position.maxScrollExtent.clamp(0, 700));
            await tester.pump(const Duration(milliseconds: 100));
            expect(find.byTooltip('定位当前播放歌曲'), findsOneWidget);
            await tester.tap(find.byTooltip('定位当前播放歌曲'));
            await tester.pumpAndSettle();
            expect(scroll.offset, lessThan(700));
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      }
    }
  }
}
