import 'dart:io';
import 'dart:isolate';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late LibraryService library;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('baka-playlist-isolate-');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    library = await LibraryService.open();
  });
  tearDownAll(() async {
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  for (final imported in [true, false]) {
    test(
      'playlist encoding excludes service listeners (imported=$imported)',
      () async {
        // Models a player listener owning ports/futures that are not sendable.
        final port = ReceivePort();
        void listener() => port.close();
        library.favoritesRevision.addListener(listener);
        addTearDown(() {
          library.favoritesRevision.removeListener(listener);
          port.close();
        });
        final tracks = [
          Track(providerId: 'fixture', id: 1, title: 'First / 一'),
          Track(providerId: 'fixture', id: '2', title: 'Second / 二'),
        ];
        late String id;
        if (imported) {
          final sheet = <String, dynamic>{
            'id': 'isolate-fixture',
            'ownerId': 'fixture',
            'title': 'Imported playlist',
            'musicList': tracks.map((track) => track.toPluginJson()).toList(),
          };
          id = await library.saveImportedPlaylist(sheet);
          expect(await library.saveImportedPlaylist(sheet), id);
        } else {
          id = await library.createPlaylist('Local playlist');
          await library.addTracksToPlaylist(id, tracks);
          await library.addTracksToPlaylist(id, tracks);
        }
        final saved = await library.playlistTracks(id);
        expect(saved.map((track) => track.id), [1, '2']);
        expect(saved.map((track) => track.title), ['First / 一', 'Second / 二']);
        await library.addTracksToPlaylist(id, [
          Track(providerId: 'fixture', id: 3, title: 'New'),
          tracks.first,
        ]);
        expect((await library.playlistTracks(id)).map((track) => track.id), [
          3,
          1,
          '2',
        ]);
        await library.deletePlaylist(id);
      },
    );
  }
}
