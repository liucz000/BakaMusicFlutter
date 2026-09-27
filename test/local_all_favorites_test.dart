import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'cross-source favorites paginate search and survive offline reopen',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('baka-all-favorites-');
      final bridge = await RustBridge.ensureCore();
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: dir.path,
      );
      addTearDown(() async {
        await library.close();
        await dir.delete(recursive: true);
      });
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        final source = await library.createSource();
        ids.add(source);
        final generation = await library.startScan(source);
        await library.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: [LocalObservation(locator: 'song$i.flac', size: 10)],
          complete: true,
        );
        final asset = (await library.page(source)).single;
        await library.setFavorite(
          trackId: asset.trackId,
          assetId: asset.id,
          favorite: true,
        );
        await library.setSourceAvailability(
          source: source,
          generation: generation,
          availability: LocalSourceAvailability.offline,
        );
      }
      final offline = await library.favoritesPlayback();
      expect(offline.tracks, isEmpty);
      expect(offline.skipped, 2);
      for (final id in ids) {
        final source = await library.source(id);
        await library.setSourceAvailability(
          source: id,
          generation: source.generation,
          availability: LocalSourceAvailability.available,
        );
      }
      final snapshot = await library.favoritesPlayback();
      expect(snapshot.tracks, hasLength(2));
      expect(snapshot.skipped, 0);
      final filtered = await library.favoritesPlayback(query: 'song0');
      expect(filtered.tracks.single.asset.sourceId, ids.first);
      expect((await library.favoritesPlayback(query: '%')).tracks, isEmpty);
      final first = (await library.allFavoritesPage(limit: 1)).single;
      final second = (await library.allFavoritesPage(
        afterId: first.asset.id,
        limit: 1,
      )).single;
      expect(first.asset.id.compareTo(second.asset.id), lessThan(0));
      expect({first.asset.sourceId, second.asset.sourceId}, ids.toSet());
      expect(await library.allFavoritesPage(afterId: second.asset.id), isEmpty);
      expect(await library.allFavoritesPage(query: 'song0'), hasLength(1));
      expect(await library.allFavoritesPage(query: '%'), isEmpty);
      await expectLater(
        library.allFavoritesPage(limit: 257),
        throwsA(isA<RustBridgeException>()),
      );
      await expectLater(
        library.allFavoritesPage(query: ''),
        throwsA(isA<RustBridgeException>()),
      );
      expect(await library.favoritePage(ids.first), hasLength(1));
      await library.close();
      library = await LocalLibraryService.open(
        bridge: bridge,
        directory: dir.path,
      );
      expect(await library.allFavoritesPage(), hasLength(2));
      await library.setFavorite(
        trackId: first.asset.trackId,
        assetId: first.asset.id,
        favorite: false,
      );
      expect(snapshot.tracks, hasLength(2));
      expect((await library.favoritesPlayback()).tracks, hasLength(1));
      expect(
        (await library.allFavoritesPage()).single.asset.id,
        second.asset.id,
      );
    },
  );
}
