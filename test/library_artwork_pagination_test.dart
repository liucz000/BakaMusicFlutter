import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter_test/flutter_test.dart';
// The logger is supplied by the existing sqflite_common_ffi test dependency.
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('cover pagination preserves ties and uses the existing range index', () async {
    sqfliteFfiInit();
    final coverQueries = <String, int>{};
    // Test-only SQL observation; no production logger or experimental API use.
    // ignore: experimental_member_use
    databaseFactory = SqfliteDatabaseFactoryLogger(
      databaseFactoryFfi,
      options: SqfliteLoggerOptions(
        log: (event) {
          if (event is SqfliteLoggerSqlEvent &&
              event.sql.startsWith(
                'SELECT track_json, position, rowid_index',
              ) &&
              event.sql.contains('FROM playlist_tracks')) {
            final id = (event.arguments as List).first as String;
            coverQueries.update(id, (count) => count + 1, ifAbsent: () => 1);
          }
        },
      ),
    );
    final directory = await Directory.systemTemp.createTemp(
      'baka-artwork-pages-',
    );
    // The logger delegates getDatabasesPath but not setDatabasesPath.
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    final database = (await LibraryDb.open()).database;
    expect(database.path, startsWith(directory.path));
    addTearDown(() async {
      await database.close();
      await directory.delete(recursive: true);
    });
    final playlist = await library.createPlaylist('Artwork pagination');
    final explicit = await library.createPlaylist('Explicit artwork');
    final empty = await library.createPlaylist('Empty artwork');
    await database.update(
      'playlists',
      {
        'metadata_json': jsonEncode({'artwork': ' file:///explicit.png '}),
      },
      where: 'id = ?',
      whereArgs: [explicit],
    );
    await database.insert('playlist_tracks', {
      'playlist_id': explicit,
      'position': 0,
      'provider_id': 'test',
      'track_key': 'explicit',
      'track_json': '{"artwork":"file:///fallback.png"}',
    });
    final batch = database.batch();
    for (var index = 0; index < 130; index++) {
      batch.insert('playlist_tracks', {
        'playlist_id': playlist,
        'position': index ~/ 40 - 2,
        'provider_id': 'test',
        'track_key': '$index',
        'track_json': index == 129
            ? jsonEncode({'id': index, 'artwork': '  file:///last.png  '})
            : index % 3 == 0
            ? '{broken'
            : jsonEncode({'id': index, 'artwork': index % 3 == 1 ? 123 : '  '}),
      });
    }
    await batch.commit(noResult: true);
    final initial = await library.playlists();
    final byId = {for (final item in initial) item.id: item};
    expect(byId[playlist]!.artwork, 'file:///last.png');
    expect(byId[explicit]!.artwork, 'file:///explicit.png');
    expect(byId[empty]!.artwork, isNull);
    expect(coverQueries, {playlist: 5});
    final plan = await database.rawQuery(
      'EXPLAIN QUERY PLAN SELECT track_json, position, rowid_index FROM playlist_tracks WHERE playlist_id = ? AND position >= ? AND (position > ? OR rowid_index > ?) ORDER BY position, rowid_index LIMIT 32',
      [playlist, -1, -1, 64],
    );
    final details = plan.map((row) => row['detail'].toString()).join('\n');
    expect(details, contains('idx_pl_tracks'));
    expect(details, contains('position>?'));
    expect(details, isNot(contains('TEMP B-TREE')));
    await database.update(
      'playlist_tracks',
      {'track_json': '{}'},
      where: 'playlist_id = ?',
      whereArgs: [playlist],
    );
    expect(
      (await library.playlists()).singleWhere((p) => p.id == playlist).artwork,
      isNull,
    );
    await database.update(
      'playlist_tracks',
      {'track_json': '{"artwork":"file:///tie.png"}'},
      where: 'playlist_id = ? AND track_key = ?',
      whereArgs: [playlist, '32'],
    );
    expect(
      (await library.playlists()).singleWhere((p) => p.id == playlist).artwork,
      'file:///tie.png',
    );
    for (final invalid in <Object?>['  ', 123, null]) {
      await database.update(
        'playlists',
        {
          'metadata_json': jsonEncode({'artwork': invalid}),
        },
        where: 'id = ?',
        whereArgs: [explicit],
      );
      coverQueries.clear();
      final summaries = await library.playlists();
      expect(
        summaries.singleWhere((p) => p.id == explicit).artwork,
        'file:///fallback.png',
      );
      expect(coverQueries[explicit], 1);
      expect(coverQueries.containsKey(empty), false);
    }
  });
}
