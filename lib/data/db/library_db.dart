// 本地库 SQLite schema（PLAN §M5）。
//
// 曲目以完整 JSON 存储（track_json 列）——这就是「SQLite 而非 Hive」的
// 原因：备份 v3 要求还原后 id 与原 JSON 标量类型逐字节一致，任何把 id
// 单独建列做 INTEGER/TEXT 的方案都会在某类平台上破坏它。
// (platform, track_key) 是去重/检索键；track_key 为 JSON [实体种类, 原始ID]，
// 数字和字符串分别索引，绝不写回插件原始 ID。

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

class LibraryDb {
  LibraryDb._(this._db);

  final Database _db;
  static LibraryDb? _instance;

  static Future<LibraryDb> open() async {
    if (_instance != null) return _instance!;
    final db = await openDatabase(
      'baka_library.db',
      version: 6,
      onCreate: (db, version) async {
        await _createLibraryTables(db);
        await _createStatsAndPluginTables(db);
        await _addImportOwnership(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 5) await _addImportOwnership(db);
        if (oldVersion < 2) {
          await _createStatsAndPluginTables(db);
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE playlists ADD COLUMN metadata_json TEXT',
          );
        }
        if (oldVersion < 4) {
          // Preserve the existing visible order once, then use explicit ranks.
          // Restore time is not a playlist's custom position.
          final rows = await db.query(
            'playlists',
            columns: ['id'],
            orderBy: 'created_at DESC, rowid_index DESC',
          );
          final batch = db.batch();
          for (var i = 0; i < rows.length; i++) {
            batch.update(
              'playlists',
              {'sort': i},
              where: 'id = ?',
              whereArgs: [rows[i]['id']],
            );
          }
          await batch.commit(noResult: true);
        }
        if (oldVersion < 6) await _migrateTypedKeys(db);
      },
    );
    _instance = LibraryDb._(db);
    return _instance!;
  }

  static Future<void> _createLibraryTables(DatabaseExecutor db) async {
    await db.execute('''
          CREATE TABLE playlists (
            rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,
            id TEXT NOT NULL UNIQUE,
            platform TEXT NOT NULL,
            title TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            sort INTEGER NOT NULL DEFAULT 0,
            metadata_json TEXT
          )''');
    await db.execute('''
          CREATE TABLE playlist_tracks (
            rowid_index INTEGER PRIMARY KEY AUTOINCREMENT,
            playlist_id TEXT NOT NULL,
            position INTEGER NOT NULL,
            platform TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            UNIQUE(playlist_id, platform, track_key)
          )''');
    await db.execute(
      'CREATE INDEX idx_pl_tracks ON playlist_tracks(playlist_id, position)',
    );
    await db.execute('''
          CREATE TABLE favorites (
            platform TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            added_at INTEGER NOT NULL,
            PRIMARY KEY (platform, track_key)
          )''');
    await db.execute('''
          CREATE TABLE history (
            played_at INTEGER NOT NULL,
            platform TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            PRIMARY KEY (platform, track_key)
          )''');
  }

  static Future<void> _createStatsAndPluginTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS listening_stats (
        platform TEXT NOT NULL,
        track_key TEXT NOT NULL,
        track_json TEXT NOT NULL,
        play_count INTEGER NOT NULL DEFAULT 0,
        listened_ms INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER NOT NULL,
        PRIMARY KEY (platform, track_key)
      )''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_listening_stats_last_played
      ON listening_stats(last_played_at DESC)''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS plugin_registry (
        src_url TEXT PRIMARY KEY,
        version TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )''');
  }

  static Future<void> _addImportOwnership(DatabaseExecutor db) async {
    // Unknown legacy provenance is manual: syncing must not remove these rows.
    await db.execute(
      'ALTER TABLE playlist_tracks ADD COLUMN manual INTEGER NOT NULL DEFAULT 1',
    );
    await db.execute(
      "ALTER TABLE playlist_tracks ADD COLUMN source_keys TEXT NOT NULL DEFAULT '[]'",
    );
  }

  static Future<void> _migrateTypedKeys(DatabaseExecutor db) async {
    // SQLite runs onUpgrade transactionally. Staging all rows under temporary
    // keys prevents collisions between a former literal key and its new JSON key.
    for (final table in [
      'favorites',
      'history',
      'listening_stats',
      'playlist_tracks',
    ]) {
      final rows = await db.rawQuery(
        'SELECT rowid AS migration_rowid, platform, track_key, track_json FROM $table',
      );
      final temporary =
          '__baka_v2_migration_${DateTime.now().microsecondsSinceEpoch}_';
      final keys = <int, String>{};
      for (final row in rows) {
        Object? id;
        try {
          final track = jsonDecode(row['track_json'] as String);
          if (track is Map) id = track['id'];
          if (id == null &&
              track is Map &&
              track['assetId'] is String &&
              row['platform'] == '__local_library__') {
            id = row['track_key'];
          }
        } on FormatException {
          // Preserve malformed historical rows without blocking the library.
        }
        final valid =
            (id is String && id.isNotEmpty) ||
            (id is num &&
                id.isFinite &&
                id == id.truncateToDouble() &&
                id.abs() <= 9007199254740991);
        final rowid = row['migration_rowid'] as int;
        final key = valid
            ? jsonEncode(['music', id is num ? id.toInt() : id])
            : jsonEncode(['unavailable', row['track_key'], rowid]);
        keys[rowid] = key;
        await db.update(
          table,
          {'track_key': '$temporary$rowid'},
          where: 'rowid = ?',
          whereArgs: [rowid],
        );
      }
      for (final entry in keys.entries) {
        await db.update(
          table,
          {'track_key': entry.value},
          where: 'rowid = ?',
          whereArgs: [entry.key],
        );
      }
    }
  }

  Database get database => _db;
}
