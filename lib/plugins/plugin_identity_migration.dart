import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db/library_db.dart';
import 'plugin_contract.dart';

/// One-time storage conversion only. Never used by plugin lookup or playback.
class PluginIdentityMigration {
  static const _completedKey = 'plugins.identityMigration.v2';
  static const _priorPreferencePrefix = 'plugins.identityMigration.original.';

  /// Copy saved transport settings once; retain the original for recovery.
  static Future<void> migrateNetworkPreferences(
    SharedPreferences prefs, {
    void Function()? checkCurrent,
  }) async {
    if (prefs.containsKey('plugins.network.v2')) return;
    final raw = prefs.get('lx.network.v1');
    if (raw is! String) return;
    Object? saved;
    try {
      saved = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (saved is! Map) return;
    checkCurrent?.call();
    if (!await prefs.setString(
      'plugins.network.v2',
      jsonEncode({
        'proxyUrl': saved['proxyUrl'] is String ? saved['proxyUrl'] : '',
        'probeMedia': saved['probeMedia'] == true,
      }),
    )) {
      throw StateError('plugin_network_migration_not_saved');
    }
    checkCurrent?.call();
  }

  // Historical published package labels, scoped to the primary repository.
  // These names are deliberately absent from every runtime lookup function.
  static const _primary = <String, List<String>>{
    'am': ['Apple Music'],
    'wy': ['网易云音乐', '网易云', 'wy'],
    'qq': ['QQ音乐', 'QQ 音乐', 'qq', 'tx'],
    'kg': ['酷狗音乐', '酷狗', 'kg'],
    'kw': ['酷我音乐', '酷我', 'kw'],
    'mg': ['咪咕音乐', '咪咕', 'mg'],
    'bilibili': ['哔哩哔哩', 'bilibili', 'Bilibili'],
  };

  /// A label shared by several old installations is intentionally unresolved.
  static Map<String, String> mapping(
    List<Map<String, Object?>> legacy,
    Iterable<PluginManifest> current,
  ) {
    final installed = {for (final item in current) item.id: item};
    final candidates = <String, Set<String>>{};
    final oldOwners = <String, Set<String>>{};
    for (final row in legacy) {
      final oldId = row['platform'];
      if (oldId is! String || oldId.isEmpty) continue;
      final metadata = row['metadata'];
      Map<String, dynamic>? info;
      try {
        final parsed = metadata is String ? jsonDecode(metadata) : metadata;
        if (parsed is Map) info = Map<String, dynamic>.from(parsed);
      } on FormatException {
        continue;
      }
      if (info == null) continue;
      final declared = info['manifest'];
      final declaredId = declared is Map ? declared['id'] : null;
      String? target;
      if (declaredId is String && installed.containsKey(declaredId)) {
        target = declaredId;
      } else if (declaredId == null) {
        final platform = info['platform'];
        for (final entry in _primary.entries) {
          final id = 'cc.baka.${entry.key}';
          if (entry.value.contains(platform) &&
              installed[id]?.sourceId == '${entry.key}.v1') {
            target = id;
            break;
          }
        }
      }
      if (target == null) continue;
      for (final alias in [oldId, info['platform'], declaredId]) {
        if (alias is! String || alias.isEmpty || alias == target) continue;
        // A currently installed package already owns this exact namespace.
        // Moving it to another package requires explicit user selection.
        if (installed.containsKey(alias)) continue;
        (candidates[alias] ??= {}).add(target);
        (oldOwners[alias] ??= {}).add(oldId);
      }
    }
    return {
      for (final entry in candidates.entries)
        if (entry.value.length == 1 && oldOwners[entry.key]!.length == 1)
          entry.key: entry.value.single,
    };
  }

  /// Rewrite only documented application boundaries. Entity metadata is opaque,
  /// even when it contains keys named providerId, platform, tracks or source.
  static Object? rewrite(Object? value, Map<String, String> aliases) {
    if (value is! Map) return value;
    final result = Map<String, Object?>.from(value);
    void move(Map<String, Object?> map, String field) {
      final old = map[field];
      if (old is String && aliases.containsKey(old)) map[field] = aliases[old];
    }

    if (result['id'] != null &&
        (result['kind'] == 'music' ||
            result.containsKey('platform') ||
            result.containsKey('providerId'))) {
      move(result, 'providerId');
      move(result, 'platform'); // Explicit legacy snapshot readers only.
      return result;
    }
    // Legacy queue wrapper: raw is a known entity only without an outer ID.
    if (result['id'] == null &&
        result['raw'] is Map &&
        (result['platform'] is String || result['providerId'] is String)) {
      move(result, 'platform');
      move(result, 'providerId');
      result['raw'] = rewrite(result['raw'], aliases);
      return result;
    }
    move(result, 'ownerId');
    move(result, 'providerId');
    move(result, 'pluginId'); // Versioned search selection boundary.
    for (final field in ['queue', 'tracks', 'musicList']) {
      final list = result[field];
      if (list is List) {
        result[field] = [for (final entity in list) rewrite(entity, aliases)];
      }
    }
    for (final field in ['lyricSources', 'lyricOffsets', 'artworkOverrides']) {
      final list = result[field];
      if (list is! List) continue;
      result[field] = [
        for (final item in list)
          if (item is Map)
            (() {
              final entry = Map<String, Object?>.from(item);
              move(entry, 'providerId');
              move(entry, 'platform');
              if (field == 'lyricSources') {
                entry['source'] = rewrite(entry['source'], aliases);
              }
              return entry;
            })()
          else
            item,
      ];
    }
    if (result['importSources'] is List) {
      result['importSources'] = [
        for (final item in result['importSources'] as List)
          if (item is Map)
            (() {
              final source = <String, Object?>{
                ...Map<String, Object?>.from(item),
              };
              final owners = <String>{
                for (final field in ['providerId', 'platform', 'pluginHash'])
                  if (source[field] is String) source[field] as String,
              };
              if (owners.length != 1) {
                throw const FormatException(
                  'Conflicting import source ownership',
                );
              }
              final old = owners.single;
              source.remove('platform');
              source.remove('pluginHash');
              source['providerId'] = aliases[old] ?? old;
              return source;
            })()
          else
            item,
      ];
    }
    for (final field in ['sourceKeys', 'source_keys']) {
      if (!result.containsKey(field)) continue;
      final encoded = result[field] is String;
      final keys = encoded
          ? jsonDecode(result[field] as String)
          : result[field];
      if (keys is! List) continue;
      final moved = [
        for (final item in keys)
          (() {
            final pair = item is String ? jsonDecode(item) : item;
            if (pair is! List || pair.length != 2) return item;
            final next = [aliases[pair[0]] ?? pair[0], pair[1]];
            return item is String ? jsonEncode(next) : next;
          })(),
      ];
      result[field] = encoded ? jsonEncode(moved) : moved;
    }
    return result;
  }

  static Future<Map<String, String>> run(
    Iterable<PluginManifest> current, {
    void Function()? checkCurrent,
    Future<void> Function(Map<String, String>)? beforeMigrate,
  }) async {
    checkCurrent?.call();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('plugins.sources.v1');
    if (raw == null) return {};
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // An unreadable old registry supplies no trustworthy identity mapping.
      // Preserve it for recovery without failing an otherwise valid V2 install.
      return {};
    }
    if (decoded is! List) return {};
    final aliases = mapping(
      decoded
          .whereType<Map>()
          .map((v) => Map<String, Object?>.from(v))
          .toList(),
      current,
    );
    if (aliases.isEmpty) return {};
    final already = Map<String, String>.from(
      jsonDecode(prefs.getString(_completedKey) ?? '{}') as Map,
    );
    aliases.removeWhere((old, id) => already[old] == id);
    if (aliases.isEmpty) return {};
    return _migrate(
      aliases,
      prefs,
      already,
      explicit: false,
      beforeMigrate: beforeMigrate,
      checkCurrent: checkCurrent,
    );
  }

