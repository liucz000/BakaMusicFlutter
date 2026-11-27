import 'dart:async';
import 'dart:io';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_albums_page.dart';
import 'package:baka_music/features/local_music/local_playlists_page.dart';
import 'package:baka_music/features/local_music/local_track_artwork.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/player/collection_cover.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_albums_page_test.dart' show Albums;
import 'local_playlists_page_test.dart' show Playlists, trackJson;
import 'local_track_list_test.dart' show Library, entry;
import 'support/local_collection_setup.dart';

class CoveredAlbums extends Albums {
  CoveredAlbums(this.cover);
  final String cover;
  final coverIds = <String>[];
  Completer<String?>? pendingCover;
  @override
  Future<String?> resolveArtwork(String id) async {
    coverIds.add(id);
    if (id == '0' && pendingCover != null) return pendingCover!.future;
    return id == '0' ? cover : null;
  }

  @override
  Future<Map<String, dynamic>> browseIndex(
    Map<String, Object?> scope,
  ) async => {
    'entries': [
      for (final id in ['1', '0'])
        {'assetId': id, 'trackId': 'track-$id', 'sourceId': 's', 'title': id},
    ],
    'sections': <String, int>{},
  };

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async =>
      ids.map(entry).toList();
}

class CoveredPlaylists extends Playlists {
  final pendingCover = Completer<String?>();
  @override
  Future<String?> resolveArtwork(String id) => pendingCover.future;
}

