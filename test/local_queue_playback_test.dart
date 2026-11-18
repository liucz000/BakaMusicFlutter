import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library, entry;
import 'local_playlists_page_test.dart' show Playlists, trackJson;
import 'support/local_collection_setup.dart';

class QueueLibrary extends Library {
  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async =>
      {
        'entries': [
          for (var i = 0; i < 60; i++)
            {'assetId': '$i', 'sourceId': 's', 'title': 'Song $i'},
        ],
        'sections': <String, int>{},
      };
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map(entry).toList();
  Map<String, Object?>? scope;
  Completer<void>? preparing;
  @override
  Future<LocalPlaylistPlayback> browsePlayback({
    String? source,
    String? query,
    Map<String, Object?>? scope,
  }) async {
    this.scope = scope;
    await preparing?.future;
    return super.favoritesPlayback(query: scope?['query'] as String?);
  }
}

class QueuePlaylists extends Playlists {
  @override
  Future<List<LocalPlaylistEntry>> playlistPage(
    String id, {
    String afterPosition = '0',
    int limit = 50,
  }) async => [
    LocalPlaylistEntry.fromJson(trackJson('a')),
    LocalPlaylistEntry.fromJson(trackJson('b')),
  ];
  @override
  Future<LocalPlaylistPlayback> playlistPlayback(String id) async =>
      LocalPlaylistPlayback.fromJson({
        'tracks': [trackJson('a'), trackJson('b')],
        'skipped': 0,
      });
}

Widget host(Widget child) => MiuixSystemTheme(
  child: MaterialApp(home: Scaffold(body: child)),
);

void main() {
  setUpAll(initializeLocalCollectionPlayer);
  for (final kind in [
    'songs',
    'search',
    'favorites',
    'artist',
    'folder',
    'album',
  ]) {
    testWidgets(
      '$kind tap captures the complete scope and starts at selected song',
      (tester) async {
        final library = QueueLibrary();
        final pending = Completer<void>();
        List<Track>? queue;
        int? index;
        var plays = 0;
        await tester.pumpWidget(
          host(
            LocalTrackList(
              library: library,
              source: kind == 'favorites' ? null : 's',
              allSources: kind != 'favorites',
              pinnedSearch: kind == 'songs' || kind == 'search',
              artist: kind == 'artist' ? 'Singer' : null,
              folder: kind == 'folder'
                  ? LocalFolder.fromJson({
                      'directoryId': 'dir',
                      'relativeDirectory': 'Music',
                      'trackCount': 60,
                    })
                  : null,
              album: kind == 'album'
                  ? LocalAlbumGroup.fromJson({
                      'key': 'group',
                      'candidate': {
                        'kind': 'asset',
                        'sourceId': 's',
                        'assetId': '1',
                      },
                      'trackCount': 60,
                      'displayAlbum': 'Album',
                      'displayAlbumArtists': <String>[],
                    })
                  : null,
              onPlay: (_) async => fail('single-song queue'),
              onPlayQueue: (tracks, {int startIndex = 0}) {
                plays++;
                queue = tracks;
                index = startIndex;
                return pending.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (kind == 'search') {
          await tester.enterText(
            find.byKey(const ValueKey('local-library-search')),
            'match',
          );
          await tester.pumpAndSettle();
        }
        final row = find.byType(MusicTrackTile).at(1);
        tester.widget<MusicTrackTile>(row).onTap!();
        await tester.pump();
        expect(queue, hasLength(60));
        expect(index, 1);
        expect(
          queue!.map((track) => track.id),
          List.generate(60, (i) => 'track-$i'),
        );
        expect(library.scope?['favorites'], kind == 'favorites');
        expect(library.scope?['artist'], kind == 'artist' ? 'Singer' : null);
        expect(library.scope?['folder'], kind == 'folder' ? 'dir' : null);
        expect(library.scope?['album'], kind == 'album' ? 'group' : null);
        expect(library.scope?['query'], kind == 'search' ? 'match' : null);
        tester.widget<MusicTrackTile>(row).onTap!();
        await tester.pump();
        expect(plays, 1);
        expect(find.byType(AlertDialog), findsNothing);
        pending.complete();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'playlist tap preserves all members and selects the clicked index',
    (tester) async {
      final library = QueuePlaylists()..titles['p'] = 'Playlist';
      List<Track>? queue;
      int? index;
      await tester.pumpWidget(
        host(
          LocalPlaylistsPage(
            library: library,
            initialPlaylist: await library.playlist('p'),
            onPlay: (_) async => fail('single-song queue'),
            onPlayQueue: (tracks, {int startIndex = 0}) async {
              queue = tracks;
              index = startIndex;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.widget<MusicTrackTile>(find.byType(MusicTrackTile).at(1)).onTap!();
      await tester.pumpAndSettle();
      expect(queue!.map((track) => track.id), ['track-a', 'track-b']);
      expect(index, 1);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final dispose in [false, true]) {
    testWidgets(
      'late row snapshot cannot replace queue after dispose=$dispose',
      (tester) async {
        final library = QueueLibrary()..preparing = Completer<void>();
        var queues = 0;
        Widget page(int revision) => host(
          LocalTrackList(
            library: library,
            source: 's',
            pinnedSearch: true,
            revision: revision,
            onPlay: (_) async => fail('single-song fallback'),
            onPlayQueue: (_, {int startIndex = 0}) async => queues++,
          ),
        );
        await tester.pumpWidget(page(0));
        await tester.pumpAndSettle();
        tester
            .widget<MusicTrackTile>(find.byType(MusicTrackTile).first)
            .onTap!();
        await tester.pump();
        await tester.pumpWidget(dispose ? const SizedBox() : page(1));
        await tester.pumpAndSettle();
        library.preparing!.complete();
        await tester.pumpAndSettle();
        expect(queues, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets('missing selected original keeps the existing queue', (
    tester,
  ) async {
    final library = QueueLibrary()..emptySnapshot = true;
    var queues = 0;
    await tester.pumpWidget(
      host(
        LocalTrackList(
          library: library,
          source: 's',
          pinnedSearch: true,
          onPlay: (_) async => fail('single-song fallback'),
          onPlayQueue: (_, {int startIndex = 0}) async => queues++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.widget<MusicTrackTile>(find.byType(MusicTrackTile).first).onTap!();
    await tester.pumpAndSettle();
    expect(queues, 0);
    await tester.pumpWidget(const SizedBox());
  });
}
