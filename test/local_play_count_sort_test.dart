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

    Future<Map<String, dynamic>> originalPipeline(
      Map<String, Object?> scope,
    ) async {
      final preflight = await library.browseIndex({
        ...scope,
        'sort': 'sizeDesc',
      });
      final counts = await statistics.localPlayCounts(
        trackIds: [
          for (final entry in preflight['entries'] as List)
            entry['trackId'] as String,
        ],
      );
      return library.browseIndex({...scope, 'playCounts': counts});
    }

    Future<({Map<String, dynamic> index, LocalPlaylistPlayback playback})>
    expectOriginalPipeline(Map<String, Object?> scope, {String? reason}) async {
      final expected = await originalPipeline(scope);
      expect(expected, contains('playCounts'), reason: reason);
      final index = await library.browseIndex(scope);
      expect(index, expected, reason: reason);
      final expectedPlayback = await library.browsePlayback(
        scope: {...scope, 'playCounts': expected['playCounts']},
      );
      final playback = await library.browsePlayback(scope: scope);
      Map<String, Object> identities(LocalPlaylistPlayback snapshot) => {
        'assetIds': snapshot.tracks.map((entry) => entry.asset.id).toList(),
        'trackIds': snapshot.tracks
            .map((entry) => entry.asset.trackId)
            .toList(),
        'skipped': snapshot.skipped,
      };
      expect(
        identities(playback),
        identities(expectedPlayback),
        reason: reason,
      );
      return (index: index, playback: playback);
    }

    Future<void> expectOrder(List<int> order) async {
      final result = await expectOriginalPipeline(scope);
      final index = result.index;
      expect(
        (index['entries'] as List).map((e) => e['trackId']),
        order.map((i) => assets[i].trackId),
      );
      expect(index['sections'], isEmpty);
      expect(
        result.playback.tracks.map((e) => e.asset.trackId),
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
    expect(
      await library.browseIndex({
        ...scope,
        'playCounts': displayedIndex['playCounts'],
      }),
      displayedIndex,
    );

    final otherSource = await library.createSource();
    final otherGeneration = await library.startScan(otherSource);
    await library.commitBatch(
      source: otherSource,
      generation: otherGeneration,
      sequence: '0',
      complete: true,
      observations: const [LocalObservation(locator: 'other.flac', size: 2)],
    );
    final otherAsset = (await library.page(otherSource)).single;
    final otherTrack = Track(
      providerId: Track.localProviderId,
      id: otherAsset.trackId,
      title: 'Other song',
      artists: const [],
    );
    for (var i = 0; i < 4; i++) {
      await statistics.recordPlayStarted(otherTrack);
    }
    await statistics.recordPlayStarted(
      Track(
        providerId: Track.localProviderId,
        id: 'unindexed-local-track',
        title: 'Unindexed song',
        artists: [],
      ),
    );
    for (final asset in [assets[1], otherAsset]) {
      await library.setFavorite(
        trackId: asset.trackId,
        assetId: asset.id,
        favorite: true,
      );
    }
    final emptySource = await library.createSource();
    final query = assets[1].observation.locator;
    final scopes = <String, Map<String, Object?>>{
      'all sources': {'sort': 'playCountDesc'},
      'source': scope,
      'other source': {...scope, 'source': otherSource},
      'all-source search': {'sort': 'playCountDesc', 'query': query},
      'source search': {...scope, 'query': query},
      'all-source favorites': {'sort': 'playCountDesc', 'favorites': true},
      'source favorites': {...scope, 'favorites': true},
      'combined filters': {...scope, 'favorites': true, 'query': query},
      'empty search': {...scope, 'query': 'absent-song'},
      'empty source': {...scope, 'source': emptySource},
    };
    for (final entry in scopes.entries) {
      await expectOriginalPipeline(entry.value, reason: entry.key);
    }
    final allIndex = await library.browseIndex(scopes['all sources']!);
    expect(allIndex['playCounts'], {
      assets[1].trackId: 3,
      assets[2].trackId: 2,
      otherAsset.trackId: 4,
    });
    expect(
      (await library.browseIndex(scopes['combined filters']!))['playCounts'],
      {assets[1].trackId: 3},
    );

    final unknownScope = {...scope, 'source': 'unknown-source'};
    final unknownIndex = await originalPipeline(unknownScope);
    expect(await library.browseIndex(unknownScope), unknownIndex);
    expect(unknownIndex['entries'], isEmpty);
    expect(unknownIndex['playCounts'], isEmpty);
    for (final unknown in [
      unknownScope,
      {...unknownScope, 'playCounts': unknownIndex['playCounts']},
    ]) {
      await expectLater(
        library.browsePlayback(scope: unknown),
        throwsA(
          isA<RustBridgeException>().having(
            (error) => error.message,
            'message',
            'local_library_source_missing',
          ),
        ),
      );
    }

    final explicitCounts = {assets[0].trackId: 99, 'unindexed-local-track': 50};
    final explicitScope = {...scope, 'playCounts': explicitCounts};
    final explicitIndex = await library.browseIndex(explicitScope);
    expect(explicitIndex['playCounts'], explicitCounts);
    expect(
      (explicitIndex['entries'] as List).first['trackId'],
      assets[0].trackId,
    );
    expect(
      (await library.browsePlayback(scope: explicitScope))
          .tracks
          .first
          .asset
          .trackId,
      assets[0].trackId,
    );
    for (final invalidCounts in <Object?>[
      null,
      [],
      {assets[0].trackId: -1},
      {assets[0].trackId: '2'},
    ]) {
      final invalidScope = {...scope, 'playCounts': invalidCounts};
      final invalidInput = throwsA(
        isA<RustBridgeException>().having(
          (error) => error.message,
          'message',
          'local_library_invalid_input',
        ),
      );
      await expectLater(library.browseIndex(invalidScope), invalidInput);
      await expectLater(
        library.browsePlayback(scope: invalidScope),
        invalidInput,
      );
    }
    expect(
      await library.browseIndex({
        ...scope,
        'sort': 'title',
        'playCounts': null,
      }),
      await library.browseIndex({...scope, 'sort': 'title'}),
    );

    var otherDescriptor = await library.source(otherSource);
    for (final availability in [
      LocalSourceAvailability.offline,
      LocalSourceAvailability.permissionRequired,
    ]) {
      otherDescriptor = await library.setSourceAvailability(
        source: otherSource,
        generation: otherDescriptor.generation,
        availability: availability,
      );
      for (final name in [
        'all sources',
        'other source',
        'all-source favorites',
      ]) {
        await expectOriginalPipeline(
          scopes[name]!,
          reason: '$name with ${availability.name} source',
        );
      }
      final unavailable = await library.browseIndex(scopes['other source']!);
      expect(
        (unavailable['entries'] as List).single['trackId'],
        otherAsset.trackId,
      );
      expect(unavailable['playCounts'], {otherAsset.trackId: 4});
      final playback = await library.browsePlayback(
        scope: scopes['other source'],
      );
      expect(playback.tracks, isEmpty);
      expect(playback.skipped, 1);
    }
  });
}
