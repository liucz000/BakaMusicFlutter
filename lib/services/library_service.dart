import 'package:baka_music/l10n/strings.dart';

import 'dart:isolate';
// 本地库服务：歌单 / 收藏 / 播放历史 / 备份 v3 导入导出。
//
// 播放历史在每次成功出声后由 PlayerService 调 [recordPlayed] 记录。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:sqflite/sqflite.dart'
    show ConflictAlgorithm, Database, Transaction;

import '../rust/bridge.dart';
import '../plugins/plugin_contract.dart' show normalizeEntityId;
import 'playlist_sync_fetcher.dart';
import '../data/backup/backup_v3.dart';
import '../data/db/library_db.dart';
import '../data/model/models.dart';
import 'collection_sort_preferences.dart';
import 'local_library_service.dart';

// Explicit worker entry points keep database/notifier/PlayerService listeners
// out of the isolate message. A closure in a service method can capture the
// shared context of a later transaction closure, including `this`.
List<Map<String, Object?>> _encodeImportedPlaylistRows(
  Map<String, dynamic> sheet,
) => [
  for (final item in (sheet['musicList'] as List).cast<Map>())
    {
      'provider_id': item['providerId'] as String,
      'track_key': jsonEncode(['music', normalizeEntityId(item['id'])]),
      'track_json': jsonEncode(
        Track.fromSnapshot(Map<String, dynamic>.from(item)).toPluginJson(),
      ),
    },
];

List<Map<String, Object?>> _encodePlaylistTrackRows(List<Track> tracks) => [
  for (final track in tracks)
    {
      'provider_id': track.providerId,
      'track_key': jsonEncode(['music', normalizeEntityId(track.id)]),
      'track_json': jsonEncode(track.toPluginJson()),
    },
];

// Preserve the existing backup codec's playlist JSON projection. Favorites keep
// their original scalar JSON; database writes and provenance remain in Rust.
List<Map<String, dynamic>> _cloudBackupSheets(
  List<Map<String, dynamic>> sheets,
) => [
  for (final sheet in sheets)
    {
      ...sheet,
      'musicList': sheet['id'] == 'favorite'
          ? sheet['musicList']
          : [
              for (final item
                  in (sheet['musicList'] as List).cast<Map<String, dynamic>>())
                Track.fromSnapshot(item).toPluginJson(),
            ],
    },
];

class PlaylistSummary {
  PlaylistSummary({
    required this.id,
    required this.ownerId,
    required this.title,
    required this.trackCount,
    required this.createdAt,
    this.metadata = const {},
    this.fallbackArtwork,
  });

  final String id;
  final String ownerId;
  final String title;
  final int trackCount;
  final int createdAt;
  final Map<String, dynamic> metadata;
  final String? fallbackArtwork;
  bool get canSync => (metadata['importSources'] as List?)?.isNotEmpty == true;

  String? get artwork {
    final cover = metadata['artwork'];
    return cover is String && cover.trim().isNotEmpty
        ? cover.trim()
        : fallbackArtwork;
  }
}

class ListeningStatsSummary {
  const ListeningStatsSummary({
    required this.totalPlayCount,
    required this.totalListenedMs,
    required this.uniqueTrackCount,
    this.topTrack,
    this.topTrackPlayCount = 0,
  });

  static const empty = ListeningStatsSummary(
    totalPlayCount: 0,
    totalListenedMs: 0,
    uniqueTrackCount: 0,
  );

  final int totalPlayCount;
  final int totalListenedMs;
  final int uniqueTrackCount;
  final Track? topTrack;
  final int topTrackPlayCount;
}

class LibraryImportResult {
  const LibraryImportResult({
    required this.playlistCount,
    required this.plugins,
  });

  final int playlistCount;
  final List<BackupPlugin> plugins;
}

class LibraryService {
  static final listeningRevision = ValueNotifier<int>(0);
  static final historyRevision = ValueNotifier<int>(0);
  static void notifyPluginIdentitiesMigrated() {
    _instance?.favoritesRevision.value++;
    _instance?.playlistsRevision.value++;
    listeningRevision.value++;
    historyRevision.value++;
  }

  LibraryService._(this._db) {
    LocalLibraryService.favoritesRevision.addListener(
      () => favoritesRevision.value++,
    );
  }

  static LocalLibraryService? _localLibrary;
  static void bindLocalLibrary(LocalLibraryService? library) {
    _localLibrary = library;
    _instance?.favoritesRevision.value++;
  }

  /// Shared player actions use the same native library as local browsing.
  /// This binding grants no file access; native commands validate identities.
  Future<LocalLibraryService> localLibraryFor(Track track) async {
    final library = _localLibrary;
    final assetId = track.raw['assetId'];
    if (!track.isLocal ||
        library == null ||
        assetId is! String ||
        assetId.isEmpty ||
        track.id is! String ||
        (track.id as String).isEmpty) {
      throw StateError('local_favorite_library_unavailable');
    }
    return library;
  }

