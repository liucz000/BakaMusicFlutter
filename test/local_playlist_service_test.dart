import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('manual playlists use actual Rust identity, insertion cursors and durable storage', () async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('baka-playlists-');
    final bridge = await RustBridge.ensureCore();
    var library = await LocalLibraryService.open(
      bridge: bridge,
      directory: temp.path,
    );
    addTearDown(() async {
      await library.close();
      await temp.delete(recursive: true);
    });
    final source = await library.createSource();
    final generation = await library.startScan(source);
    await library.commitBatch(
      source: source,
      generation: generation,
      sequence: '0',
      observations: const [
        LocalObservation(locator: 'a.flac', size: 10),
        LocalObservation(locator: 'b.flac', size: 20),
      ],
      complete: true,
    );
    final assets = await library.page(source);
    await expectLater(
      library.createPlaylist('  '),
      throwsA(isA<RustBridgeException>()),
    );
    final playlist = await library.createPlaylist('  My music  ');
    expect(playlist.title, 'My music');
    for (final asset in [assets.last, assets.first, assets.last]) {
      await library.setPlaylistTrack(
        playlist.id,
        trackId: asset.trackId,
        assetId: asset.id,
        present: true,
      );
    }
    expect((await library.playlist(playlist.id)).trackCount, 2);
    final snapshot = await library.playlistPlayback(playlist.id);
    expect(snapshot.tracks.map((e) => e.asset.id), [
      assets.last.id,
      assets.first.id,
    ]);
    expect(snapshot.skipped, 0);
    final batch = await library.createPlaylist('Batch');
    expect(
      await library.addPlaylistTracks(batch.id, [
        (trackId: assets.first.trackId, assetId: assets.first.id),
        (trackId: assets.last.trackId, assetId: assets.last.id),
        (trackId: assets.first.trackId, assetId: assets.first.id),
      ]),
      2,
    );
    expect(
      (await library.playlistPage(batch.id))
          .map((entry) => entry.track.asset.id),
      [assets.first.id, assets.last.id],
    );
    await expectLater(
      library.addPlaylistTracks(batch.id, [
        (trackId: 'missing-track', assetId: assets.first.id),
      ]),
      throwsA(isA<RustBridgeException>()),
    );
    expect((await library.playlist(batch.id)).trackCount, 2);
    final first = (await library.playlistPage(playlist.id, limit: 1)).single;
    expect(first.track.asset.id, assets.last.id);
    final second = (await library.playlistPage(
      playlist.id,
      afterPosition: first.position,
      limit: 1,
    )).single;
    expect(second.track.asset.id, assets.first.id);
    await expectLater(
      library.playlistPage(playlist.id, afterPosition: 'invalid'),
      throwsA(isA<RustBridgeException>()),
    );
    await expectLater(
      library.setPlaylistTrack(
        playlist.id,
        trackId: assets.first.trackId,
        assetId: assets.last.id,
        present: false,
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(
      await library.movePlaylistTrack(
        playlist.id,
        trackId: first.track.asset.trackId,
        assetId: first.track.asset.id,
        expectedPosition: first.position,
        up: false,
      ),
      isTrue,
    );
    expect(
      (await library.playlistPage(playlist.id)).first.track.asset.id,
      assets.first.id,
    );
    await expectLater(
      library.movePlaylistTrack(
        playlist.id,
        trackId: first.track.asset.trackId,
        assetId: first.track.asset.id,
        expectedPosition: first.position,
        up: false,
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(snapshot.tracks.first.asset.id, assets.last.id);
    final moved = (await library.playlistPage(playlist.id)).last;
    expect(
      await library.movePlaylistTrack(
        playlist.id,
        trackId: moved.track.asset.trackId,
        assetId: moved.track.asset.id,
        expectedPosition: moved.position,
        up: true,
      ),
      isTrue,
    );
    await library.renamePlaylist(playlist.id, 'Renamed');
    await library.close();
    library = await LocalLibraryService.open(
      bridge: bridge,
      directory: temp.path,
    );
    expect(
      (await library.playlists())
          .singleWhere((item) => item.id == playlist.id)
          .title,
      'Renamed',
    );
    expect(
      (await library.playlistPage(playlist.id)).map((e) => e.track.asset.id),
      [assets.last.id, assets.first.id],
    );
    await library.setSourceAvailability(
      source: source,
      generation: generation,
      availability: LocalSourceAvailability.offline,
    );
    expect(
      (await library.playlistPage(
        playlist.id,
      )).every((e) => e.sourceAvailability == LocalSourceAvailability.offline),
      isTrue,
    );
    final offline = await library.playlistPlayback(playlist.id);
    expect(offline.tracks, isEmpty);
    expect(offline.skipped, 2);
    expect(snapshot.tracks, hasLength(2));
    await library.setPlaylistTrack(
      playlist.id,
      trackId: assets.last.trackId,
      assetId: assets.last.id,
      present: false,
    );
    expect((await library.playlist(playlist.id)).trackCount, 1);
    await library.deletePlaylist(playlist.id);
    await library.deletePlaylist(batch.id);
    expect((await library.playlists()).map((item) => item.title), isEmpty);
    expect(await library.page(source), hasLength(2));
  });
}