  /// Only call after the user selects the previous owner and its replacement.
  /// Alias evidence belongs to the caller; matching sourceId alone is insufficient.
  static Future<void> migrateProviderIdentities(
    Map<String, String> aliases, {
    void Function()? checkCurrent,
    Future<void> Function(Map<String, String>)? beforeMigrate,
  }) async {
    final selected = Map<String, String>.from(aliases)
      ..removeWhere((old, next) => old == next);
    if (selected.isEmpty) return;
    if (selected.entries.any(
      (entry) =>
          entry.key.isEmpty ||
          entry.value.isEmpty ||
          selected.containsKey(entry.value),
    )) {
      throw ArgumentError('Identity replacements must be nonempty and direct');
    }
    final prefs = await SharedPreferences.getInstance();
    final already = Map<String, String>.from(
      jsonDecode(prefs.getString(_completedKey) ?? '{}') as Map,
    );
    await _migrate(
      selected,
      prefs,
      already,
      explicit: true,
      beforeMigrate: beforeMigrate,
      checkCurrent: checkCurrent,
    );
  }

  static Future<void> migrateProviderIdentity({
    required String oldProviderId,
    required String newProviderId,
    void Function()? checkCurrent,
  }) => migrateProviderIdentities({
    oldProviderId: newProviderId,
  }, checkCurrent: checkCurrent);

