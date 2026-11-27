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

  /// Replace only identity fields, never titles, raw business IDs or URLs.
  static Object? rewrite(Object? value, Map<String, String> aliases) {
    if (value is List) return value.map((v) => rewrite(v, aliases)).toList();
    if (value is! Map) return value;
    final result = <String, Object?>{};
    for (final entry in value.entries) {
      final key = entry.key as String;
      if (key == 'pluginHash') {
        final id = entry.value;
        if (id is String && aliases.containsKey(id)) {
          result['providerId'] = aliases[id];
        } else {
          result[key] = id; // Keep unresolved provenance recoverable.
        }
      } else if (const {'platform', 'providerId'}.contains(key) &&
          entry.value is String) {
        result[key] = aliases[entry.value] ?? entry.value;
      } else if (key == 'sourceKeys' || key == 'source_keys') {
        final encoded = entry.value is String;
        final keys = encoded ? jsonDecode(entry.value as String) : entry.value;
        final migrated = keys is List
            ? keys.map((item) {
                final parts = item is String ? jsonDecode(item) : item;
                if (parts is! List || parts.length != 2) return item;
                final pair = [aliases[parts[0]] ?? parts[0], parts[1]];
                return item is String ? jsonEncode(pair) : pair;
              }).toList()
            : keys;
        result[key] = encoded ? jsonEncode(migrated) : migrated;
      } else {
        result[key] = rewrite(entry.value, aliases);
      }
    }
    // Old import sources duplicated the owner in platform and pluginHash.
    if (result.containsKey('providerId') &&
        result.containsKey('input') &&
        result['platform'] == result['providerId']) {
      result.remove('platform');
    }
    return result;
  }

  static Future<void> run(
    Iterable<PluginManifest> current, {
    void Function()? checkCurrent,
  }) async {
    checkCurrent?.call();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('plugins.sources.v1');
    if (raw == null) return;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      // An unreadable old registry supplies no trustworthy identity mapping.
      // Preserve it for recovery without failing an otherwise valid V2 install.
      return;
    }
    if (decoded is! List) return;
    final aliases = mapping(
      decoded
          .whereType<Map>()
          .map((v) => Map<String, Object?>.from(v))
          .toList(),
      current,
    );
    if (aliases.isEmpty) return;
    final already = Map<String, String>.from(
      jsonDecode(prefs.getString(_completedKey) ?? '{}') as Map,
    );
    aliases.removeWhere((old, id) => already[old] == id);
    if (aliases.isEmpty) return;
    final db = (await LibraryDb.open()).database;
    await db.transaction((txn) async {
      checkCurrent?.call();
      await txn.execute(
        '''CREATE TABLE IF NOT EXISTS plugin_identity_migration_backup
        (table_name TEXT NOT NULL, original_rowid INTEGER NOT NULL,
         original_json TEXT NOT NULL, PRIMARY KEY(table_name,original_rowid))''',
      );
      for (final table in [
        'favorites',
        'history',
        'listening_stats',
        'playlist_tracks',
        'playlists',
      ]) {
        final rows = await txn.rawQuery(
          'SELECT rowid AS migration_rowid, * FROM $table',
        );
        for (final row in rows) {
          final updates = <String, Object?>{};
          final owner = row['platform'];
          if (owner is String && aliases.containsKey(owner))
            updates['platform'] = aliases[owner];
          for (final field in ['track_json', 'metadata_json', 'source_keys']) {
            final original = row[field];
            if (original is! String) continue;
            try {
              final result = field == 'source_keys'
                  ? (rewrite({field: original}, aliases) as Map)[field] as String
                  : jsonEncode(rewrite(jsonDecode(original), aliases));
              if (result != original) updates[field] = result;
            } on FormatException {
              // Keep damaged historical payloads intact for explicit recovery.
            }
          }
          if (updates.isEmpty) continue;
          final rowid = row['migration_rowid'] as int;
          await txn.insert('plugin_identity_migration_backup', {
            'table_name': table,
            'original_rowid': rowid,
            'original_json': jsonEncode(row),
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
          // A collision aborts the whole transaction; never merge two owners.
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
    for (final key in prefs.getKeys().where(
      (key) => key.startsWith('player.') || key.startsWith('workspace.queue'),
    )) {
      final value = prefs.get(key);
      if (value is! String) continue;
      Object? parsed;
      try {
        parsed = jsonDecode(value);
      } on FormatException {
        continue;
      }
      final next = jsonEncode(rewrite(parsed, aliases));
      if (next == value) continue;
      checkCurrent?.call();
      final backup = '$_priorPreferencePrefix$key';
      if (!prefs.containsKey(backup) && !await prefs.setString(backup, value)) {
        throw StateError('plugin_identity_backup_not_saved');
      }
      if (!await prefs.setString(key, next))
        throw StateError('plugin_identity_migration_not_saved');
    }
    checkCurrent?.call();
    if (!await prefs.setString(
      _completedKey,
      jsonEncode({...already, ...aliases}),
    )) {
      throw StateError('plugin_identity_migration_not_saved');
    }
  }
}
