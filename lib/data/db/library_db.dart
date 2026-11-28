// 本地库 SQLite schema（PLAN §M5）。
//
// 曲目以完整 JSON 存储（track_json 列）——这就是「SQLite 而非 Hive」的
// 原因：备份 v3 要求还原后 id 与原 JSON 标量类型逐字节一致，任何把 id
// 单独建列做 INTEGER/TEXT 的方案都会在某类平台上破坏它。
// (provider_id, track_key) 是去重/检索键；track_key 为 JSON [实体种类, 原始ID]，
// 数字和字符串分别索引，绝不写回插件原始 ID。

import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../../rust/native_library.dart';

import 'package:sqflite/sqflite.dart';

class LibraryDb {
  LibraryDb._(this._db);

  final Database _db;
  static LibraryDb? _instance;

  static Future<LibraryDb> open() async {
    if (_instance != null) return _instance!;
    final db = await openDatabase(
      'baka_library.db',
      version: 7,
      onCreate: (db, version) async {
        await _createLibraryTables(db);
        await _createStatsAndPluginTables(db);
        await _addImportOwnership(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 5) await _addImportOwnership(db);
        if (oldVersion < 2) {
          await _createStatsAndPluginTables(db, legacy: true);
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
        await _backupLegacyRows(db);
        await _quarantineUnreadableEntities(db);
        if (oldVersion < 6) await _migrateTypedKeys(db);
        if (oldVersion < 7) await _migrateCanonicalStorage(db);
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
            owner_id TEXT NOT NULL,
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
            provider_id TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            UNIQUE(playlist_id, provider_id, track_key)
          )''');
    await db.execute(
      'CREATE INDEX idx_pl_tracks ON playlist_tracks(playlist_id, position)',
    );
    await db.execute('''
          CREATE TABLE favorites (
            provider_id TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            added_at INTEGER NOT NULL,
            PRIMARY KEY (provider_id, track_key)
          )''');
    await db.execute('''
          CREATE TABLE history (
            played_at INTEGER NOT NULL,
            provider_id TEXT NOT NULL,
            track_key TEXT NOT NULL,
            track_json TEXT NOT NULL,
            PRIMARY KEY (provider_id, track_key)
          )''');
  }

  static Future<void> _createStatsAndPluginTables(
    DatabaseExecutor db, {
    bool legacy = false,
  }) async {
    final providerColumn = legacy ? 'platform' : 'provider_id';
    await db.execute('''
      CREATE TABLE IF NOT EXISTS listening_stats (
        $providerColumn TEXT NOT NULL,
        track_key TEXT NOT NULL,
        track_json TEXT NOT NULL,
        play_count INTEGER NOT NULL DEFAULT 0,
        listened_ms INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER NOT NULL,
        PRIMARY KEY ($providerColumn, track_key)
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
    // Read ownership from the actual versioned schema. Stage every old key
    // before publishing typed keys, including numeric/string IDs.
    for (final table in _entityTables) {
      final ownerColumn = await _ownerColumn(db, table);
      final rows = await db.rawQuery(
        'SELECT rowid AS migration_rowid, * FROM $table',
      );
      final temporary =
          '__baka_v2_migration_${DateTime.now().microsecondsSinceEpoch}_';
      final keys = <int, String>{};
      for (var offset = 0; offset < rows.length; offset += 256) {
        final chunk = rows.skip(offset).take(256).toList();
        final entities = <Object?>[];
        for (final row in chunk) {
          Object? entity;
          try {
            entity = jsonDecode(row['track_json'] as String);
            if (entity is Map &&
                entity['id'] == null &&
                entity['assetId'] is String &&
                row[ownerColumn] == '__local_library__') {
              entity['id'] = row['track_key'];
            }
          } on FormatException {
            entity = null;
          }
          entities.add(entity);
        }
        final normalized = _normalizeLegacy(entities, [
          for (final row in chunk) row[ownerColumn] as String,
        ]);
        for (var i = 0; i < chunk.length; i++) {
          final row = chunk[i];
          final rowid = row['migration_rowid'] as int;
          final entity = (normalized[i] as Map)['entity'];
          keys[rowid] = entity is Map
              ? jsonEncode(['music', entity['id']])
              : jsonEncode(['unavailable', row['track_key'], rowid]);
          await db.update(
            table,
            {'track_key': '$temporary$rowid'},
            where: 'rowid = ?',
            whereArgs: [rowid],
          );
        }
      }
      for (final row in rows) {
        final rowid = row['migration_rowid'] as int;
        final key = keys[rowid]!;
        final previous = await db.rawQuery(
          'SELECT rowid AS migration_rowid, * FROM $table WHERE $ownerColumn = ? AND track_key = ?'
          '${table == 'playlist_tracks' ? ' AND playlist_id = ?' : ''}',
          [
            row[ownerColumn],
            key,
            if (table == 'playlist_tracks') row['playlist_id'],
          ],
        );
        if (previous.isNotEmpty &&
            await _mergeLegacyDuplicate(db, table, previous.single, row)) {
          await db.update(
            'canonical_storage_migration_backup',
            {'error': 'entity_snapshot_coalesced_duplicate'},
            where: 'table_name = ? AND original_rowid = ?',
            whereArgs: [table, rowid],
          );
          await db.delete(table, where: 'rowid = ?', whereArgs: [rowid]);
        } else {
          await db.update(
            table,
            {
              'track_key': previous.isEmpty
                  ? key
                  : jsonEncode(['unavailable', row['track_key'], rowid]),
            },
            where: 'rowid = ?',
            whereArgs: [rowid],
          );
        }
      }
    }
  }

  static Future<bool> _mergeLegacyDuplicate(
    DatabaseExecutor db,
    String table,
    Map<String, Object?> target,
    Map<String, Object?> source,
  ) async {
    final updates = <String, Object?>{};
    for (final field in [
      'added_at',
      'played_at',
      'last_played_at',
      'position',
      'manual',
    ]) {
      final a = target[field];
      final b = source[field];
      if (a is! int || b is! int) continue;
      final earliest = field == 'added_at' || field == 'position';
      updates[field] = earliest ? (a < b ? a : b) : (a > b ? a : b);
    }
    for (final field in ['play_count', 'listened_ms']) {
      if (target[field] is int && source[field] is int) {
        updates[field] = (target[field] as int) + (source[field] as int);
      }
    }
    final timeField = table == 'history' ? 'played_at' : 'last_played_at';
    if (source[timeField] is int &&
        target[timeField] is int &&
        (source[timeField] as int) > (target[timeField] as int)) {
      updates['track_json'] = source['track_json'];
    }
    if (table == 'playlist_tracks') {
      try {
        final a = jsonDecode(target['source_keys'] as String) as List;
        final b = jsonDecode(source['source_keys'] as String) as List;
        updates['source_keys'] = jsonEncode({...a, ...b}.toList());
      } on FormatException {
        return false;
      } on TypeError {
        return false;
      }
    }
    if (updates.isNotEmpty) {
      await db.update(
        table,
        updates,
        where: 'rowid = ?',
        whereArgs: [target['migration_rowid']],
      );
    }
    return true;
  }

  static const _entityTables = [
    'favorites',
    'history',
    'listening_stats',
    'playlist_tracks',
  ];

  /// Version alone cannot establish which SQL ownership column is present.
  /// Reject ambiguous/missing schemas instead of guessing ownership or treating
  /// an absent column as a table full of corrupt records.
  static Future<String> _ownerColumn(DatabaseExecutor db, String table) async {
    final columns = (await db.rawQuery('PRAGMA table_info($table)'))
        .map((column) => column['name'])
        .toSet();
    final current = table == 'playlists' ? 'owner_id' : 'provider_id';
    final legacy = columns.contains('platform');
    final canonical = columns.contains(current);
    if (legacy == canonical) {
      throw StateError('library_migration_owner_schema_invalid:$table');
    }
    return canonical ? current : 'platform';
  }

  static Future<void> _quarantineUnreadableEntities(DatabaseExecutor db) async {
    for (final table in _entityTables) {
      final ownerColumn = await _ownerColumn(db, table);
      final rows = await db.rawQuery(
        'SELECT rowid AS migration_rowid, * FROM $table',
      );
      for (final row in rows) {
        final error = row[ownerColumn] is! String
            ? 'entity_snapshot_invalid_sql_owner'
            : row['track_json'] is! String
            ? 'entity_snapshot_invalid_json_storage'
            : null;
        if (error == null) continue;
        // The full row was backed up before any staging. JSON cannot supply a
        // replacement SQL owner: that would change uniqueness and attribution.
        await db.update(
          'canonical_storage_migration_backup',
          {'error': error},
          where: 'table_name = ? AND original_rowid = ?',
          whereArgs: [table, row['migration_rowid']],
        );
        await db.delete(
          table,
          where: 'rowid = ?',
          whereArgs: [row['migration_rowid']],
        );
      }
    }
  }

  static Future<void> _backupLegacyRows(DatabaseExecutor db) async {
    await db.execute(
      '''CREATE TABLE IF NOT EXISTS canonical_storage_migration_backup (
      table_name TEXT NOT NULL, original_rowid INTEGER NOT NULL,
      original_json TEXT NOT NULL, error TEXT,
      PRIMARY KEY(table_name, original_rowid, original_json)
    )''',
    );
    for (final table in [..._entityTables, 'playlists']) {
      for (final row in await db.rawQuery(
        'SELECT rowid AS migration_rowid, * FROM $table',
      )) {
        await db.insert('canonical_storage_migration_backup', {
          'table_name': table,
          'original_rowid': row['migration_rowid'],
          'original_json': jsonEncode(row),
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    }
  }

  static List<dynamic> _normalizeLegacy(
    List<Object?> entities,
    List<String?> owners, {
    bool collections = false,
  }) {
    final native = bakaNativeLibrary;
    final call = native
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Utf8>),
          Pointer<Utf8> Function(Pointer<Utf8>)
        >('baka_entity_storage_codec');
    final free = native
        .lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)
        >('baka_string_free');
    final input = jsonEncode({
      'version': 1,
      'op': collections ? 'migrateCollections' : 'migrateLegacy',
      'entities': entities,
      'providerIds': owners,
    }).toNativeUtf8();
    try {
      final output = call(input);
      if (output == nullptr) {
        throw StateError('canonical_storage_normalization_failed');
      }
      try {
        return jsonDecode(output.toDartString()) as List;
      } finally {
        free(output);
      }
    } finally {
      malloc.free(input);
    }
  }

  static Future<void> _migrateCanonicalStorage(DatabaseExecutor db) async {
    // onUpgrade already owns SQLite's transaction. Native normalization is pure:
    // no engine initialization, plugin restoration or second SQLite writer.
    for (final table in _entityTables) {
      final ownerColumn = await _ownerColumn(db, table);
      final rows = await db.rawQuery(
        'SELECT rowid AS migration_rowid, * FROM $table',
      );
      for (var offset = 0; offset < rows.length; offset += 256) {
        final chunk = rows.skip(offset).take(256).toList();
        final entities = <Object?>[];
        for (final row in chunk) {
          Object? entity;
          try {
            entity = jsonDecode(row['track_json'] as String);
            // Early local favorites carried an asset only; their typed index
            // remains the authoritative original local track identity.
            if (entity is Map &&
                entity['id'] == null &&
                entity['assetId'] is String &&
                row[ownerColumn] == '__local_library__') {
              final key = jsonDecode(row['track_key'] as String);
              if (key is List &&
                  key.length == 2 &&
                  key[0] == 'music' &&
                  key[1] is String) {
                entity['id'] = key[1];
              }
            }
          } on FormatException {
            entity = null;
          }
          entities.add(entity);
        }
        final normalized = _normalizeLegacy(entities, [
          for (final row in chunk) row[ownerColumn] as String,
        ]);
        for (var i = 0; i < chunk.length; i++) {
          final row = chunk[i];
          final result = normalized[i] as Map;
          final entity = result['entity'];
          final expectedKey = entity is Map
              ? jsonEncode(['music', entity['id']])
              : null;
          if (entity is! Map || expectedKey != row['track_key']) {
            // Unreadable/contradictory rows stay available in the recovery
            // table with all timestamps, counters, provenance and source bytes.
            await db.update(
              'canonical_storage_migration_backup',
              {'error': result['error'] ?? 'entity_snapshot_index_mismatch'},
              where: 'table_name = ? AND original_rowid = ?',
              whereArgs: [table, row['migration_rowid']],
            );
            await db.delete(
              table,
              where: 'rowid = ?',
              whereArgs: [row['migration_rowid']],
            );
          } else {
            await db.update(
              table,
              {'track_json': jsonEncode(entity)},
              where: 'rowid = ?',
              whereArgs: [row['migration_rowid']],
            );
          }
        }
      }
      await _renameOwnerColumn(db, table, 'provider_id');
    }
    final playlistOwnerColumn = await _ownerColumn(db, 'playlists');
    final playlists = await db.rawQuery(
      'SELECT rowid AS migration_rowid, * FROM playlists',
    );
    for (final row in playlists) {
      final original = row['metadata_json'];
      if (original == null) continue;
      Object? value;
      try {
        value = jsonDecode(original as String);
      } on FormatException {
        value = null;
      } on TypeError {
        value = null;
      }
      final result =
          _normalizeLegacy(
                [value],
                [row[playlistOwnerColumn] as String],
                collections: true,
              ).single
              as Map;
      await db.update(
        'playlists',
        {
          'metadata_json': result['entity'] == null
              ? null
              : jsonEncode(result['entity']),
        },
        where: 'rowid = ?',
        whereArgs: [row['migration_rowid']],
      );
      if (result['error'] != null) {
        await db.update(
          'canonical_storage_migration_backup',
          {'error': result['error']},
          where: 'table_name = ? AND original_rowid = ?',
          whereArgs: ['playlists', row['migration_rowid']],
        );
      }
    }
    await _renameOwnerColumn(db, 'playlists', 'owner_id');
  }

  /// Android's system SQLite can predate RENAME COLUMN. Rebuild within the
  /// existing upgrade transaction, preserving rowids and allocator high water.
  static Future<void> _renameOwnerColumn(
    DatabaseExecutor db,
    String table,
    String destination,
  ) async {
    if (await _ownerColumn(db, table) == destination) return;
    final schema = await db.rawQuery(
      'SELECT type, sql FROM sqlite_master WHERE tbl_name = ? AND sql IS NOT NULL',
      [table],
    );
    final create =
        schema.singleWhere((row) => row['type'] == 'table')['sql'] as String;
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    final hasSequence = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE name='sqlite_sequence'",
    )).isNotEmpty;
    final sequence = hasSequence
        ? await db.query(
            'sqlite_sequence',
            where: 'name = ?',
            whereArgs: [table],
          )
        : const <Map<String, Object?>>[];
    // Tokenize SQL identifiers so a quoted default string such as 'platform'
    // remains data. Schema SQL comes from our own versioned library tables.
    final tokens = RegExp(
      r'''--[^\n]*|/\*[\s\S]*?\*/|'(?:''|[^'])*'|"(?:""|[^"])*"|`(?:``|[^`])*`|\[[^\]]*\]|\bplatform\b''',
      caseSensitive: false,
    );
    String rename(String sql) => sql.replaceAllMapped(tokens, (match) {
      final token = match[0]!;
      return const {
            'platform',
            '"platform"',
            '`platform`',
            '[platform]',
          }.contains(token.toLowerCase())
          ? '"$destination"'
          : token;
    });
    final temporary = '__canonical_$table';
    await db.execute(
      'CREATE TABLE "$temporary" ${rename(create.substring(create.indexOf('(')))}',
    );
    final names = [
      if (!columns.any((column) => column['name'] == 'rowid_index')) 'rowid',
      for (final column in columns) column['name'] as String,
    ];
    final input = names
        .map((name) => '"${name.replaceAll('"', '""')}"')
        .join(',');
    final output = names
        .map(
          (name) =>
              '"${name == 'platform' ? destination : name.replaceAll('"', '""')}"',
        )
        .join(',');
    await db.execute(
      'INSERT INTO "$temporary" ($output) SELECT $input FROM "$table"',
    );
    await db.execute('DROP TABLE "$table"');
    await db.execute('ALTER TABLE "$temporary" RENAME TO "$table"');
    if (sequence.isNotEmpty) {
      await db.delete('sqlite_sequence', where: 'name = ?', whereArgs: [table]);
      await db.insert('sqlite_sequence', {
        'name': table,
        'seq': sequence.single['seq'],
      });
    }
    for (final entry in schema.where((row) => row['type'] != 'table')) {
      await db.execute(rename(entry['sql'] as String));
    }
  }

  Database get database => _db;
}
