import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cumulative local counts reach native browsing and playback', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'local-count-sort-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    final bridge = await RustBridge.ensureCore();
    final library = await LocalLibraryService.open(
      bridge: bridge,
      directory: directory.path,
    );
    final statistics = await LibraryService.open();
    final db = await LibraryDb.open();
    addTearDown(() async {
      await library.close();
      await db.database.close();
      await directory.delete(recursive: true);
    });
    final source = await library.createSource();
    final generation = await library.startScan(source);
    await library.commitBatch(
      source: source,
      generation: generation,
      sequence: '0',
      complete: true,
      observations: const [
        LocalObservation(locator: 'a.flac', size: 1),
        LocalObservation(locator: 'b.flac', size: 1),
        LocalObservation(locator: 'c.flac', size: 1),
      ],
    );
    final assets = await library.page(source);
    Track track(int index, {bool online = false}) => Track(
      providerId: online ? 'test.online' : Track.localProviderId,
      id: assets[index].trackId,
      title: 'Song $index',
      artists: const [],
    );
    await statistics.recordPlayStarted(track(1));
    await statistics.recordPlayStarted(track(2));
    await statistics.recordPlayStarted(track(2));
    for (var i = 0; i < 3; i++) {
      await statistics.recordPlayStarted(track(0, online: true));
    }
    await statistics.addListenedDuration(track(0), 2000);
    await statistics.clearHistory();
    expect(await statistics.localPlayCounts(), {
      assets[1].trackId: 1,
      assets[2].trackId: 2,
    });
    final scope = <String, Object?>{'source': source, 'sort': 'playCountDesc'};
    Future<void> expectOrder(List<int> order) async {
      final index = await library.browseIndex(scope);
      expect(
        (index['entries'] as List).map((e) => e['trackId']),
        order.map((i) => assets[i].trackId),
      );
      expect(index['sections'], isEmpty);
      final playback = await library.browsePlayback(scope: scope);
      expect(
        playback.tracks.map((e) => e.asset.trackId),
        order.map((i) => assets[i].trackId),
      );
    }

    expect(await statistics.localPlayCounts(trackIds: [assets[1].trackId]), {
      assets[1].trackId: 1,
    });
    expect(await statistics.localPlayCounts(trackIds: []), isEmpty);
    expect(
      await statistics.localPlayCounts(
        trackIds: [
          for (var i = 0; i < 1000; i++) 'unrelated-$i',
          assets[2].trackId,
        ],
      ),
      {assets[2].trackId: 2},
    );
    await expectOrder([2, 1, 0]);
    final displayedIndex = await library.browseIndex(scope);
    await statistics.recordPlayStarted(track(1));
    await statistics.recordPlayStarted(track(1));
    await expectOrder([1, 2, 0]);
    final retainedPlayback = await library.browsePlayback(
      scope: {...scope, 'playCounts': displayedIndex['playCounts']},
    );
    expect(
      retainedPlayback.tracks.map((e) => e.asset.trackId),
      [2, 1, 0].map((i) => assets[i].trackId),
    );
  });
}