class StablePlaylists extends Playlists {
  @override
  Future<LocalPlaylistPlayback> playlistPlayback(String id) async =>
      LocalPlaylistPlayback.fromJson({
        'tracks': [trackJson('a'), trackJson('b')],
        'skipped': 0,
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeLocalCollectionPlayer);
  for (final favorite in [true, false]) {
    testWidgets('library detail waits for cover tint favorite=$favorite', (
      tester,
    ) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('baka-library-tint-'),
      ))!;
      addTearDown(
        () => tester.runAsync(() => directory.delete(recursive: true)),
      );
      final file = File('${directory.path}/cover.png');
      await tester.runAsync(
        () =>
            File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
                .copy(file.path),
      );
      final library = CoveredPlaylists()..titles['p'] = 'Tint playlist';
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalPlaylistsPage(
              root: true,
              library: library,
              onPlay: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Use the real overview actions so the route must wait for a cold cover.
      final action = find.text(favorite ? '我喜欢' : 'Tint playlist').first;
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pump();
      expect(find.byType(CollectionView), findsNothing);
      library.pendingCover.complete(file.uri.toString());
      for (
        var i = 0;
        i < 100 && find.byType(CollectionView).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.byType(CollectionView), findsOneWidget);
      expect(
        tester.widget<CollectionView>(find.byType(CollectionView)).artwork,
        file.uri.toString(),
      );
      final expected = Color.lerp(
        Theme.of(tester.element(find.byType(CollectionView)))
            .colorScheme
            .surface,
        peekCollectionAccent(file.uri.toString())!,
        .18,
      );
      Color tint() => tester
          .widget<ColoredBox>(
            find
                .descendant(
                  of: find.byType(CollectionView),
                  matching: find.byType(ColoredBox),
                )
                .first,
          )
          .color;
      expect(tint(), expected);
      for (final ms in [16, 80, 250]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tint(), expected);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CollectionView), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  for (final kind in ['music', 'root', 'album', 'playlist']) {
    testWidgets('$kind keeps rows and play-all styling while playback awaits', (
      tester,
    ) async {
      final pending = Completer<void>();
      var plays = 0;
      final library = kind == 'album' ? Albums() : Library();
      final playlists = StablePlaylists()..titles['p'] = 'Stable playlist';
      final detail = kind == 'playlist'
          ? LocalPlaylistsPage(
              library: playlists,
              initialPlaylist: await playlists.playlist('p'),
              onPlay: (_) {
                plays++;
                return pending.future;
              },
              onPlayQueue: (_, {int startIndex = 0}) {
                plays++;
                return pending.future;
              },
            )
          : LocalTrackList(
              library: library,
              source: 's',
              pinnedSearch: kind == 'root',
              album: kind == 'album'
                  ? (await (library as Albums).albumGroupsPage('s')).first
                  : null,
              collectionDetail: kind == 'album',
              onPlay: (_) {
                plays++;
                return pending.future;
              },
              onPlayQueue: (_, {int startIndex = 0}) {
                plays++;
                return pending.future;
              },
            );
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Material(type: MaterialType.transparency, child: detail),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rowFinder = find.byType(MusicTrackTile).first;
      final rowElement = tester.element(rowFinder);
      final paintedRows = tester
          .widgetList<MusicTrackTile>(find.byType(MusicTrackTile))
          .toList();
      final artworkElements = find
          .byType(LocalTrackArtwork)
          .evaluate()
          .toList();
      final rows = find
          .byType(MusicTrackTile)
          .evaluate()
          .map((element) => (element.widget as MusicTrackTile).onTap != null)
          .toList();
      final requests = library.requests.length;
      if (kind != 'music' && kind != 'root') {
        expect(
          tester.widget<CollectionView>(find.byType(CollectionView)).onPlay,
          isNotNull,
        );
      }
      final playAll = kind == 'root'
          ? tester.widget<FilledButton>(find.byType(FilledButton).first)
          : null;
      tester.widget<MusicTrackTile>(rowFinder).onTap!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(plays, 1);
      if (playAll != null) {
        expect(
          tester.widget<FilledButton>(find.byType(FilledButton).first),
          same(playAll),
        );
        expect(playAll.onPressed, isNotNull);
      }
      expect(tester.element(rowFinder), same(rowElement));
      expect(
        tester.widgetList<MusicTrackTile>(find.byType(MusicTrackTile)).toList(),
        paintedRows,
      );
      expect(
        find.byType(LocalTrackArtwork).evaluate().toList(),
        artworkElements,
      );
      expect(
        find
            .byType(MusicTrackTile)
            .evaluate()
            .map((element) => (element.widget as MusicTrackTile).onTap != null)
            .toList(),
        rows,
      );
      expect(library.requests.length, requests);
      if (kind != 'music' && kind != 'root') {
        expect(
          tester.widget<CollectionView>(find.byType(CollectionView)).onPlay,
          isNotNull,
        );
      }
      for (final opacity in tester.widgetList<Opacity>(
        find.descendant(
          of: find.byType(MusicTrackTile),
          matching: find.byType(Opacity),
        ),
      )) {
        expect(opacity.opacity, 1);
      }
      tester.widget<MusicTrackTile>(rowFinder).onTap!();
      await tester.pump();
      expect(plays, 1);
      pending.complete();
      await tester.pumpAndSettle();
      expect(tester.element(rowFinder), same(rowElement));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final kind in ['album', 'playlist']) {
    testWidgets('$kind play-all stays styled and rejects duplicate requests', (
      tester,
    ) async {
      final pending = Completer<void>();
      var queues = 0;
      final library = Albums();
      final playlists = Playlists()..titles['p'] = 'Stable playlist';
      final detail = kind == 'playlist'
          ? LocalPlaylistsPage(
              library: playlists,
              initialPlaylist: await playlists.playlist('p'),
              onPlay: (_) async {},
              onPlayQueue: (_, {int startIndex = 0}) {
                queues++;
                return pending.future;
              },
            )
          : LocalTrackList(
              library: library,
              source: 's',
              album: (await library.albumGroupsPage('s')).first,
              collectionDetail: true,
              onPlay: (_) async {},
              onPlayQueue: (_, {int startIndex = 0}) {
                queues++;
                return pending.future;
              },
            );
      await tester.pumpWidget(
        MiuixSystemTheme(child: MaterialApp(home: detail)),
      );
      await tester.pumpAndSettle();
      final view = find.byType(CollectionView);
      tester.widget<CollectionView>(view).onPlay!();
      tester.widget<CollectionView>(view).onPlay!();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('开始播放'));
      await tester.pumpAndSettle();
      expect(queues, 1);
      expect(tester.widget<CollectionView>(view).onPlay, isNotNull);
      tester.widget<CollectionView>(view).onPlay!();
      tester.widget<MusicTrackTile>(find.byType(MusicTrackTile).first).onTap!();
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      expect(queues, 1);
      pending.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final changedSource in [false, true]) {
    testWidgets(
      'cover prefetch rejects duplicate taps and stale source=$changedSource',
      (tester) async {
        final library = CoveredAlbums('unused')
          ..pendingCover = Completer<String?>();
        Widget host(String source) => MiuixSystemTheme(
          child: MaterialApp(
            home: LocalAlbumsPage(
              library: library,
              source: source,
              onPlay: (_) async {},
            ),
          ),
        );
        await tester.pumpWidget(host('s'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Album 0'));
        await tester.tap(find.text('Album 0'));
        await tester.pump();
        expect(find.byType(CollectionView), findsNothing);
        if (changedSource) await tester.pumpWidget(host('new-source'));
        library.pendingCover!.complete(null);
        await tester.pumpAndSettle();
        expect(
          find.byType(CollectionView),
          changedSource ? findsNothing : findsOneWidget,
        );
        if (!changedSource) {
          Navigator.of(tester.element(find.byType(CollectionView))).pop();
          await tester.pumpAndSettle();
          expect(find.byType(CollectionView), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets(
        'album tint and canonical artwork stay painted through push/pop $brightness $size',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final directory = (await tester.runAsync(
            () => Directory.systemTemp.createTemp('baka-stable-collection-'),
          ))!;
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            PaintingBinding.instance.imageCache.clearLiveImages();
            PaintingBinding.instance.imageCache.clear();
            // File-image reads are created in the widget test zone. Drive their
            // completion callbacks before deleting Windows fixture files.
            for (var i = 0; i < 20; i++) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
              await tester.pump();
            }
            await tester.runAsync(() => directory.delete(recursive: true));
          });
          final cover = File('${directory.path}/cover.png');
          await tester.runAsync(() async {
            await File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
                .copy(cover.path);
          });
          final library = CoveredAlbums(cover.uri.toString());
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                theme: ThemeData(
                  brightness: brightness,
                  pageTransitionsTheme: appPageTransitionsTheme,
                ),
                home: LocalAlbumsPage(
                  library: library,
                  source: 's',
                  onPlay: (_) async {},
                  onPlayQueue: (_, {int startIndex = 0}) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Album 0'));
          for (var attempt = 0; attempt < 100; attempt++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump();
            if (find.byType(CollectionView).evaluate().isNotEmpty) break;
            expect(find.byType(LocalAlbumsPage), findsOneWidget);
          }
          expect(find.byType(CollectionView), findsOneWidget);
          final expected = Color.lerp(
            Theme.of(tester.element(find.byType(CollectionView)))
                .colorScheme
                .surface,
            peekCollectionAccent(cover.uri.toString())!,
            brightness == Brightness.dark ? .24 : .18,
          );
          Color tint() => tester
              .widget<ColoredBox>(
                find
                    .descendant(
                      of: find.byType(CollectionView),
                      matching: find.byType(ColoredBox),
                    )
                    .first,
              )
              .color;
          expect(tint(), expected);
          expect(
            tester.widget<CollectionView>(find.byType(CollectionView)).artwork,
            cover.uri.toString(),
          );
          for (final duration in [16, 64, 120, 300]) {
            await tester.pump(Duration(milliseconds: duration));
            expect(tint(), expected);
          }
          expect(library.coverIds.where((id) => id == '0'), hasLength(1));
          tester
              .widget<CollectionView>(find.byType(CollectionView))
              .onRefresh();
          await tester.pump();
          expect(tint(), expected);
          expect(
            tester.widget<CollectionView>(find.byType(CollectionView)).artwork,
            cover.uri.toString(),
          );
          await tester.pump(const Duration(milliseconds: 1100));
          await tester.pumpAndSettle();
          expect(tint(), expected);
          expect(library.coverIds.where((id) => id == '0'), hasLength(1));
          final navigator = Navigator.of(
            tester.element(find.byType(CollectionView)),
          );
          navigator.pop();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tint(), expected);
          await tester.pumpAndSettle();
          expect(find.byType(LocalAlbumsPage), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}