  /// Bounded adoption at local startup. Orphaned legacy records remain intact;
  /// only Rust-confirmed track/asset pairs are removed from the legacy store.
  Future<void> adoptLocalFavorites(LocalLibraryService library) async {
    String cursor = '';
    while (true) {
      final rows = await _database.query(
        'favorites',
        where: 'provider_id = ? AND track_key > ?',
        whereArgs: [Track.localProviderId, cursor],
        orderBy: 'track_key',
        limit: 100,
      );
      if (rows.isEmpty) return;
      for (final row in rows) {
        cursor = row['track_key'] as String;
        Object? json;
        try {
          json = jsonDecode(row['track_json'] as String);
        } on FormatException {
          continue;
        }
        final assetId = json is Map ? json['assetId'] : null;
        if (assetId is! String) continue;
        Object? trackId = json is Map ? json['id'] : null;
        if (trackId == null) {
          // Early local favorites stored only assetId in their payload. The
          // versioned index now wraps their original string identity.
          try {
            final key = jsonDecode(cursor);
            if (key is List && key.length == 2 && key[0] == 'music') {
              trackId = key[1];
            }
          } on FormatException {
            trackId = cursor;
          }
        }
        if (trackId is! String || trackId.isEmpty) continue;
        try {
          await library.setFavorite(
            trackId: trackId,
            assetId: assetId,
            favorite: true,
          );
        } on RustBridgeException catch (error) {
          if (!error.message.contains('local_library_asset_missing')) {
            rethrow;
          }
          continue;
        }
        await _database.delete(
          'favorites',
          where: 'provider_id = ? AND track_key = ?',
          whereArgs: [Track.localProviderId, cursor],
        );
      }
    }
  }

  final LibraryDb _db;
  static LibraryService? _instance;
  final favoritesRevision = ValueNotifier(0);
  final playlistsRevision = ValueNotifier(0);
  final _syncFetcher = PlaylistSyncFetcher();
  final _syncing =
      <String, ({Object scope, Future<Map<String, dynamic>> future})>{};
  bool isSyncingPlaylist(String id) =>
      _syncing[id]?.scope == RustBridge.instance.playlistSyncScope;

  /// 喜欢歌单的固定 id。
  static const favoritePlaylistId = 'favorite';

  static Future<LibraryService> open() async {
    if (_instance != null) return _instance!;
    final db = await LibraryDb.open();
    _instance = LibraryService._(db);
    return _instance!;
  }

  static LibraryService get instance {
    final service = _instance;
    if (service == null) throw StateError('LibraryService.open() not called');
    return service;
  }

  Database get _database => _db.database;

  Track _trackFromJson(String json, String providerId) {
    final track = Track.fromSnapshot(jsonDecode(json) as Map<String, dynamic>);
    if (track.providerId != providerId) {
      throw const FormatException('Stored track ownership mismatch');
    }
    return track;
  }

  String _trackKey(Track t) => jsonEncode(['music', normalizeEntityId(t.id)]);

  // ---- 收藏 ----

