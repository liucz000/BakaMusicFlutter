import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_playlist_management_test.dart' as playlists;
import 'local_track_list_test.dart' as favorites;
import 'support/local_collection_setup.dart';

void main() {
  setUpAll(initializeLocalCollectionPlayer);

  for (final owner in ['online', 'local playlist', 'local favorites']) {
    testWidgets('$owner long press selects the touched song without playing', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final library = playlists.ManagedPlaylists();
      final tracks = [
        for (var i = 0; i < 3; i++)
          Track(providerId: 'fixture', id: i == 1 ? '0' : i, title: 'Song $i'),
      ];
      final Widget page;
      if (owner == 'online') {
        page = CollectionPage(
          entity: const MusicEntity(
            providerId: 'fixture',
            kind: SearchKind.sheet,
            raw: {'id': 'long-press', 'title': 'Playlist'},
          ),
          localLoader: () async => tracks,
        );
      } else if (owner == 'local playlist') {
        page = LocalPlaylistsPage(
          library: library,
          initialPlaylist: await library.playlist('p'),
          onPlay: (_) async => fail('Long press must not play'),
        );
      } else {
        page = LocalTrackList(
          library: favorites.Library()..favorites.addAll(['a', 'b', 'c']),
          source: null,
          collectionDetail: true,
          onPlay: (_) async => fail('Long press must not play'),
        );
      }
      await tester.pumpWidget(MiuixSystemTheme(child: MaterialApp(home: page)));
      await playlists.settleIo(tester);
      CollectionView view() =>
          tester.widget<CollectionView>(find.byType(CollectionView));
      Finder row(int i) => find.byType(MusicTrackTile).at(i);
      await tester.ensureVisible(row(1));
      await tester.longPress(row(1));
      await tester.pumpAndSettle();
      expect(view().selecting, isTrue);
      expect(view().selectedCount, 1);
      expect(tester.widget<MusicTrackTile>(row(1)).selected, isTrue);
      expect(tester.widget<MusicTrackTile>(row(0)).selected, isFalse);
      await tester.tap(row(0));
      await tester.pump();
      expect(view().selectedCount, 2);
      view().onSelectionDone!();
      await playlists.settleIo(tester);
      expect(view().selecting, isFalse);
      await tester.ensureVisible(row(0));
      await tester.longPressAt(
        tester.getTopLeft(row(0)) + const Offset(30, 30),
      );
      await tester.pumpAndSettle();
      expect(
        view().selecting,
        isTrue,
        reason: 'Artwork also belongs to the row',
      );
      expect(view().selectedCount, 1);
      expect(tester.widget<MusicTrackTile>(row(0)).selected, isTrue);
      view().onSelectionDone!();
      await playlists.settleIo(tester);
      view().onSelectionStart!();
      await tester.pumpAndSettle();
      expect(
        view().selectedCount,
        0,
        reason: 'Heading entry remains available',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('song long press preserves row, artwork and overflow taps', (
    tester,
  ) async {
    var plays = 0;
    var menus = 0;
    var holds = 0;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: MusicTrackTile(
              track: Track(providerId: 'fixture', id: 0, title: 'Song'),
              onTap: () => plays++,
              onMore: () => menus++,
              onLongPress: () => holds++,
              leading: IconButton(
                tooltip: 'Play artwork',
                onPressed: () => plays++,
                icon: const Icon(Icons.music_note),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Song'));
    await tester.tap(find.byIcon(Icons.music_note));
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    expect(plays, 2);
    expect(menus, 1);
    await tester.longPress(find.text('Song'));
    await tester.longPress(find.byIcon(Icons.music_note));
    expect(holds, 2);
    expect(plays, 2);
    expect(menus, 1);
  });
}