  static const _tables = [
    'favorites',
    'history',
    'listening_stats',
    'playlist_tracks',
    'playlists',
  ];

  static String? _typedKey(Map<String, Object?> row) {
    try {
      final key = jsonDecode(row['track_key'] as String);
      final track = jsonDecode(row['track_json'] as String);
      if (key is! List ||
          key.length != 2 ||
          key[0] != 'music' ||
          track is! Map ||
          track['kind'] != 'music' ||
          track.containsKey('platform') ||
          track['providerId'] != row['provider_id']) {
        return null;
      }
      Object? normalize(Object? id) {
        if (id is String && id.isNotEmpty) return id;
        if (id is num &&
            id.isFinite &&
            id == id.truncateToDouble() &&
            id.abs() <= 9007199254740991) {
          return id.toInt();
        }
        return null;
      }

      final id = normalize(track['id']);
      final keyId = normalize(key[1]);
      if (id == null || keyId == null || id != keyId) return null;
      return jsonEncode(['music', id]);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static Map<String, Object?> _updates(
    String table,
    Map<String, Object?> row,
    Map<String, String> aliases,
  ) {
    final ownerColumn = table == 'playlists' ? 'owner_id' : 'provider_id';
    final updates = <String, Object?>{};
    final owner = row[ownerColumn];
    if (owner is String && aliases.containsKey(owner)) {
      updates[ownerColumn] = aliases[owner];
    }
    for (final field in ['track_json', 'metadata_json', 'source_keys']) {
      final original = row[field];
      if (original is! String) continue;
      try {
        final String result;
        if (field == 'source_keys') {
          result =
              (rewrite({field: original}, aliases) as Map)[field] as String;
        } else if (field == 'metadata_json') {
          final metadata = jsonDecode(original) as Map;
          // A collection's provider payload can contain queue/tracks/source
          // names too. Only its modeled owner and import provenance may move.
          final known = rewrite({
            if (metadata.containsKey('ownerId')) 'ownerId': metadata['ownerId'],
            if (metadata.containsKey('importSources'))
              'importSources': metadata['importSources'],
          }, aliases) as Map;
          result = jsonEncode({...metadata, ...known});
        } else {
          result = jsonEncode(rewrite(jsonDecode(original), aliases));
        }
        if (result != original) updates[field] = result;
      } on FormatException {
        // Keep damaged historical payloads intact for explicit recovery.
      } on TypeError {
        // A valid JSON scalar/array is still not a trustworthy entity record.
      }
    }
    return updates;
  }

  static Future<void> _backup(
    Transaction txn,
    String table,
    Map<String, Object?> row,
  ) async {
    final record = {
      'table_name': table,
      'original_rowid': row['migration_rowid'],
      'original_json': jsonEncode(row),
    };
    await txn.insert(
      'plugin_identity_migration_backup',
      record,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    // SQLite may reuse rowids after coalescing/deleting rows. Keep each distinct
    // pre-migration snapshot as well as the original V2 recovery table.
    await txn.insert(
      'plugin_identity_migration_backup_versions',
      record,
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  static Map<String, Object?> _coalesce(
    String table,
    Map<String, Object?> target,
    Map<String, Object?> source,
  ) {
    final result = <String, Object?>{};
    int number(Map<String, Object?> row, String key) =>
        (row[key] as num).toInt();
    int earliest(String key) => number(target, key) < number(source, key)
        ? number(target, key)
        : number(source, key);
    int latest(String key) => number(target, key) > number(source, key)
        ? number(target, key)
        : number(source, key);
    switch (table) {
      case 'favorites':
        result['added_at'] = earliest('added_at');
      case 'history':
        result['played_at'] = latest('played_at');
        if (number(source, 'played_at') > number(target, 'played_at')) {
          result['track_json'] = source['track_json'];
        }
      case 'listening_stats':
        for (final key in ['play_count', 'listened_ms']) {
          result[key] = number(target, key) + number(source, key);
        }
        result['last_played_at'] = latest('last_played_at');
        if (number(source, 'last_played_at') >
            number(target, 'last_played_at')) {
          result['track_json'] = source['track_json'];
        }
      case 'playlist_tracks':
        result['position'] = earliest('position');
        result['manual'] = latest('manual');
        // Preserve all import ownership; a manual member stays manual.
        final keys = <Object?>[];
        for (final row in [target, source]) {
          final items = jsonDecode(row['source_keys'] as String) as List;
          for (final item in items) {
            if (!keys.contains(item)) keys.add(item);
          }
        }
        result['source_keys'] = jsonEncode(keys);
    }
    return result;
  }

  static Future<Map<String, String>> _migrate(
    Map<String, String> aliases,
    SharedPreferences prefs,
    Map<String, String> already, {
    required bool explicit,
    void Function()? checkCurrent,
    Future<void> Function(Map<String, String>)? beforeMigrate,
  }) async {
    checkCurrent?.call();
    final db = (await LibraryDb.open()).database;
    final active = Map<String, String>.from(aliases);
    await db.transaction((txn) async {
      checkCurrent?.call();
      final tables = <String, List<Map<String, Object?>>>{};
      for (final table in _tables) {
        tables[table] = await txn.rawQuery(
          'SELECT rowid AS migration_rowid, * FROM $table',
        );
      }
      // Preflight all unique constraints before rewriting any references. An
      // ambiguous owner remains intact across every table and queue preference.
      final blocked = <String>{};
      for (final table in _tables.where((table) => table != 'playlists')) {
        final groups = <String, List<Map<String, Object?>>>{};
        for (final row in tables[table]!) {
          final owner = row['provider_id'] as String;
          if (active.containsKey(owner) && _typedKey(row) == null) {
            if (explicit) {
              throw StateError('plugin_identity_collision_unproven');
            }
            blocked.add(owner);
          }
          final key = jsonEncode([
            if (table == 'playlist_tracks') row['playlist_id'],
            active[owner] ?? owner,
            row['track_key'],
          ]);
          (groups[key] ??= []).add(row);
        }
        for (final group in groups.values.where((rows) => rows.length > 1)) {
          final oldOwners = group
              .map((row) => row['provider_id'] as String)
              .where(active.containsKey)
              .toSet();
          if (oldOwners.isEmpty) continue;
          final typed = group.map(_typedKey).toSet();
          final proven = typed.length == 1 && !typed.contains(null);
          if (!proven || (!explicit && oldOwners.length > 1)) {
            if (explicit) {
              throw StateError('plugin_identity_collision_unproven');
            }
            blocked.addAll(oldOwners);
          }
        }
      }
      // An alias set may name one installation by hash and display label.
      // Block the whole destination group when any alias is ambiguous.
      final blockedTargets = blocked.map((old) => active[old]).toSet();
      active.removeWhere((old, target) => blockedTargets.contains(target));
      if (active.isEmpty) return;
      await beforeMigrate?.call(Map.unmodifiable(active));
      checkCurrent?.call();
      await txn.execute(
        '''CREATE TABLE IF NOT EXISTS plugin_identity_migration_backup
        (table_name TEXT NOT NULL, original_rowid INTEGER NOT NULL,
         original_json TEXT NOT NULL, PRIMARY KEY(table_name,original_rowid))''',
      );
      await txn.execute(
        '''CREATE TABLE IF NOT EXISTS plugin_identity_migration_backup_versions
        (table_name TEXT NOT NULL, original_rowid INTEGER NOT NULL,
         original_json TEXT NOT NULL,
         PRIMARY KEY(table_name,original_rowid,original_json))''',
      );
      for (final table in _tables) {
        for (final original in tables[table]!) {
          final rowid = original['migration_rowid'] as int;
          // A previous iteration may already have coalesced this row.
          final saved = await txn.rawQuery(
            'SELECT rowid AS migration_rowid, * FROM $table WHERE rowid = ?',
            [rowid],
          );
          if (saved.isEmpty) continue;
          final row = saved.single;
          final ownerColumn = table == 'playlists' ? 'owner_id' : 'provider_id';
          final updates = _updates(table, row, active);
          if (updates.isEmpty) continue;
          await _backup(txn, table, original);
          if (updates.containsKey(ownerColumn) && table != 'playlists') {
            final matches = await txn.rawQuery(
              'SELECT rowid AS migration_rowid, * FROM $table '
              'WHERE provider_id = ? AND track_key = ?'
              '${table == 'playlist_tracks' ? ' AND playlist_id = ?' : ''}',
              [
                updates[ownerColumn],
                row['track_key'],
                if (table == 'playlist_tracks') row['playlist_id'],
              ],
            );
            if (matches.isNotEmpty) {
              final target = matches.single;
              await _backup(txn, table, target);
              final source = {...row, ...updates};
              final merged = _coalesce(table, target, source);
              await txn.update(
                table,
                merged,
                where: 'rowid = ?',
                whereArgs: [target['migration_rowid']],
              );
              await txn.delete(table, where: 'rowid = ?', whereArgs: [rowid]);
              continue;
            }
          }
          await txn.update(
            table,
            updates,
            where: 'rowid = ?',
            whereArgs: [rowid],
          );
        }
      }
      checkCurrent?.call();
    });
    if (active.isEmpty) return {};
    await _migratePreferences(prefs, active, checkCurrent: checkCurrent);
    checkCurrent?.call();
    await _writePreference(
      prefs,
      _completedKey,
      jsonEncode({...already, ...active}),
      'plugin_identity_migration_not_saved',
    );
    return Map.unmodifiable(active);
  }

  static Future<void> _writePreference(
    SharedPreferences prefs,
    String key,
    Object value,
    String failure,
  ) async {
    try {
      final saved = value is List<String>
          ? await prefs.setStringList(key, value)
          : await prefs.setString(key, value as String);
      if (!saved) throw StateError(failure);
    } catch (_) {
      // SharedPreferences caches writes optimistically, including failures.
      await prefs.reload();
      rethrow;
    }
  }

  static Future<void> _migratePreferences(
    SharedPreferences prefs,
    Map<String, String> aliases, {
    void Function()? checkCurrent,
  }) async {
    Future<void> save(String key, Object value) async {
      checkCurrent?.call();
      final backup = '$_priorPreferencePrefix$key';
      final original = prefs.get(key);
      if (!prefs.containsKey(backup) && original != null) {
        await _writePreference(
          prefs,
          backup,
          original,
          'plugin_identity_backup_not_saved',
        );
      }
      await _writePreference(
        prefs,
        key,
        value,
        'plugin_identity_migration_not_saved',
      );
    }

    for (final key in prefs.getKeys().toList()) {
      final value = prefs.get(key);
      if (const {
        'home.platform.v1',
        'home.provider.v2',
        'musicInput.importProvider.v2',
        'musicInput.playProvider.v2',
        'musicInput.importPlugin',
        'musicInput.playPlugin',
      }.contains(key)) {
        if (value is String && aliases.containsKey(value)) {
          await save(key, aliases[value]!);
        }
      } else if (key.startsWith('player.') ||
          key.startsWith('workspace.queue') ||
          key == 'search.selection.v1' ||
          key == 'search.lyricSelection.v1' ||
          key == 'search.selection.v2' ||
          key == 'search.lyricSelection.v2') {
        if (value is! String) continue;
        try {
          final next = jsonEncode(rewrite(jsonDecode(value), aliases));
          if (next != value) await save(key, next);
        } on FormatException {
          // Invalid saved state remains available for recovery.
        }
      } else if ((key.startsWith('collection.sort.v1.') ||
          key.startsWith('collection.sort.v2.'))) {
        final prefix = key.startsWith('collection.sort.v2.')
            ? 'collection.sort.v2.'
            : 'collection.sort.v1.';
        final custom = key.endsWith('.custom');
        try {
          final identity = jsonDecode(
            key.substring(
              prefix.length,
              custom ? key.length - '.custom'.length : null,
            ),
          );
          if (identity is! List || identity.length != 4) continue;
          final owner = identity[1];
          identity[1] = aliases[owner] ?? owner;
          final nextKey =
              '$prefix${jsonEncode(identity)}${custom ? '.custom' : ''}';
          Object? next = value;
          if (custom && value is List<String>) {
            next = value
                .map((item) {
                  try {
                    final pair = jsonDecode(item);
                    if (pair is List &&
                        (pair.length == 2 || pair.length == 3)) {
                      return jsonEncode([
                        aliases[pair[0]] ?? pair[0],
                        ...pair.skip(1),
                      ]);
                    }
                  } on FormatException {
                    /* retain malformed order entries */
                  }
                  return item;
                })
                .toSet()
                .toList();
          }
          if (nextKey != key) {
            // Keep the destination's visible order, then append any source
            // members it did not already arrange. Original keys remain intact.
            if (custom &&
                next is List<String> &&
                prefs.get(nextKey) is List<String>) {
              final previous = prefs.getStringList(nextKey)!;
              final combined = {...previous, ...next}.toList();
              if (jsonEncode(combined) != jsonEncode(previous)) {
                await save(nextKey, combined);
              }
            } else if (!prefs.containsKey(nextKey) && next != null) {
              await save(nextKey, next);
            }
          } else if (next != null && jsonEncode(next) != jsonEncode(value)) {
            await save(key, next);
          }
        } on FormatException {
          // Keep malformed custom-order storage intact.
        }
      } else if (key.startsWith('home.randomTag.v2.')) {
        const prefix = 'home.randomTag.v2.';
        final next = aliases[key.substring(prefix.length)];
        if (next != null &&
            !prefs.containsKey('$prefix$next') &&
            value is String) {
          await save('$prefix$next', value);
        }
      }
    }
  }
}
