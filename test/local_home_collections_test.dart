import 'dart:async';
import 'dart:io';

import 'package:baka_music/player/collection_cover.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_listen_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_browse_page_test.dart' show BrowseLibrary;
import 'support/local_collection_setup.dart';

class HomeCollectionLibrary extends BrowseLibrary {
  HomeCollectionLibrary({this.mixedTitles = false});
  final bool mixedTitles;
  final limits = <(String, int)>[];
  final artworkMembers = <String>[];
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async {
    limits.add((kind, limit));
    final items = await super.collectionIndex(
      kind,
      source: source,
      limit: limit,
    );
    if (!mixedTitles) return items;
    return [
      for (final item in items)
        LocalCollectionSummary.fromJson({
          'key': item.key,
          'sourceId': item.sourceId,
          'sourceLabel': item.sourceLabel,
          'title': item.sourceId == 'a' ? '短名称' : '很长的专辑和艺术家名称需要两行显示并保持布局整齐',
          'trackCount': item.trackCount,
          'firstAssetId': item.firstAssetId,
          'relativeDirectory': item.relativeDirectory,
          'album': item.album == null
              ? null
              : {
                  'key': item.album!.key,
                  'candidate': {
                    'kind': 'asset',
                    'sourceId': item.sourceId,
                    'assetId': item.firstAssetId,
                  },
                  'trackCount': item.trackCount,
                  'displayAlbum': item.sourceId == 'a'
                      ? '短名称'
                      : '很长的专辑和艺术家名称需要两行显示并保持布局整齐',
                  'displayAlbumArtists': <String>[],
                },
        }),
    ];
  }

  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    artworkMembers.addAll(ids);
    return [];
  }

  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async => [
    LocalMetadataEntry.fromJson({
      'asset': {
        'id': 'asset-a',
        'trackId': 'track-a',
        'sourceId': 'a',
        'available': true,
        'metadataRevision': 0,
        'observed': {
          'locator': 'original/song.flac',
          'size': 1,
          'modifiedMs': 0,
        },
      },
      'metadata': {
        'status': 'parsed',
        'title': 'Real song',
        'artists': ['same'],
      },
      'stale': false,
    }),
  ];
}

class CoveredHomeLibrary extends HomeCollectionLibrary {
  CoveredHomeLibrary(this.cover);
  final String cover;
  final pendingCover = Completer<String?>();
  @override
  Future<String?> resolveArtwork(String id) => pendingCover.future;
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) =>
      allMetadataPage();
  @override
  Future<List<LocalMetadataEntry>> albumGroupTracks(
    String source,
    String key, {
    String? afterId,
    int limit = 50,
  }) => allMetadataPage();
  @override
  Future<List<LocalMetadataEntry>> artistTracks(
    String source,
    String artist, {
    String? afterId,
    int limit = 50,
  }) => allMetadataPage();
}

