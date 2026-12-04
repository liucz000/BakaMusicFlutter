import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/player/collection_cover.dart';
import 'package:baka_music/rust/collection_order.dart';
import 'package:baka_music/services/collection_sort_preferences.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image/image.dart' as img;

import 'support/local_collection_setup.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> covers;
  setUpAll(() async {
    await initializeLocalCollectionPlayer();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final images = List.generate(
      4,
      (i) => img.encodePng(
        img.Image(width: 2, height: 2)
          ..setPixelRgb(0, 0, 40 + i * 50, 150 - i * 30, 180),
      ),
    );
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(images[int.parse(request.uri.pathSegments.single)]);
      await request.response.close();
    });
    covers = [];
    for (var i = 0; i < 4; i++) {
      covers.add('http://127.0.0.1:${server.port}/$i');
      if (i == 3) continue;
      final bytes = await HttpOverrides.runWithHttpOverrides(
        () => fetchArtworkBytesCached(covers.last),
        _RealHttp(),
      );
      // Leave the fourth image and palette cold for actual entry prewarming.
      await collectionAccent(covers.last, bytes);
    }
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  CollectionView view(WidgetTester tester) =>
      tester.widget<CollectionView>(find.byType(CollectionView));

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(ready(), isTrue);
    // Header replacement now waits for a successful decode. A fake-clock
    // settle cannot complete that real codec work on its own.
    for (
      var i = 0;
      i < 200 && PaintingBinding.instance.imageCache.pendingImageCount != 0;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await waitFor(
      tester,
      () => PaintingBinding.instance.imageCache.pendingImageCount == 0,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Finder heroImages() => find.descendant(
    of: find.byType(SliverAppBar),
    matching: find.byType(Image),
  );

  Future<void> expectHero(WidgetTester tester, String cover) async {
    await waitFor(tester, () {
      if (heroImages().evaluate().isEmpty) return false;
      final image = tester.widget<Image>(heroImages().first);
      final memory = (image.image as ResizeImage).imageProvider as MemoryImage;
      return identical(memory.bytes, peekArtworkBytes(cover));
    });
    final image = tester.widget<Image>(heroImages().first);
    final memory = (image.image as ResizeImage).imageProvider as MemoryImage;
    expect(memory.bytes, orderedEquals(peekArtworkBytes(cover)!));
  }

  Future<void> open(
    WidgetTester tester,
    List<Track> tracks, {
    String id = 'background',
    String? explicit,
    ValueNotifier<int>? revision,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionPage(
          entity: MusicEntity.local(
            ownerId: 'baka',
            kind: SearchKind.sheet,
            raw: {'id': id, 'title': 'Playlist', 'artwork': explicit},
          ),
          localLoader: () async => List.of(tracks),
          localRevision: revision,
        ),
      ),
    );
    await waitFor(tester, () => view(tester).loadedCount == tracks.length);
  }

  testWidgets(
    'saved first cover survives display sorts, filtering, additions and removal',
    (tester) async {
      final tracks = [
        Track(providerId: 'baka', id: 1, title: 'Alpha', artwork: covers[0]),
        Track(providerId: 'baka', id: 2, title: 'Beta', artwork: covers[1]),
        Track(providerId: 'baka', id: 3, title: 'Gamma', artwork: covers[2]),
      ];
      final revision = ValueNotifier(0);
      addTearDown(revision.dispose);
      await open(tester, tracks, revision: revision);
      expect(view(tester).artwork, covers[0]);
      view(tester).onSort!('custom');
      await tester.pumpAndSettle();
      view(tester).onReorder!(1, 0);
      await tester.pumpAndSettle();
      expect(view(tester).artwork, covers[1]);
      for (final sort in ['reverse', 'title', 'artist', 'default']) {
        view(tester).onSort!(sort);
        await tester.pumpAndSettle();
        expect(view(tester).artwork, covers[1]);
      }
      view(tester).onSearch!();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Gamma');
      await tester.pumpAndSettle(const Duration(milliseconds: 250));
      expect(view(tester).tracks.single.id, 3);
      expect(view(tester).artwork, covers[1]);
      await open(tester, tracks, revision: revision);
      expect(view(tester).sort, 'default');
      expect(view(tester).artwork, covers[1]);
      tracks.insert(
        0,
        Track(providerId: 'baka', id: 4, title: 'Newest', artwork: covers[2]),
      );
      revision.value++;
      await tester.pumpAndSettle();
      expect(view(tester).artwork, covers[1]);
      tracks.removeWhere((track) => track.id == 2);
      revision.value++;
      await tester.pumpAndSettle();
      expect(view(tester).artwork, covers[0]);
      tracks.clear();
      revision.value++;
      await tester.pumpAndSettle();
      expect(view(tester).artwork, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'blank covers fall through while explicit artwork retains priority',
    (tester) async {
      final tracks = [
        Track(providerId: 'baka', id: 1, title: 'Blank', artwork: '  '),
        Track(
          providerId: 'baka',
          id: 2,
          title: 'Cover',
          artwork: ' ${covers[1]} ',
        ),
      ];
      await open(tester, tracks);
      expect(view(tester).artwork, covers[1]);
      await open(tester, tracks, explicit: covers[2]);
      view(tester).onSort!('custom');
      await tester.pumpAndSettle();
      view(tester).onReorder!(1, 0);
      await tester.pumpAndSettle();
      expect(view(tester).artwork, covers[2]);
      await open(tester, tracks, explicit: covers[2]);
      expect(view(tester).artwork, covers[2]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'large playlists restore cover using saved order with another display sort',
    (tester) async {
      final tracks = List.generate(
        300,
        (i) => Track(
          providerId: 'baka',
          id: i,
          title: 'Song $i',
          artwork: i == 299 ? covers[2] : covers[0],
        ),
      );
      final key = collectionSortKey(
        local: true,
        ownerId: 'baka',
        kind: SearchKind.sheet,
        id: 'large',
      );
      SharedPreferences.setMockInitialValues({
        key: 'reverse',
        '$key.custom': [NativeCollectionOrder.identity(tracks.last)],
      });
      await open(tester, tracks, id: 'large');
      await waitFor(tester, () => view(tester).artwork == covers[2]);
      expect(view(tester).tracks.first.id, 299);
      view(tester).onSort!('default');
      await tester.pumpAndSettle();
      expect(view(tester).tracks.first.id, 0);
      expect(view(tester).artwork, covers[2]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'library generated thumbnail does not pin detail background after reorder',
    (tester) async {
      final library = LibraryService.instance;
      late String id;
      final tracks = [
        Track(providerId: 'baka', id: 1, title: 'First', artwork: covers[0]),
        Track(providerId: 'baka', id: 2, title: 'Second', artwork: covers[3]),
      ];
      await tester.runAsync(() async {
        id = await library.createPlaylist('Cover journey');
        await library.addTracksToPlaylist(id, tracks);
        expect(
          (await library.playlists()).firstWhere((p) => p.id == id).artwork,
          covers[0],
        );
      });
      final sortKey = collectionSortKey(
        local: true,
        ownerId: 'baka',
        kind: SearchKind.sheet,
        id: id,
      );
      SharedPreferences.setMockInitialValues({
        sortKey: 'reverse',
        '$sortKey.custom': [NativeCollectionOrder.identity(tracks.last)],
      });
      expect(peekCollectionAccent(covers[3]), isNull);
      expect(peekArtworkBytes(covers[3]), isNull);
      final tabs = ValueNotifier(2);
      addTearDown(tabs.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryPage(
            padding: EdgeInsets.zero,
            tabNotifier: tabs,
            snackbarHost: MiuixSnackbarHostState(),
          ),
        ),
      );
      final card = find.byKey(ValueKey(('library-playlist', id)));
      await waitFor(tester, () => card.evaluate().isNotEmpty);
      await tester.ensureVisible(card);
      await HttpOverrides.runWithHttpOverrides(
        () => tester.tap(card),
        _RealHttp(),
      );
      // Inspect the first frame containing the route, before settling its
      // transition or waiting for member loading to finish.
      for (
        var i = 0;
        i < 200 && find.byType(CollectionView).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(view(tester).artwork, covers[3]);
      expect(peekCollectionAccent(covers[3]), isNotNull);
      expect(
        peekCollectionAccent(covers[3]),
        isNot(peekCollectionAccent(covers[0])),
      );
      await expectHero(tester, covers[3]);
      await waitFor(
        tester,
        () =>
            find.byType(CollectionView).evaluate().isNotEmpty &&
            view(tester).loadedCount == 2,
      );
      expect(view(tester).artwork, covers[3]);
      view(tester).onSort!('custom');
      await tester.pumpAndSettle();
      view(tester).onReorder!(1, 0);
      await tester.pumpAndSettle();
      expect(view(tester).artwork, covers[0]);
      await expectHero(tester, covers[0]);
      view(tester).onBack();
      await tester.pumpAndSettle();
      await tester.ensureVisible(card);
      await tester.tap(card);
      await waitFor(
        tester,
        () =>
            find.byType(CollectionView).evaluate().isNotEmpty &&
            view(tester).loadedCount == 2,
      );
      expect(view(tester).artwork, covers[0]);
      expect(tester.takeException(), isNull);
      await close(tester);
      await tester.runAsync(() => library.deletePlaylist(id));
    },
  );

  testWidgets('failed replacement clears the previous cover and tint', (
    tester,
  ) async {
    final tracks = [
      Track(providerId: 'baka', id: 1, title: 'Song', artwork: covers[0]),
    ];
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    await open(tester, tracks, revision: revision);
    await expectHero(tester, covers[0]);
    tracks[0] = Track(
      providerId: 'baka',
      id: 1,
      title: 'Song',
      artwork: 'invalid://cover',
    );
    revision.value++;
    await tester.pumpAndSettle();
    expect(heroImages(), findsNothing);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