  Future<bool> isFavorite(Track track) async {
    if (track.isLocal) {
      return (await localLibraryFor(track)).isFavorite(track.id as String);
    }
    final rows = await _database.query(
      'favorites',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [track.providerId, _trackKey(track)],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 返回切换后的状态（true = 已收藏）。
  Future<bool> toggleFavorite(Track track) async {
    if (track.isLocal) {
      final library = await localLibraryFor(track);
      final favorite = !await library.isFavorite(track.id as String);
      await library.setFavorite(
        trackId: track.id as String,
        assetId: track.raw['assetId'] as String,
        favorite: favorite,
      );
      return favorite;
    }
    final db = _database;
    final key = _trackKey(track);
    final exists = await db.query(
      'favorites',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [track.providerId, key],
      limit: 1,
    );
    if (exists.isNotEmpty) {
      await db.delete(
        'favorites',
        where: 'provider_id = ? AND track_key = ?',
        whereArgs: [track.providerId, key],
      );
      favoritesRevision.value++;
      return false;
    }
    await db.transaction((txn) async {
      final latest = await txn.rawQuery(
        'SELECT MAX(added_at) AS latest FROM favorites',
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      final previous = (latest.single['latest'] as int?) ?? 0;
      await txn.insert('favorites', {
        'provider_id': track.providerId,
        'track_key': key,
        'track_json': jsonEncode(track.toPluginJson()),
        'added_at': now > previous ? now : previous + 1,
      });
    });
    favoritesRevision.value++;
    return true;
  }

  Future<List<Track>> favorites() async {
    final rows = await _database.query(
      'favorites',
      columns: ['provider_id', 'track_json'],
      orderBy: 'added_at DESC',
    );
    return decodeLibraryTracks(rows);
  }

  Future<void> removeFavorite(Track track) async {
    if (track.isLocal) {
      final library = await localLibraryFor(track);
      await library.setFavorite(
        trackId: track.id as String,
        assetId: track.raw['assetId'] as String,
        favorite: false,
      );
      return;
    }
    await _database.delete(
      'favorites',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [track.providerId, _trackKey(track)],
    );
    favoritesRevision.value++;
  }

  // ---- 播放历史 ----

  Future<void> recordPlayed(Track track) async {
    final db = _database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.insert('history', {
      'provider_id': track.providerId,
      'track_key': _trackKey(track),
      'track_json': jsonEncode(track.toPluginJson()),
      'played_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    // 历史上限 500 条。
    await db.execute(
      'DELETE FROM history WHERE rowid IN '
      '(SELECT rowid FROM history ORDER BY played_at DESC LIMIT -1 OFFSET 500)',
    );
    listeningRevision.value++;
    historyRevision.value++;
  }

  Future<List<Track>> history({int limit = 100, bool localOnly = false}) async {
    final rows = await _database.query(
      'history',
      where: localOnly ? 'provider_id = ?' : null,
      whereArgs: localOnly ? [Track.localProviderId] : null,
      orderBy: 'played_at DESC',
      limit: limit,
    );
    return decodeLibraryTracks(rows);
  }

  Future<void> removeFromHistory(Track track) async {
    await _database.delete(
      'history',
      where: 'provider_id = ? AND track_key = ?',
      whereArgs: [track.providerId, _trackKey(track)],
    );
    listeningRevision.value++;
    historyRevision.value++;
  }

  Future<void> clearHistory() async {
    await _database.delete('history');
    listeningRevision.value++;
    historyRevision.value++;
  }

  // ---- 听歌统计 ----

  /// 成功起播一次后调用。曲目完整 JSON 始终以最新一次解析结果覆盖，计数累加。
  Future<void> recordPlayStarted(Track track) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = _trackKey(track);
    await _database.transaction((txn) async {
      final changed = await txn.rawUpdate(
        '''
        UPDATE listening_stats
        SET track_json = ?, play_count = play_count + 1, last_played_at = ?
        WHERE provider_id = ? AND track_key = ?
      ''',
        [jsonEncode(track.toPluginJson()), now, track.providerId, key],
      );
      if (changed == 0) {
        await txn.insert('listening_stats', {
          'provider_id': track.providerId,
          'track_key': key,
          'track_json': jsonEncode(track.toPluginJson()),
          'play_count': 1,
          'listened_ms': 0,
          'last_played_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    listeningRevision.value++;
  }

  /// 把播放器实际走过的 position 差值写入累计时长。
  Future<void> addListenedDuration(Track track, int milliseconds) async {
    if (milliseconds <= 0) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = _trackKey(track);
    await _database.transaction((txn) async {
      final changed = await txn.rawUpdate(
        '''
        UPDATE listening_stats
        SET track_json = ?, listened_ms = listened_ms + ?, last_played_at = ?
        WHERE provider_id = ? AND track_key = ?
      ''',
        [
          jsonEncode(track.toPluginJson()),
          milliseconds,
          now,
          track.providerId,
          key,
        ],
      );
      if (changed == 0) {
        await txn.insert('listening_stats', {
          'provider_id': track.providerId,
          'track_key': key,
          'track_json': jsonEncode(track.toPluginJson()),
          'play_count': 0,
          'listened_ms': milliseconds,
          'last_played_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    listeningRevision.value++;
  }

  /// Cumulative local counts, independent of the bounded recent-history list.
  Future<Map<String, int>> localPlayCounts({List<String>? trackIds}) async {
    final counts = <String, int>{};
    void acceptRows(Iterable<Map> rows) {
      for (final row in rows) {
        counts[(jsonDecode(row['track_key'] as String) as List)[1] as String] =
            (row['play_count'] as num).toInt();
      }
    }

    const where = 'provider_id = ? AND play_count > 0';
    const columns = ['track_key', 'play_count'];
    if (trackIds == null) {
      acceptRows(
        await _database.query(
          'listening_stats',
          columns: columns,
          where: where,
          whereArgs: [Track.localProviderId],
        ),
      );
      return counts;
    }
    // Platform SQLite need not provide JSON functions. Bound parameter batches
    // stay below Android SQLite's variable limit and use canonical track keys.
    // Send bounded groups together to avoid a platform round trip per query,
    // without holding an unbounded request/result or starting a write transaction.
    const querySize = 400;
    const queriesPerBatch = 16;
    for (var offset = 0; offset < trackIds.length;) {
      final batch = _database.batch();
      for (
        var query = 0;
        query < queriesPerBatch && offset < trackIds.length;
        query++, offset += querySize
      ) {
        final keys = trackIds
            .skip(offset)
            .take(querySize)
            .map((id) => jsonEncode(['music', id]))
            .toList();
        batch.query(
          'listening_stats',
          columns: columns,
          where:
              '$where AND track_key IN (${List.filled(keys.length, '?').join(',')})',
          whereArgs: [Track.localProviderId, ...keys],
        );
      }
      for (final rows in await batch.apply()) {
        acceptRows((rows as List).cast<Map>());
      }
    }
    return counts;
  }

  Future<ListeningStatsSummary> listeningStatsSummary({
    bool localOnly = false,
  }) async {
    final aggregate = (await _database.rawQuery('''
      SELECT COUNT(*) AS track_count,
             COALESCE(SUM(play_count), 0) AS play_count,
             COALESCE(SUM(listened_ms), 0) AS listened_ms
      FROM listening_stats
      ${localOnly ? 'WHERE provider_id = ?' : ''}
    ''', localOnly ? [Track.localProviderId] : [])).single;
    final topRows = await _database.query(
      'listening_stats',
      where: localOnly ? 'provider_id = ?' : null,
      whereArgs: localOnly ? [Track.localProviderId] : null,
      orderBy: 'play_count DESC, listened_ms DESC, last_played_at DESC',
      limit: 1,
    );
    Track? topTrack;
    var topTrackPlayCount = 0;
    if (topRows.isNotEmpty) {
      final row = topRows.single;
      topTrackPlayCount = (row['play_count'] as num?)?.toInt() ?? 0;
      try {
        topTrack = _trackFromJson(
          row['track_json'] as String,
          row['provider_id'] as String,
        );
      } catch (_) {
        // 单条旧数据损坏时，总计仍可正常展示。
      }
    }
    return ListeningStatsSummary(
      totalPlayCount: (aggregate['play_count'] as num?)?.toInt() ?? 0,
      totalListenedMs: (aggregate['listened_ms'] as num?)?.toInt() ?? 0,
      uniqueTrackCount: (aggregate['track_count'] as num?)?.toInt() ?? 0,
      topTrack: topTrack,
      topTrackPlayCount: topTrackPlayCount,
    );
  }

  // ---- 歌单 ----

  Future<String> saveImportedPlaylist(Map<String, dynamic> sheet) async {
    if (sheet.containsKey('platform')) {
      throw const FormatException('Legacy imported playlist ownership');
    }
    final ownerId = sheet['ownerId'] as String;
    if (ownerId.trim().isEmpty) {
      throw const FormatException('Imported playlist owner is empty');
    }
    final id = 'import:${jsonEncode([ownerId, sheet['id']])}';
    final metadata = Map<String, dynamic>.of(sheet)
      ..remove('musicList')
      ..remove('importOwnership');
    final hasSources = (metadata['importSources'] as List?)?.isNotEmpty == true;
    final rows = hasSources
        ? <Map<String, Object?>>[]
        : await compute(_encodeImportedPlaylistRows, sheet);
    if ((sheet['musicList'] as List).isEmpty) throw FormatException(tr("歌单为空"));
    await _database.transaction((txn) async {
      await txn.insert('playlists', {
        'id': id,
        'owner_id': ownerId,
        'title': sheet['title'],
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'sort': await _nextPlaylistSort(txn, prepend: true),
        'metadata_json': jsonEncode(metadata),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      final incoming = (metadata['importSources'] as List?) ?? const [];
      if (incoming.isEmpty) {
        await _prependPlaylistRows(txn, id, rows);
      } else {
        final stored = (await txn.query(
          'playlists',
          where: 'id = ?',
          whereArgs: [id],
        )).single;
        final previous = stored['metadata_json'] == null
            ? <String, dynamic>{}
            : Map<String, dynamic>.from(
                jsonDecode(stored['metadata_json'] as String) as Map,
              );
        final sources = <String, dynamic>{
          for (final source in [
            ...(previous['importSources'] as List? ?? []),
            ...incoming,
          ])
            jsonEncode([source['providerId'], source['input']]): source,
        }.values.toList();
        await _applySyncPlan(
          txn,
          id,
          sources: sources,
          snapshots: [
            for (final source in incoming)
              {'source': source, 'musicList': sheet['musicList']},
          ],
          partial: true,
        );
        final next = jsonEncode({...previous, 'importSources': sources});
        if (next != stored['metadata_json']) {
          await txn.update(
            'playlists',
            {'metadata_json': next},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }
    });
    playlistsRevision.value++;
    return id;
  }

  /// Fetch outside the transaction; re-read current rows under the write lock so
  /// concurrent manual additions remain manual. All sources succeed or none apply.
  Future<Map<String, dynamic>> syncImportedPlaylist(String id) {
    final scope = RustBridge.instance.playlistSyncScope;
    final existing = _syncing[id];
    if (existing != null && existing.scope == scope) return existing.future;
    late final Future<Map<String, dynamic>> future;
    future = _syncImportedPlaylist(id).whenComplete(() {
      if (identical(_syncing[id]?.future, future)) _syncing.remove(id);
    });
    _syncing[id] = (scope: scope, future: future);
    return future;
  }

  Future<Map<String, dynamic>> _syncImportedPlaylist(String id) async {
    final bridge = RustBridge.instance;
    final session = await bridge.beginPlaylistSync();
    try {
      session.check();
      final stored = await _database.query(
        'playlists',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (stored.isEmpty) throw StateError('Playlist was deleted');
      final metadata =
          jsonDecode(stored.single['metadata_json'] as String? ?? '{}') as Map;
      final sources = (metadata['importSources'] as List?) ?? [];
      if (sources.isEmpty || sources.length > 100) {
        throw StateError('No valid import sources');
      }
      session.check();
      final revision = bridge.catalogRevision.value;
      final contextRevision = bridge.pluginContextRevision;
      void checkContext() {
        session.check();
        if (revision != bridge.catalogRevision.value ||
            contextRevision != bridge.pluginContextRevision ||
            bridge.pluginMutationInProgress) {
          throw StateError('Plugin configuration changed; retry sync');
        }
      }

      checkContext();
      final snapshots = await Future.wait(
        sources.map((source) async {
          final plugin = source['providerId'] as String;
          // Exact plugin identity only: silently routing to another provider risks loss.
          if (!bridge.pluginCatalog.any(
            (p) => p.id == plugin && p.capabilities.contains('links.resolve'),
          )) {
            throw StateError(tr("导入插件未安装或已停用"));
          }
          final result = await _syncFetcher.fetch(
            jsonEncode([
              session.context,
              revision,
              contextRevision,
              plugin,
              source['input'],
            ]),
            plugin,
            () async {
              checkContext();
              final result = await bridge.callEntry(
                plugin,
                '__importMusicSheet',
                [
                  source['input'],
                  {'sync': true},
                ],
                workspacePermit: session.pluginPermit,
              );
              checkContext();
              return Map<String, dynamic>.from(result as Map);
            },
          );
          return {'source': source, 'musicList': result['musicList']};
        }),
      );
      checkContext();
      final result = await session.commit(
        database: _database.path,
        playlist: id,
        sources: sources,
        snapshots: snapshots,
      );
      checkContext();
      if ((result['inserted'] as List).isNotEmpty ||
          (result['updated'] as List).isNotEmpty ||
          (result['deleted'] as List).isNotEmpty) {
        playlistsRevision.value++;
      }
      return result;
    } finally {
      await session.close();
    }
  }

  Future<Map<String, dynamic>> _applySyncPlan(
    Transaction txn,
    String id, {
    required List sources,
    List snapshots = const [],
    bool partial = false,
    List? ownership,
  }) async {
    final existing = await txn.query(
      'playlist_tracks',
      where: 'playlist_id = ?',
      whereArgs: [id],
      orderBy: 'position, rowid_index',
    );
    final plan = Map<String, dynamic>.from(
      await RustBridge.instance.callEntry('', '__playlistSyncPlan', [
        {
          'existing': existing,
          'sources': sources,
          'snapshots': snapshots,
          'partial': partial,
          if (ownership != null) ...{'restore': true, 'ownership': ownership},
        },
      ]) as Map,
    );
    final batch = txn.batch();
    for (final row in plan['deleted'] as List) {
      batch.delete(
        'playlist_tracks',
        where: 'playlist_id = ? AND provider_id = ? AND track_key = ?',
        whereArgs: [id, row['provider_id'], row['track_key']],
      );
    }
    for (final row in plan['inserted'] as List) {
      batch.insert('playlist_tracks', {
        'playlist_id': id,
        ...Map<String, Object?>.from(row as Map),
      });
    }
    for (final row in plan['updated'] as List) {
      batch.update(
        'playlist_tracks',
        Map<String, Object?>.from(row as Map),
        where: 'playlist_id = ? AND provider_id = ? AND track_key = ?',
        whereArgs: [id, row['provider_id'], row['track_key']],
      );
    }
    if ((plan['inserted'] as List).isNotEmpty ||
        (plan['updated'] as List).isNotEmpty ||
        (plan['deleted'] as List).isNotEmpty) {
      await batch.commit(noResult: true);
    }
    return plan;
  }

  Future<String> createPlaylist(String title) =>
      _createPlaylist(title, prepend: true);

  Future<String> _createPlaylist(String title, {required bool prepend}) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', 'Playlist title is empty');
    }
    final id = 'pl-${DateTime.now().microsecondsSinceEpoch}';
    await _database.transaction(
      (txn) async => txn.insert('playlists', {
        'id': id,
        'owner_id': 'baka',
        'title': normalizedTitle,
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'sort': await _nextPlaylistSort(txn, prepend: prepend),
      }),
    );
    return id;
  }

  Future<int> _nextPlaylistSort(Transaction txn, {bool prepend = false}) async {
    final rows = await txn.rawQuery(
      'SELECT ${prepend ? 'MIN' : 'MAX'}(sort) AS rank FROM playlists',
    );
    final rank = rows.single['rank'] as int?;
    return rank == null ? 0 : rank + (prepend ? -1 : 1);
  }

  Future<List<PlaylistSummary>> playlists() async {
    final rows = await _database.rawQuery(r'''
      SELECT p.id, p.owner_id, p.title, p.created_at, p.metadata_json,
             COUNT(t.rowid_index) AS track_count
      FROM playlists p
      LEFT JOIN playlist_tracks t ON t.playlist_id = p.id
      GROUP BY p.id
      ORDER BY p.sort, p.rowid_index
    ''');
    final summaries = <PlaylistSummary>[];
    for (final row in rows) {
      final metadataJson = row['metadata_json'] as String?;
      final metadata = metadataJson == null
          ? <String, dynamic>{}
          : (jsonDecode(metadataJson) as Map).cast<String, dynamic>();
      final artwork = metadata['artwork'];
      final explicitArtwork = artwork is String && artwork.trim().isNotEmpty;
      summaries.add(
        PlaylistSummary(
          fallbackArtwork:
              !explicitArtwork && (row['track_count'] as int? ?? 0) > 0
              ? await _playlistArtwork(row['id'] as String)
              : null,
          id: row['id'] as String,
          ownerId: row['owner_id'] as String,
          title: row['title'] as String,
          trackCount: row['track_count'] as int? ?? 0,
          createdAt: row['created_at'] as int,
          metadata: metadata,
        ),
      );
    }
    return summaries;
  }

  // Android's system SQLite does not always include the JSON1 extension.
  // Read bounded pages so finding a cover does not load the entire playlist.
  Future<String?> _playlistArtwork(String playlistId) async {
    const pageSize = 32;
    int? lastPosition;
    int? lastRow;
    while (true) {
      final rows = await _database.query(
        'playlist_tracks',
        columns: ['track_json', 'position', 'rowid_index'],
        where: lastPosition == null
            ? 'playlist_id = ?'
            : 'playlist_id = ? AND position >= ? AND '
                  '(position > ? OR rowid_index > ?)',
        whereArgs: lastPosition == null
            ? [playlistId]
            : [playlistId, lastPosition, lastPosition, lastRow],
        orderBy: 'position, rowid_index',
        limit: pageSize,
      );
      for (final row in rows) {
        try {
          final track = jsonDecode(row['track_json'] as String);
          final artwork = track is Map ? track['artwork'] : null;
          if (artwork is String && artwork.trim().isNotEmpty) {
            return artwork.trim();
          }
        } on FormatException {
          // A damaged cover candidate must not prevent library counts loading.
        }
      }
      if (rows.length < pageSize) return null;
      lastPosition = rows.last['position'] as int;
      lastRow = rows.last['rowid_index'] as int;
    }
  }

  /// 返回 true 表示本次实际加入；false 表示歌单里已有这首歌。
  Future<bool> addToPlaylist(String playlistId, Track track) async {
    return _database.transaction((txn) async {
      final added = await _prependPlaylistRows(txn, playlistId, [
        {
          'provider_id': track.providerId,
          'track_key': _trackKey(track),
          'track_json': jsonEncode(track.toPluginJson()),
        },
      ]);
      return added > 0;
    });
  }

  // Prepend the batch in source order, leaving
  // existing songs in place. Allocate positions inside the write transaction;
  // negative positions also work with existing libraries without reversing them.
  Future<int> _prependPlaylistRows(
    Transaction txn,
    String playlistId,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return 0;
    final current = await txn.rawQuery(
      'SELECT MIN(position) AS minpos FROM playlist_tracks WHERE playlist_id = ?',
      [playlistId],
    );
    var position = ((current.single['minpos'] as int?) ?? 0) - rows.length;
    final batch = txn.batch();
    for (final row in rows) {
      batch.insert('playlist_tracks', {
        'playlist_id': playlistId,
        'position': position++,
        ...row,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      // changes() is reliable even when an ignored insert leaves last_insert_rowid
      // pointing at an earlier successful insert on the same connection.
      batch.rawQuery('SELECT changes() AS added');
      batch.rawUpdate(
        'UPDATE playlist_tracks SET manual = 1 WHERE playlist_id = ? AND provider_id = ? AND track_key = ? AND manual = 0',
        [playlistId, row['provider_id'], row['track_key']],
      );
    }
    final results = await batch.commit();
    var added = 0;
    for (var i = 1; i < results.length; i += 3) {
      added += ((results[i] as List).single as Map)['added'] as int;
    }
    return added;
  }

  Future<void> addTracksToPlaylist(
    String playlistId,
    List<Track> tracks,
  ) async {
    final payload = await compute(_encodePlaylistTrackRows, tracks);
    await _database.transaction((txn) async {
      await _prependPlaylistRows(txn, playlistId, payload);
    });
  }

  Future<List<Track>> playlistTracks(String playlistId) async {
    final rows = await _database.query(
      'playlist_tracks',
      // Sync provenance can be large and is not needed to display/play songs.
      columns: ['provider_id', 'track_json'],
      where: 'playlist_id = ?',
      orderBy: 'position, rowid_index',
      whereArgs: [playlistId],
    );
    return decodeLibraryTracks(rows);
  }

  Future<void> removeFromPlaylist(String playlistId, Track track) =>
      _database.delete(
        'playlist_tracks',
        where: 'playlist_id = ? AND provider_id = ? AND track_key = ?',
        whereArgs: [playlistId, track.providerId, _trackKey(track)],
      );

  Future<void> renamePlaylist(String playlistId, String title) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw ArgumentError.value(title, 'title', 'Playlist title is empty');
    }
    await _database.update(
      'playlists',
      {'title': normalizedTitle},
      where: 'id = ?',
      whereArgs: [playlistId],
    );
  }

  Future<void> deletePlaylist(String playlistId) =>
      deletePlaylists([playlistId]);

  /// Atomic relationship removal; audio files, favorites and queues are separate.
  Future<void> deletePlaylists(List<String> playlistIds) async {
    final ids = List<String>.of(playlistIds);
    final unique = ids.toSet();
    if (unique.length != ids.length) {
      throw ArgumentError('Duplicate playlist IDs');
    }
    if (ids.isEmpty) return;
    await _database.transaction((txn) async {
      for (final id in ids) {
        final rows = await txn.query(
          'playlists',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [id],
        );
        if (rows.isEmpty) {
          throw StateError('Playlist list changed; refresh and retry');
        }
      }
      for (final id in ids) {
        await txn.delete(
          'playlist_tracks',
          where: 'playlist_id = ?',
          whereArgs: [id],
        );
        await txn.delete('playlists', where: 'id = ?', whereArgs: [id]);
      }
    });
    playlistsRevision.value++;
  }

  /// Reject a stale snapshot rather than silently displacing a new playlist.
  Future<void> savePlaylistOrder(List<String> playlistIds) async {
    final ids = List<String>.of(playlistIds);
    final unique = ids.toSet();
    if (unique.length != ids.length) {
      throw ArgumentError('Duplicate playlist IDs');
    }
    await _database.transaction((txn) async {
      final rows = await txn.query('playlists', columns: ['id']);
      final current = rows.map((row) => row['id'] as String).toSet();
      if (current.length != ids.length || !current.containsAll(unique)) {
        throw StateError('Playlist list changed; refresh and retry');
      }
      for (var i = 0; i < ids.length; i++) {
        await txn.update(
          'playlists',
          {'sort': i},
          where: 'id = ?',
          whereArgs: [ids[i]],
        );
      }
    });
    playlistsRevision.value++;
  }

  // ---- 备份 v3 ----

  // ---- 插件注册表 ----

  Future<List<BackupPlugin>> registeredPlugins() async {
    final rows = await _database.query('plugin_registry', orderBy: 'src_url');
    return [
      for (final row in rows)
        BackupPlugin(
          srcUrl: row['src_url'] as String,
          version: row['version'] as String,
        ),
    ];
  }

  /// 首次启动用运行中 catalog 补齐注册表，不覆盖备份恢复出的目标版本。
  Future<void> seedPlugins(Iterable<BackupPlugin> plugins) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = _database.batch();
    for (final plugin in plugins) {
      batch.insert('plugin_registry', {
        'src_url': plugin.srcUrl,
        'version': plugin.version,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  /// 备份恢复或在线重载成功后更新目标版本；源码永不写入数据库。
  Future<void> upsertPlugins(Iterable<BackupPlugin> plugins) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = _database.batch();
    for (final plugin in plugins) {
      batch.insert('plugin_registry', {
        'src_url': plugin.srcUrl,
        'version': plugin.version,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  // ---- 备份 v3 ----

  /// 导出：歌单（含曲目完整 JSON）+ 注册表中的 srcUrl/version。
  Future<String> exportBackup({List<BackupPlugin>? plugins}) async {
    final preferences = await SharedPreferences.getInstance();
    final playlistRows = await _database.query(
      'playlists',
      orderBy: 'sort, rowid_index',
    );
    final sheets = <Map<String, dynamic>>[];
    for (final p in playlistRows) {
      final id = p['id'] as String;
      final tracks = backupCustomOrder(
        preferences,
        await playlistTracks(id),
        ownerId: p['owner_id'] as String,
        id: id,
      );
      sheets.add({
        if (p['metadata_json'] != null)
          ...(jsonDecode(p['metadata_json'] as String) as Map)
              .cast<String, dynamic>(),
        'id': id,
        'ownerId': 'baka',
        'title': p['title'],
        // Exported array is authoritative, not stale desktop display metadata.
        'sortType': 'None',
        if (p['metadata_json'] != null &&
            ((jsonDecode(p['metadata_json'] as String) as Map)['importSources']
                        as List?)
                    ?.isNotEmpty ==
                true)
          'importOwnership': [
            for (final row in await _database.query(
              'playlist_tracks',
              columns: ['provider_id', 'track_json', 'manual', 'source_keys'],
              where: 'playlist_id = ?',
              whereArgs: [id],
            ))
              {
                'providerId': row['provider_id'],
                'kind': 'music',
                'id': (jsonDecode(row['track_json'] as String) as Map)['id'],
                'manual': row['manual'] == 1,
                'sourceKeys': jsonDecode(row['source_keys'] as String),
              },
          ],
        'musicList': [for (final t in tracks) t.toPluginJson()],
      });
    }
    // 收藏作为独立歌单导出（与 MusicFree 的「我喜欢」互通）。
    final favs = backupCustomOrder(
      preferences,
      await favorites(),
      ownerId: 'baka',
      id: favoritePlaylistId,
    );
    if (favs.isNotEmpty) {
      sheets.add({
        'id': favoritePlaylistId,
        'ownerId': 'baka',
        'title': '我喜欢',
        'sortType': 'None',
        'musicList': [for (final t in favs) t.toPluginJson()],
      });
    }
    return createBackupPayloadAsync(
      sheets,
      plugins: plugins ?? await registeredPlugins(),
    );
  }

  /// 导入：歌单并入本地，同时仅持久化插件的 srcUrl/version。
  Future<LibraryImportResult> importCloudBackup(
    String payload, {
    required Map<String, dynamic>? workspacePermit,
  }) async {
    final parsed = await parseBackupPayloadAsync(payload);
    final sheets = await compute(_cloudBackupSheets, parsed.musicSheets);
    final result = await RustBridge.instance.commitCloudBackup(
      database: _database.path,
      sheets: sheets,
      plugins: [
        for (final plugin in parsed.plugins)
          {'srcUrl': plugin.srcUrl, 'version': plugin.version},
      ],
      workspacePermit: workspacePermit,
    );
    if (result['favoritesChanged'] == true) favoritesRevision.value++;
    playlistsRevision.value++;
    return LibraryImportResult(
      playlistCount: result['playlistCount'] as int,
      plugins: List.unmodifiable(parsed.plugins),
    );
  }

  Future<void> updateCloudBackupPlugins(
    Iterable<BackupPlugin> plugins, {
    required Map<String, dynamic>? workspacePermit,
  }) async {
    await RustBridge.instance.commitCloudBackup(
      database: _database.path,
      sheets: [],
      plugins: [
        for (final plugin in plugins)
          {'srcUrl': plugin.srcUrl, 'version': plugin.version},
      ],
      workspacePermit: workspacePermit,
    );
  }

  Future<LibraryImportResult> importBackup(String payload) async {
    final parsed = await parseBackupPayloadAsync(payload);
    var imported = 0;
    for (final sheet in parsed.musicSheets) {
      final musicList = (sheet['musicList'] as List)
          .whereType<Map<String, dynamic>>()
          .map(Track.fromSnapshot)
          .toList();
      if (sheet['id'] == favoritePlaylistId) {
        await _database.transaction((txn) async {
          final latest = await txn.rawQuery(
            'SELECT MAX(added_at) AS latest FROM favorites',
          );
          final now = DateTime.now().millisecondsSinceEpoch;
          final previous = (latest.single['latest'] as int?) ?? 0;
          final base = now > previous ? now : previous + 1;
          final batch = txn.batch();
          for (var i = 0; i < musicList.length; i++) {
            final track = musicList[i];
            batch.insert('favorites', {
              'provider_id': track.providerId,
              'track_key': _trackKey(track),
              'track_json': jsonEncode(track.toPluginJson()),
              'added_at': base + musicList.length - i - 1,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          }
          await batch.commit(noResult: true);
        });
        favoritesRevision.value++;
        imported += 1;
        continue;
      }
      // Restore metadata, membership and provenance in one transaction.
      final newId = 'pl-${DateTime.now().microsecondsSinceEpoch}';
      final title = (sheet['title'] as String?)?.trim();
      final metadata = Map<String, dynamic>.of(sheet)
        ..remove('musicList')
        ..remove('importOwnership');
      final rows = await compute(_encodePlaylistTrackRows, musicList);
      await _database.transaction((txn) async {
        await txn.insert('playlists', {
          'id': newId,
          'owner_id': 'baka',
          'title': title?.isNotEmpty == true ? title : '导入的歌单',
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'sort': await _nextPlaylistSort(txn),
          'metadata_json': jsonEncode(metadata),
        });
        await _prependPlaylistRows(txn, newId, rows);
        if (metadata['importSources'] != null ||
            sheet['importOwnership'] != null) {
          await _applySyncPlan(
            txn,
            newId,
            sources: (metadata['importSources'] as List?) ?? [],
            ownership: (sheet['importOwnership'] as List?) ?? [],
          );
        }
      });
      imported += 1;
    }
    await upsertPlugins(parsed.plugins);
    return LibraryImportResult(
      playlistCount: imported,
      plugins: List.unmodifiable(parsed.plugins),
    );
  }
}

Future<List<Track>> decodeLibraryTracks(List<Map<String, Object?>> rows) =>
    Isolate.run(
      () => rows.map((r) {
        final track = Track.fromSnapshot(
          jsonDecode(r['track_json'] as String) as Map<String, dynamic>,
        );
        if (track.providerId != r['provider_id']) {
          throw const FormatException('Stored track ownership mismatch');
        }
        return track;
      }).toList(),
    );