class HomeCollectionSession extends ChangeNotifier
    implements LocalMusicSession {
  HomeCollectionSession(this.library, this.selected);
  @override
  final HomeCollectionLibrary library;
  @override
  final LocalSource selected;
  @override
  int get revision => 0;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(initializeLocalCollectionPlayer);
  for (final artist in [false, true]) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        testWidgets(
          'home detail has cover tint in first frame artist=$artist $brightness $size',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final directory = (await tester.runAsync(
              () => Directory.systemTemp.createTemp('baka-home-tint-'),
            ))!;
            addTearDown(() async {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pumpAndSettle();
              PaintingBinding.instance.imageCache.clearLiveImages();
              PaintingBinding.instance.imageCache.clear();
              // Drain file-image callbacks in their originating test zone.
              for (var i = 0; i < 20; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 10)),
                );
                await tester.pump();
              }
              await tester.runAsync(() => directory.delete(recursive: true));
            });
            final file = File('${directory.path}/cover.png');
            await tester.runAsync(
              () =>
                  File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
                      .copy(file.path),
            );
            final library = CoveredHomeLibrary(file.uri.toString());
            final session = HomeCollectionSession(
              library,
              await library.source('a'),
            );
            addTearDown(session.dispose);
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  home: LocalListenPage(
                    session: Future.value(session),
                    onOpenLibrary: () {},
                    onSearchLibrary: () {},
                    onAddDirectory: () async {},
                    onPlay: (_, _) async {},
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final key = artist
                ? ('local-home-artist', 'b', 'same')
                : (
                    'local-home-album',
                    'b',
                    '{"kind":"asset","sourceId":"b","assetId":"asset-b"}',
                  );
            final target = find.byKey(ValueKey(key));
            await tester.scrollUntilVisible(
              target,
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            await tester.tap(target);
            await tester.tap(target);
            await tester.pump();
            expect(find.byType(CollectionView), findsNothing);
            library.pendingCover.complete(library.cover);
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
              tester
                  .widget<LocalTrackList>(find.byType(LocalTrackList))
                  .initialArtwork,
              library.cover,
            );
            final element = tester.element(find.byType(CollectionView));
            final expected = Color.lerp(
              Theme.of(element).colorScheme.surface,
              peekCollectionAccent(library.cover)!,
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
            for (final ms in [16, 80, 250]) {
              await tester.pump(Duration(milliseconds: ms));
              expect(tint(), expected);
            }
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byType(CollectionView), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
          },
        );
      }
    }
  }
  testWidgets(
    'mixed length labels keep album cards equal and artist counts aligned',
    (tester) async {
      final library = HomeCollectionLibrary(mixedTitles: true);
      final session = HomeCollectionSession(library, await library.source('a'));
      addTearDown(session.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final future = Future.value(session);
      for (final size in [
        const Size(390, 1200),
        const Size(320, 900),
        const Size(844, 390),
      ]) {
        await tester.binding.setSurfaceSize(size);
        for (final scale in [1.0, 2.0]) {
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: LocalListenPage(
                  session: future,
                  onOpenLibrary: () {},
                  onSearchLibrary: () {},
                  onAddDirectory: () async {},
                  onPlay: (_, _) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final artistA = find.byKey(
            const ValueKey(('local-home-artist', 'a', 'same')),
          );
          final artistB = find.byKey(
            const ValueKey(('local-home-artist', 'b', 'same')),
          );
          await tester.scrollUntilVisible(
            artistB,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          final countA = find.descendant(
            of: artistA,
            matching: find.text('2 首'),
          );
          final countB = find.descendant(
            of: artistB,
            matching: find.text('2 首'),
          );
          expect(tester.getTopLeft(countA).dy, tester.getTopLeft(countB).dy);
          final albumA = find.byKey(
            const ValueKey((
              'local-home-album',
              'a',
              '{"kind":"asset","sourceId":"a","assetId":"asset-a"}',
            )),
          );
          final albumB = find.byKey(
            const ValueKey((
              'local-home-album',
              'b',
              '{"kind":"asset","sourceId":"b","assetId":"asset-b"}',
            )),
          );
          await tester.scrollUntilVisible(
            albumB,
            160,
            scrollable: find.byType(Scrollable).first,
          );
          expect(tester.getSize(albumA).height, tester.getSize(albumB).height);
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final kind in [LocalBrowseKind.artists, LocalBrowseKind.albums]) {
    testWidgets(
      'home ${kind.value} shows real collections and opens exact shared detail',
      (tester) async {
        final library = HomeCollectionLibrary();
        final session = HomeCollectionSession(
          library,
          await library.source('a'),
        );
        addTearDown(session.dispose);
        final future = Future.value(session);
        var plays = 0;
        Widget host({
          double scale = 1,
          Brightness brightness = Brightness.light,
        }) => MiuixTheme(
          data: brightness == Brightness.dark
              ? MiuixThemeData.dark()
              : MiuixThemeData.light(),
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: LocalListenPage(
              session: future,
              onOpenLibrary: () {},
              onSearchLibrary: () {},
              onAddDirectory: () async {},
              onPlay: (_, _) async => plays++,
            ),
          ),
        );
        await tester.pumpWidget(host());
        await tester.pumpAndSettle();
        final key = kind == LocalBrowseKind.artists
            ? ('local-home-artist', 'b', 'same')
            : (
                'local-home-album',
                'b',
                '{"kind":"asset","sourceId":"b","assetId":"asset-b"}',
              );
        final target = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          target,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('继续听'), findsNothing);
        expect(
          find.byKey(const ValueKey('local-home-playback-control')),
          findsNothing,
        );
        expect(library.limits, containsAll([('albums', 24), ('artists', 12)]));
        expect(library.artworkMembers, contains('asset-b'));
        expect(plays, 0);
        await tester.tap(target);
        await tester.pumpAndSettle();
        final detail = tester.widget<LocalTrackList>(
          find.byType(LocalTrackList),
        );
        expect(detail.source, 'b');
        expect(detail.collectionDetail, isTrue);
        expect(find.byType(CollectionView), findsOneWidget);
        if (kind == LocalBrowseKind.artists) {
          expect(detail.artist, 'same');
        }
        if (kind == LocalBrowseKind.albums) {
          expect(detail.album!.candidate.sourceId, 'b');
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(target, findsOneWidget);
        expect(plays, 0);

        final heading = find
            .ancestor(of: find.text(kind.label), matching: find.byType(Row))
            .first;
        final all = find.descendant(of: heading, matching: find.text('全部'));
        await tester.ensureVisible(all);
        await tester.tap(all);
        // Catalog ordering runs in a worker outside the widget-test clock.
        await tester.pump();
        for (var i = 0; i < 100; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
        }
        expect(find.byType(LinearProgressIndicator), findsNothing);
        await tester.pumpAndSettle();
        expect(
          tester.widget<LocalBrowsePage>(find.byType(LocalBrowsePage)).kind,
          kind,
        );
        expect(plays, 0);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        for (final size in [const Size(320, 900), const Size(844, 390)]) {
          await tester.binding.setSurfaceSize(size);
          for (final brightness in Brightness.values) {
            await tester.pumpWidget(host(scale: 2, brightness: brightness));
            await tester.pumpAndSettle();
            await tester.scrollUntilVisible(
              target,
              160,
              scrollable: find.byType(Scrollable).first,
            );
            expect(tester.takeException(), isNull);
          }
        }
        await tester.binding.setSurfaceSize(null);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
