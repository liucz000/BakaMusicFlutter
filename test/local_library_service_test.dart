import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'local playlist management commits order and batches through native JSON',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-manage-api-',
      );
      final bridge = await RustBridge.ensureCore();
      var service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final source = await service.createSource();
      final generation = await service.startScan(source);
      await service.commitBatch(
        source: source,
        generation: generation,
        sequence: '0',
        observations: const [
          LocalObservation(locator: 'first.flac', size: 1),
          LocalObservation(locator: 'second.flac', size: 2),
        ],
        complete: true,
      );
      final assets = await service.page(source);
      final a = await service.createPlaylist('A');
      final b = await service.createPlaylist('B');
      final c = await service.createPlaylist('C');
      expect((await service.playlists()).map((p) => p.id), [c.id, b.id, a.id]);
      var revision = LocalLibraryService.playlistsRevision.value;
      await expectLater(
        service.savePlaylistOrder([a.id, a.id, c.id]),
        throwsA(isA<RustBridgeException>()),
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      await service.savePlaylistOrder([b.id, a.id, c.id]);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      expect(
        (await service.playlists(afterId: b.id, limit: 1)).single.id,
        a.id,
      );
      await service.close();
      service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      expect((await service.playlists()).map((p) => p.id), [b.id, a.id, c.id]);
      final tracks = [
        for (final asset in assets) (trackId: asset.trackId, assetId: asset.id),
      ];
      await service.addPlaylistTracks(a.id, tracks);
      await service.setSourceAvailability(
        source: source,
        generation: generation,
        availability: LocalSourceAvailability.offline,
      );
      revision = LocalLibraryService.playlistsRevision.value;
      await expectLater(
        service.removePlaylistTracks(a.id, [
          tracks.first,
          (trackId: assets.last.trackId, assetId: assets.first.id),
        ]),
        throwsA(isA<RustBridgeException>()),
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      expect((await service.playlist(a.id)).trackCount, 2);
      expect(await service.removePlaylistTracks(a.id, tracks), 2);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      expect(await service.removePlaylistTracks(a.id, tracks), 0);
      expect(LocalLibraryService.playlistsRevision.value, revision);
      expect(await service.deletePlaylists([a.id, a.id, b.id]), 2);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      expect((await service.playlists()).single.id, c.id);
      expect((await service.page(source)).length, 2);
    },
  );
  test(
    'native collection catalog and play all preserve exact source identity',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-browse-api-',
      );
      final service = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final sources = <String>[];
      for (var index = 0; index < 2; index++) {
        final source = await service.createSource();
        sources.add(source);
        final generation = await service.startScan(source);
        await service.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: const [
            LocalObservation(locator: 'shared.flac', size: 1),
          ],
          complete: true,
        );
      }
      final collections = await service.collectionIndex('albums');
      expect(collections.length, 2);
      expect(collections.map((item) => item.sourceId).toSet(), sources.toSet());
      expect(
        (await service.collectionIndex(
          'albums',
          source: sources.first,
        )).single.sourceId,
        sources.first,
      );
      expect(await service.collectionIndex('artists'), isEmpty);
      expect(await service.collectionIndex('folders'), isEmpty);
      expect((await service.collectionIndex('albums', limit: 1)).length, 1);
      await service.setSourceAvailability(
        source: sources.last,
        generation: '1',
        availability: LocalSourceAvailability.offline,
      );
      expect(
        (await service.collectionIndex('albums'))
            .where((item) => item.availability == 'offline')
            .length,
        1,
      );
      final snapshot = await service.browsePlayback();
      expect(snapshot.tracks.single.asset.sourceId, sources.first);
      expect(snapshot.skipped, 1);
      expect(
        (await service.browsePlayback(
          source: sources.first,
          query: 'shared',
        )).tracks.length,
        1,
      );
      expect((await service.browsePlayback(query: 'absent')).tracks, isEmpty);
      expect(await service.favoriteCount(), 0);
      expect(
        (await service.browsePlayback(
          scope: {'source': sources.first, 'favorites': true},
        )).tracks,
        isEmpty,
      );
      final selected = snapshot.tracks.single.asset;
      await service.setFavorite(
        trackId: selected.trackId,
        assetId: selected.id,
        favorite: true,
      );
      final filtered = await service.browsePlayback(
        scope: {'source': sources.first, 'favorites': true, 'query': 'shared'},
      );
      expect(filtered.tracks.single.asset.id, selected.id);
      expect(filtered.skipped, 0);
    },
  );
  test(
    'real native all-source facade keeps cursor, favorite and offline identity',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-all-source-',
      );
      final bridge = await RustBridge.ensureCore();
      final service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        final source = await service.createSource();
        ids.add(source);
        final generation = await service.startScan(source);
        await service.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: const [
            LocalObservation(locator: 'shared.flac', size: 1),
          ],
          complete: true,
        );
        if (i == 1) {
          await service.setSourceAvailability(
            source: source,
            generation: generation,
            availability: LocalSourceAvailability.offline,
          );
        }
      }
      final first = await service.allMetadataPage(query: 'SHARED', limit: 1);
      final second = await service.allMetadataPage(
        query: 'shared',
        afterId: first.single.asset.id,
        limit: 1,
      );
      expect({
        first.single.asset.sourceId,
        second.single.asset.sourceId,
      }, ids.toSet());
      expect(first.single.asset.trackId, isNot(second.single.asset.trackId));
      expect(
        await service.allMetadataPage(
          afterId: second.single.asset.id,
          limit: 1,
        ),
        isEmpty,
      );
      expect(await service.favoriteCount(), 0);
      await service.setFavorite(
        trackId: first.single.asset.trackId,
        assetId: first.single.asset.id,
        favorite: true,
      );
      expect((await service.allMetadataPage(limit: 1)).single.favorite, isTrue);
      expect(await service.favoriteCount(), 1);
      await service.setFavorite(
        trackId: second.single.asset.trackId,
        assetId: second.single.asset.id,
        favorite: true,
      );
      expect(await service.favoriteCount(), 2); // Includes the offline source.
      await service.setFavorite(
        trackId: second.single.asset.trackId,
        assetId: second.single.asset.id,
        favorite: true,
      );
      expect(
        await service.favoriteCount(),
        2,
      ); // Explicit desired state is idempotent.
      await service.setFavorite(
        trackId: first.single.asset.trackId,
        assetId: first.single.asset.id,
        favorite: false,
      );
      expect(await service.favoriteCount(), 1);

      expect(
        (await service.source(ids.last)).availability,
        LocalSourceAvailability.offline,
      );
      await expectLater(
        service.allMetadataPage(query: '', limit: 1),
        throwsA(isA<RustBridgeException>()),
      );
    },
  );

  test('native missing-directory binding reports recoverable code and permits retry', () async {
    final directory = await Directory.systemTemp.createTemp('baka-bind-retry-');
    final bridge = await RustBridge.ensureCore();
    final service = await LocalLibraryService.open(
      bridge: bridge,
      directory: directory.path,
    );
    addTearDown(() async {
      await service.close();
      await directory.delete(recursive: true);
    });
    var source = await service.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef: 'bind-retry',
    );
    source = await service.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final media = Directory('${directory.path}/missing-media');
    await expectLater(
      service.bindDirectoryImport(
        source: source.id,
        generation: source.generation,
        grantRef: source.grantRef!,
        directory: media.path,
      ),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'message',
          'local_library_invalid_directory',
        ),
      ),
    );
    source = await service.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.offline,
    );
    expect(
      (await service.source(source.id)).availability,
      LocalSourceAvailability.offline,
    );
    await media.create();
    source = await service.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final bound = await service.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: source.grantRef!,
      directory: media.path,
    );
    expect(await FileSystemEntity.identical(bound, media.path), isTrue);
    expect(await service.page(source.id), isEmpty);
  });

  test(
    'local batches use actual C ABI on core engine and survive reopen',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'baka-local-bridge-',
      );
      final bridge = await RustBridge.ensureCore();
      LocalLibraryService? current;
      addTearDown(() async {
        await current?.close();
        await directory.delete(recursive: true);
      });
      final service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      current = service;
      expect(await service.sources(), isEmpty);
      await expectLater(
        LocalLibraryService.open(bridge: bridge, directory: directory.path),
        throwsA(isA<RustBridgeException>()),
      );
      final source = await service.createSource();
      final generation = await service.startScan(source);
      const observations = [
        LocalObservation(
          locator: 'content://provider/A%2FB',
          size: 1024,
          modifiedMs: 10,
        ),
        LocalObservation(locator: 'file:///fixture/intro.flac', size: 42),
      ];
      expect(
        await service.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: observations,
          complete: false,
        ),
        isFalse,
      );
      expect(
        await service.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: observations,
          complete: false,
        ),
        isTrue,
      );
      await expectLater(
        service.commitBatch(
          source: source,
          generation: generation,
          sequence: '0',
          observations: observations.reversed.toList(),
          complete: false,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      await service.pause(source, generation);
      await expectLater(
        service.commitBatch(
          source: source,
          generation: generation,
          sequence: '1',
          observations: const [],
          complete: true,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect((await service.progress(source)).state, LocalScanState.paused);
      await service.resume(source, generation);
      await service.commitBatch(
        source: source,
        generation: generation,
        sequence: '1',
        observations: const [],
        complete: true,
      );
      final assets = await service.page(source);
      expect(assets, hasLength(2));
      await service.setFavorite(
        trackId: assets.first.trackId,
        assetId: assets.first.id,
        favorite: true,
      );
      await service.setFavorite(
        trackId: assets.first.trackId,
        assetId: assets.first.id,
        favorite: true,
      );
      expect(await service.isFavorite(assets.first.trackId), isTrue);
      expect(
        (await service.favoritePage(source)).single.asset.trackId,
        assets.first.trackId,
      );
      expect((await service.metadataPage(source)).first.favorite, isTrue);
      await expectLater(
        service.setFavorite(
          trackId: assets.first.trackId,
          assetId: assets.last.id,
          favorite: false,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(
        assets.map((a) => a.observation.locator),
        contains('content://provider/A%2FB'),
      );
      var revision = LocalLibraryService.playlistsRevision.value;
      await expectLater(
        service.createPlaylist(''),
        throwsA(isA<RustBridgeException>()),
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      await expectLater(
        service.createPlaylistWithTrack(
          'Mismatch',
          trackId: assets.first.trackId,
          assetId: assets.last.id,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      expect(await service.playlists(), isEmpty);
      final created = await service.createPlaylistWithTrack(
        '  First song  ',
        trackId: assets.first.trackId,
        assetId: assets.first.id,
      );
      expect(created.title, 'First song');
      expect(created.trackCount, 1);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      expect(
        (await service.playlistPage(created.id)).single.track.asset.id,
        assets.first.id,
      );
      await service.deletePlaylist(created.id);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      final playlist = await service.createPlaylist('Shared');
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      await service.renamePlaylist(playlist.id, 'Renamed');
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      for (final asset in assets) {
        await service.setPlaylistTrack(
          playlist.id,
          trackId: asset.trackId,
          assetId: asset.id,
          present: true,
        );
        expect(LocalLibraryService.playlistsRevision.value, ++revision);
      }
      final members = await service.playlistPage(playlist.id);
      final last = members.last;
      expect(
        await service.movePlaylistTrack(
          playlist.id,
          trackId: last.track.asset.trackId,
          assetId: last.track.asset.id,
          expectedPosition: last.position,
          up: true,
        ),
        isTrue,
      );
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      final top = (await service.playlistPage(playlist.id)).first;
      expect(
        await service.movePlaylistTrack(
          playlist.id,
          trackId: top.track.asset.trackId,
          assetId: top.track.asset.id,
          expectedPosition: top.position,
          up: true,
        ),
        isFalse,
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      await expectLater(
        service.setPlaylistTrack(
          playlist.id,
          trackId: assets.first.trackId,
          assetId: assets.last.id,
          present: true,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(LocalLibraryService.playlistsRevision.value, revision);
      await service.deletePlaylist(playlist.id);
      expect(LocalLibraryService.playlistsRevision.value, ++revision);
      final first = await service.page(source, limit: 1);
      expect(
        (await service.page(
          source,
          afterId: first.single.id,
          limit: 1,
        )).single.id,
        assets.last.id,
      );
      final contentSearch = await service.searchMetadata(
        source,
        'a%2fb',
        limit: 1,
      );
      expect(
        contentSearch.single.asset.observation.locator,
        'content://provider/A%2FB',
      );
      await expectLater(
        service.searchMetadata(source, '', limit: 1),
        throwsA(isA<RustBridgeException>()),
      );
      final pending = service.progress(source);
      final closing = service.close();
      await expectLater(service.sources(), throwsStateError);
      expect((await pending).committedObservations, 2);
      await closing;
      await service.close();
      final reopened = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      current = reopened;
      expect(await reopened.isFavorite(assets.first.trackId), isTrue);
      expect(await reopened.sources(), [source]);
      expect(
        (await reopened.page(source)).map((a) => a.id),
        assets.map((a) => a.id),
      );
      expect(
        (await reopened.page(source)).map((a) => a.trackId),
        assets.map((a) => a.trackId),
      );
      final next = await reopened.startScan(source);
      await expectLater(
        reopened.commitBatch(
          source: source,
          generation: generation,
          sequence: '2',
          observations: const [],
          complete: true,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      await reopened.commitBatch(
        source: source,
        generation: next,
        sequence: '0',
        observations: const [],
        complete: true,
      );
      expect((await reopened.page(source)).every((a) => !a.available), isTrue);
      expect(
        (await reopened.favoritePage(source)).single.asset.available,
        isFalse,
      );
      await reopened.setFavorite(
        trackId: assets.first.trackId,
        assetId: assets.first.id,
        favorite: false,
      );
      expect(await reopened.favoritePage(source), isEmpty);
      final profile =
          await bridge.callEntry('', '__startupProfile', const []) as Map;
      expect(profile['runtimeStates'], isEmpty);
      final policy = await bridge.callEntry('', '__workspace', [
        {
          'version': 1,
          'command': {'op': 'snapshot'},
        },
      ]) as Map;
      expect(policy['networkAllowed'], isFalse);
      expect(
        await directory
            .list()
            .map((file) => file.path.split(Platform.pathSeparator).last)
            .toList(),
        contains('local_library.db'),
      );
    },
  );

  test(
    'registered source availability persists and invalidates late batches',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-local-source-',
      );
      final bridge = await RustBridge.ensureCore();
      var service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final registered = await service.registerSource(
        label: 'My local music',
        kind: LocalSourceKind.documentTree,
        grantRef: 'grant-key:A%2FB',
      );
      expect(
        registered.availability,
        LocalSourceAvailability.permissionRequired,
      );
      expect(
        (await service.registerSource(
          label: 'Duplicate request',
          kind: LocalSourceKind.documentTree,
          grantRef: 'grant-key:A%2FB',
        )).id,
        registered.id,
      );
      await expectLater(
        service.startScan(registered.id),
        throwsA(isA<RustBridgeException>()),
      );
      final ready = await service.setSourceAvailability(
        source: registered.id,
        generation: registered.generation,
        availability: LocalSourceAvailability.available,
      );
      expect(ready.label, 'My local music');
      final generation = await service.startScan(registered.id);
      await service.commitBatch(
        source: registered.id,
        generation: generation,
        sequence: '0',
        observations: const [
          LocalObservation(locator: 'content://opaque/one', size: 123),
        ],
        complete: false,
      );
      final asset = (await service.page(registered.id)).single;
      final offline = await service.setSourceAvailability(
        source: registered.id,
        generation: generation,
        availability: LocalSourceAvailability.offline,
      );
      await expectLater(
        service.commitBatch(
          source: registered.id,
          generation: generation,
          sequence: '1',
          observations: const [],
          complete: true,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(
        (await service.progress(registered.id)).state,
        LocalScanState.cancelled,
      );
      expect((await service.page(registered.id)).single.available, isTrue);
      await service.close();
      service = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      final stored = (await service.sourcePage(limit: 1)).single;
      expect(stored.id, registered.id);
      expect(stored.grantRef, 'grant-key:A%2FB');
      expect(stored.availability, LocalSourceAvailability.offline);
      expect(
        (await service.source(registered.id)).generation,
        offline.generation,
      );
      expect((await service.page(registered.id)).single.trackId, asset.trackId);
      await expectLater(
        service.setSourceAvailability(
          source: registered.id,
          generation: generation,
          availability: LocalSourceAvailability.available,
        ),
        throwsA(isA<RustBridgeException>()),
      );
      final restored = await service.setSourceAvailability(
        source: registered.id,
        generation: offline.generation,
        availability: LocalSourceAvailability.available,
      );
      expect(restored.availability, LocalSourceAvailability.available);
      expect(await service.startScan(registered.id), isNot(generation));
    },
  );
}
