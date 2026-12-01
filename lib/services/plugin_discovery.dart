import 'package:baka_music/l10n/strings.dart';

import 'dart:isolate';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
import '../plugins/plugin_contract.dart' show normalizeEntityId;
import '../plugins/plugin_display_name.dart';
import '../rust/bridge.dart';

enum SearchKind {
  music('music', '单曲'),
  album('album', '专辑'),
  artist('artist', '作者'),
  sheet('sheet', '歌单');

  const SearchKind(this.key, this._label);
  final String key, _label;
  String get label => tr(_label);
}

// Search providers may highlight matches; strip only the known highlight tag,
// preserving literal angle brackets and provider-owned raw metadata.
String _displayCreator(Object? value) => (value?.toString() ?? '').replaceAll(
  RegExp(r'</?em\b[^>]*>', caseSensitive: false),
  '',
);

class MusicEntity {
  const MusicEntity({
    required this.providerId,
    required this.kind,
    required this.raw,
  }) : isLocal = false;

  /// Application collections have an owner namespace, not a plugin identity.
  const MusicEntity.local({
    required String ownerId,
    required this.kind,
    required this.raw,
  }) : providerId = ownerId,
       isLocal = true;
  final String providerId;
  final bool isLocal;
  final SearchKind kind;
  final Map<String, dynamic> raw;
  Object? get id => raw['id'];
  String get title =>
      (raw['title'] ?? raw['name'] ?? raw['albumName'] ?? tr("未命名")).toString();
  String? get artwork => [
    raw['artwork'],
    raw['coverImgUrl'],
    raw['coverImg'],
    raw['picUrl'],
    raw['avatar'],
    raw['cover'],
  ].whereType<String>().where((value) => value.trim().isNotEmpty).firstOrNull;
  String get subtitle {
    final creator =
        raw['artist'] ?? raw['author'] ?? raw['creator'] ?? raw['singer'];
    if (creator is Map) {
      return _displayCreator(creator['name'] ?? creator['nickname']);
    }
    if (creator is List) {
      return creator
          .map(
            (v) => _displayCreator(v is Map ? v['name'] ?? v['nickname'] : v),
          )
          .join(' / ');
    }
    return creator == null
        ? pluginDisplayName(providerId)
        : _displayCreator(creator);
  }

  /// Search-only presentation of the provider's album date.
  /// Preserve provider formatting rather than guessing dates or time zones.
  String get searchSubtitle {
    final date = raw['date'];
    if (kind != SearchKind.album || date is! String || date.trim().isEmpty) {
      return subtitle;
    }
    return [if (subtitle.trim().isNotEmpty) subtitle, date.trim()].join(' · ');
  }

  String get description =>
      (raw['description'] ?? raw['desc'] ?? '').toString();
  int? get artistSongCount => _entityCount([
    raw['songCount'],
    raw['musicSize'],
    raw['trackCount'],
    raw['musicCount'],
    raw['song_count'],
    raw['worksNums'],
  ]);
  int? get albumCount => _entityCount([
    raw['albumCount'],
    raw['albumSize'],
    raw['albumNum'],
    raw['album_count'],
  ]);
  int? get trackCount => kind == SearchKind.artist
      ? artistSongCount
      : int.tryParse(
          (raw['worksNum'] ??
                  raw['trackCount'] ??
                  raw['musicNum'] ??
                  raw['total'] ??
                  '')
              .toString(),
        );
  MusicEntity merged(Map<String, dynamic> info) => isLocal
      ? MusicEntity.local(
          ownerId: providerId,
          kind: kind,
          raw: _mergedMetadata(info),
        )
      : MusicEntity(
          providerId: providerId,
          kind: kind,
          raw: _mergedMetadata(info),
        );

  Map<String, dynamic> _mergedMetadata(Map<String, dynamic> info) => {
    ...raw,
    for (final entry in info.entries)
      if (!const {
            'id',
            'providerId',
            'platform',
            'kind',
            'type',
          }.contains(entry.key) &&
          entry.value != null &&
          (entry.value is! String || (entry.value as String).trim().isNotEmpty))
        entry.key: entry.value,
    'id': id,
  };

  Map<String, dynamic> toPluginJson() {
    if (isLocal) throw StateError('local_collection_has_no_provider_reference');
    final canonicalKind = kind == SearchKind.sheet && raw['type'] == 'chart'
        ? 'chart'
        : kind.key;
    if (providerId.isEmpty ||
        (raw.containsKey('providerId') && raw['providerId'] != providerId) ||
        (raw.containsKey('platform') && raw['platform'] != providerId) ||
        (raw.containsKey('kind') && raw['kind'] != canonicalKind)) {
      throw const FormatException('Conflicting collection identity');
    }
    return {
      for (final entry in raw.entries)
        if (!const {'platform', 'providerId', 'kind', 'id'}.contains(entry.key))
          entry.key: entry.value,
      'providerId': providerId,
      'kind': canonicalKind,
      'id': normalizeEntityId(id),
    };
  }
}

int? _entityCount(Iterable<Object?> values) {
  for (final value in values) {
    if (value is! num && value is! String) continue;
    final number = num.tryParse(value.toString());
    if (number != null &&
        number.isFinite &&
        number >= 0 &&
        number == number.truncateToDouble()) {
      return number.toInt();
    }
  }
  return null;
}

MusicEntity _artistPageEntity(MusicEntity artist, Map result, String kind) {
  final metadata = result['entity'];
  var updated = metadata is Map
      ? artist.merged(metadata.cast<String, dynamic>())
      : artist;
  final countKey = kind == 'album' ? 'albumCount' : 'songCount';
  final count = _entityCount([
    metadata is Map ? metadata[countKey] : null,
    result[countKey],
    result['total'],
    result['totalCount'],
  ]);
  if (count != null) updated = updated.merged({countKey: count});
  return updated;
}

class DiscoveryResult {
  const DiscoveryResult(this.items, this.nextCursor, {this.total});
  final List<Map<String, dynamic>> items;
  final String? nextCursor;
  final int? total;
  bool get isEnd => nextCursor == null;
  factory DiscoveryResult.parse(Object? value) {
    if (value is! Map ||
        value['items'] is! List ||
        !value.containsKey('nextCursor'))
      throw const FormatException('Invalid provider page');
    final cursor = value['nextCursor'];
    if (cursor != null && (cursor is! String || cursor.isEmpty))
      throw const FormatException('Invalid next cursor');
    final items = (value['items'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
    return DiscoveryResult(
      items,
      cursor as String?,
      total: value['total'] as int?,
    );
  }
}

List<String> parseHotSearchWords(Object? value) {
  if (value is Map) {
    value = value['items'];
  }
  if (value is Map) value = value['list'] ?? value['hots'];
  if (value is! List) return [];
  final words = <String>{};
  for (final item in value) {
    final word = item is String
        ? item
        : item is Map
        ? item['searchWord'] ??
              item['keyword'] ??
              item['word'] ??
              item['first'] ??
              item['title'] ??
              item['name']
        : null;
    if (word is String && word.trim().isNotEmpty) words.add(word.trim());
  }
  return words.take(30).toList();
}

/// Flatten grouped discovery responses while retaining provider-owned IDs.
List<Map<String, dynamic>> parseDiscoveryCards(Object? value) {
  if (value is Map) value = value['items'];
  if (value is! List) return [];
  return [
    for (final item in value.whereType<Map>())
      if (item['id'] != null)
        item.cast<String, dynamic>()
      else
        ...parseDiscoveryCards(item),
  ];
}

class DiscoveryGroup {
  const DiscoveryGroup(this.title, this.items);
  final String title;
  final List<Map<String, dynamic>> items;
}

class RecommendationSession {
  RecommendationSession({
    required this.pinned,
    required this.groups,
    required this.all,
    required this.selected,
  });
  final List<Map<String, dynamic>> pinned, all;
  final List<DiscoveryGroup> groups;
  Map<String, dynamic> selected;

  factory RecommendationSession.fromJson(Map<String, dynamic> value) =>
      RecommendationSession(
        pinned: parseDiscoveryCards(value['pinned']),
        all: parseDiscoveryCards(value['all']),
        groups: [
          for (final group in (value['groups'] as List).whereType<Map>())
            DiscoveryGroup(
              group['title'].toString(),
              parseDiscoveryCards(group['data']),
            ),
        ],
        selected: Map<String, dynamic>.from(value['selected'] as Map),
      );
}

class DailyRecommendations {
  const DailyRecommendations({
    required this.state,
    this.date,
    this.title,
    this.accountName,
    this.connectUrl,
    this.refreshAt,
    this.sheet,
  });
  final String state;
  final String? date, title, accountName, connectUrl;
  final DateTime? refreshAt;
  final MusicEntity? sheet;
}

class _RecommendationTagState {
  _RecommendationTagState({this.previousSelection});
  final Object? previousSelection;
  String? content;
  RecommendationSession? session;
  int generation = 0;
  final flights = <CachePolicy, Future<RecommendationSession>>{};
}

class PluginDiscovery {
  PluginDiscovery(this.bridge);
  Future<MusicEntity> artistDetails(
    MusicEntity artist, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final plugin = bridge.pluginFor(artist.providerId);
    if (plugin == null || !plugin.capabilities.contains('entities.get')) {
      return artist;
    }
    final result = await bridge.callProviderCapability(
      artist.providerId,
      'entities.get',
      {
        'entity': {...artist.toPluginJson(), 'type': 'artist'},
      },
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    );
    return result is Map
        ? artist.merged(Map<String, dynamic>.from(result))
        : artist;
  }

  final RustBridge bridge;
  Future<DailyRecommendations> dailyRecommendations(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (!supports(providerId, 'discovery.daily')) {
      return const DailyRecommendations(state: 'unsupported');
    }
    final raw = await bridge.callProviderCapability(
      providerId,
      'discovery.daily',
      {'cursor': null, 'limit': 30},
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    );
    if (raw is! Map) {
      throw const FormatException('Invalid daily recommendations');
    }
    final state = raw['state'];
    final title = raw['title'] is String ? raw['title'] as String : null;
    final accountName = raw['accountName'] is String
        ? raw['accountName'] as String
        : null;
    final connectUrl = raw['connectUrl'] is String
        ? raw['connectUrl'] as String
        : null;
    if (state != 'ready') {
      return DailyRecommendations(
        title: title,
        accountName: accountName,
        connectUrl: connectUrl,
        state: switch (state) {
          'unconfigured' ||
          'login_required' ||
          'blocked' ||
          'updating' => state as String,
          _ => 'error',
        },
      );
    }
    final date = raw['date'];
    final refresh = raw['refreshAt'];
    final sheet = raw['sheetItem'];
    if (sheet is! Map ||
        refresh is! num ||
        !refresh.isFinite ||
        refresh.abs() > 8640000000000000) {
      throw const FormatException('Incomplete daily recommendations');
    }
    if (refresh <= DateTime.now().millisecondsSinceEpoch) {
      return DailyRecommendations(
        state: 'updating',
        title: title,
        accountName: accountName,
        connectUrl: connectUrl,
      );
    }
    return DailyRecommendations(
      state: 'ready',
      title: title,
      accountName: accountName,
      connectUrl: connectUrl,
      date: date is String ? date : null,
      refreshAt: DateTime.fromMillisecondsSinceEpoch(
        refresh.toInt(),
        isUtc: true,
      ),
      sheet: MusicEntity(
        providerId: providerId,
        kind: SearchKind.sheet,
        raw: sheet.cast<String, dynamic>(),
      ),
    );
  }

  // Only derived presentation data lives here. Every read first traverses the
  // native raw cache so its TTL and explicit refresh policy remain authoritative.
  static final _states =
      Expando<Map<(String, int, String), _RecommendationTagState>>();
  Map<(String, int, String), _RecommendationTagState> get _tagStates =>
      _states[bridge] ??= {};

  Future<RecommendationSession> recommendationTags(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final context = bridge.pluginContextRevision;
    final permit = workspacePermit ?? await bridge.capturePluginPermit();
    await _checkTagPermit(permit);
    if (context != bridge.pluginContextRevision) {
      throw StateError('provider_context_changed');
    }
    final permitKeys = permit?.keys.toList()?..sort();
    final scope = jsonEncode(
      permitKeys == null
          ? null
          : {for (final key in permitKeys) key: permit![key]},
    );
    final revision = (providerId, context, scope);
    Object? previousSelection;
    for (final entry in _tagStates.entries) {
      if (entry.key.$1 == providerId) {
        previousSelection =
            entry.value.session?.selected['id'] ??
            entry.value.previousSelection;
      }
    }
    _tagStates.removeWhere((key, state) {
      final retired = key.$1 == providerId && key != revision;
      if (retired) state.generation++;
      return retired;
    });
    var state = _tagStates[revision];
    if (state == null) {
      if (_tagStates.length >= 64) {
        _tagStates.remove(_tagStates.keys.first)!.generation++;
      }
      state = _tagStates[revision] = _RecommendationTagState(
        previousSelection: previousSelection,
      );
    }
    final pending =
        state.flights[CachePolicy.refresh] ?? state.flights[cachePolicy];
    if (pending != null) return pending;
    final current = state;
    if (cachePolicy == CachePolicy.refresh) current.generation++;
    final generation = current.generation;
    late final Future<RecommendationSession> flight;
    flight =
        _readRecommendationTags(
          providerId,
          revision.$2,
          current,
          generation,
          workspacePermit: permit,
          cachePolicy: cachePolicy,
        ).whenComplete(() {
          if (identical(current.flights[cachePolicy], flight)) {
            current.flights.remove(cachePolicy);
          }
        });
    current.flights[cachePolicy] = flight;
    return flight;
  }

  Future<void> _checkTagPermit(Map<String, dynamic>? permit) async {
    if (permit == null) return;
    final valid = await bridge.callEntry('', '__workspace', [
      {
        'version': 1,
        'command': {'op': 'check', 'permit': permit, 'capability': 'plugin'},
      },
    ]);
    if (valid != true) throw StateError('workspace_plugin_permit_expired');
  }

  Future<RecommendationSession> _readRecommendationTags(
    String providerId,
    int revision,
    _RecommendationTagState state,
    int generation, {
    Map<String, dynamic>? workspacePermit,
    required CachePolicy cachePolicy,
  }) async {
    void checkCurrent() {
      if (revision != bridge.pluginContextRevision ||
          generation != state.generation) {
        throw StateError('provider_context_changed');
      }
    }

    final tags = <Map<String, dynamic>>[];
    if (supports(providerId, 'discovery.playlistTags')) {
      final seen = <String>{};
      String? cursor;
      do {
        checkCurrent();
        final raw = await bridge.callProviderCapability(
          providerId,
          'discovery.playlistTags',
          {'cursor': cursor, 'limit': 100},
          workspacePermit: workspacePermit,
          cachePolicy: cachePolicy,
        );
        final page = DiscoveryResult.parse(raw);
        checkCurrent();
        tags.addAll(page.items);
        final pinned = (raw as Map)['pinned'];
        if (pinned != null) {
          if (pinned is! List) {
            throw const FormatException('Invalid pinned playlist tags');
          }
          tags.add({'pinned': pinned});
        }
        cursor = page.nextCursor;
        if (cursor != null && (!seen.add(cursor) || seen.length >= 100)) {
          throw const FormatException(
            'Playlist tag pagination did not complete',
          );
        }
      } while (cursor != null);
    }
    checkCurrent();
    final content = jsonEncode(tags);
    if (state.content == content && state.session != null) {
      return state.session!;
    }
    final prefs = await SharedPreferences.getInstance();
    await _checkTagPermit(workspacePermit);
    checkCurrent();
    final previous = prefs.getString('home.randomTag.v2.$providerId');
    Object? previousId = state.session?.selected['id'];
    if (previousId == null) {
      try {
        previousId = previous == null ? null : jsonDecode(previous);
      } on FormatException {
        previousId = null;
      }
    }
    final normalized = await bridge.callEntry('', '__discoveryTags', [
      {'tags': tags, 'previous': previousId},
    ]);
    final session = RecommendationSession.fromJson(
      Map<String, dynamic>.from(normalized as Map),
    );
    await _checkTagPermit(workspacePermit);
    checkCurrent();
    final selectedId = state.session?.selected['id'] ?? state.previousSelection;
    final selected = session.all
        .where((tag) => tag['id'] == selectedId)
        .firstOrNull;
    if (selected != null) session.selected = selected;
    if (generation == state.generation) {
      // An older normal read cannot replace a newer explicit refresh.
      if (state.content == content && state.session != null) {
        return state.session!;
      }
      state.content = content;
      state.session = session;
      await prefs.setString(
        'home.randomTag.v2.$providerId',
        jsonEncode(session.selected['id']),
      );
      await _checkTagPermit(workspacePermit);
      checkCurrent();
    }
    return session;
  }

  Future<DiscoveryResult> recommendationPage(
    String providerId,
    Map<String, dynamic> tag,
    String? cursor, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (!supports(providerId, 'discovery.playlists'))
      return const DiscoveryResult([], null);
    return DiscoveryResult.parse(
      await bridge.callProviderCapability(
        providerId,
        'discovery.playlists',
        {'tag': tag, 'cursor': cursor, 'limit': 30},
        workspacePermit: workspacePermit,
        cachePolicy: cachePolicy,
      ),
    );
  }

  Future<DiscoveryResult> chartPage(
    String providerId,
    String? cursor, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (!supports(providerId, 'discovery.charts'))
      return const DiscoveryResult([], null);
    return DiscoveryResult.parse(
      await bridge.callProviderCapability(
        providerId,
        'discovery.charts',
        {'cursor': cursor, 'limit': 30},
        workspacePermit: workspacePermit,
        cachePolicy: cachePolicy,
      ),
    );
  }

  Future<List<DiscoveryGroup>> chartGroups(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final result = await chartPage(
      providerId,
      null,
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    );
    return groupCharts(result.items);
  }

  List<DiscoveryGroup> groupCharts(List<Map<String, dynamic>> items) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final item in items) {
      final name = (item['group'] ?? item['category'] ?? '').toString();
      (groups[name] ??= []).add({...item, 'type': 'chart'});
    }
    return [
      for (final entry in groups.entries)
        DiscoveryGroup(entry.key, entry.value),
    ];
  }

  bool _declaresLyricSearch(String providerId) =>
      bridge.pluginFor(providerId)?.supportedSearchTypes.contains('lyric') ??
      false;
  List<String> searchablePlatforms(SearchKind kind, {bool forLyrics = false}) =>
      [
        for (final providerId in bridge.platforms)
          if (forLyrics
              ? supports(providerId, 'search') &&
                    supports(providerId, 'lyrics.get') &&
                    (_declaresLyricSearch(providerId) ||
                        supportedKinds(providerId).contains(SearchKind.music))
              : supportedKinds(providerId).contains(kind))
            providerId,
      ];
  List<SearchKind> supportedKinds(String providerId) {
    final plugin = bridge.pluginFor(providerId);
    final kinds = plugin?.supportedSearchTypes ?? const <String>[];
    return SearchKind.values.where((kind) => kinds.contains(kind.key)).toList();
  }

  Future<DiscoveryResult> search(
    String providerId,
    String query,
    SearchKind kind,
    String? cursor, {
    bool forLyrics = false,
    Track? lyricTarget,
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async => DiscoveryResult.parse(
    await bridge.callProviderCapability(
      providerId,
      'search',
      {
        'query': query,
        'kind': forLyrics && _declaresLyricSearch(providerId)
            ? 'lyric'
            : kind.key,
        'cursor': cursor,
        'limit': 30,
        if (forLyrics && lyricTarget != null)
          'context': {
            'title': lyricTarget.title,
            'artist': lyricTarget.lyricSearchArtist,
            if (lyricTarget.durationMs != null)
              'durationMs': lyricTarget.durationMs,
            if (lyricTarget.providerId == providerId)
              'musicItem': {
                'id': lyricTarget.id,
                for (final key in ['hash', 'kg_song_id', 'album_audio_id'])
                  if (lyricTarget.raw[key] != null) key: lyricTarget.raw[key],
              },
          },
      },
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    ),
  );
  String? hotMethod(String providerId) =>
      supports(providerId, 'discovery.hotSearch')
      ? 'discovery.hotSearch'
      : null;
  Future<List<String>> hotSearch(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (!supports(providerId, 'discovery.hotSearch')) return [];
    return parseHotSearchWords(
      await bridge.callProviderCapability(
        providerId,
        'discovery.hotSearch',
        {'cursor': null, 'limit': 30},
        workspacePermit: workspacePermit,
        cachePolicy: cachePolicy,
      ),
    );
  }

  bool supports(String providerId, String capability) =>
      bridge.pluginFor(providerId)?.capabilities.contains(capability) ?? false;
  Future<List<MusicEntity>> recommendations(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (!supports(providerId, 'discovery.playlists')) return [];
    final permit = workspacePermit ?? await bridge.capturePluginPermit();
    final session = await recommendationTags(
      providerId,
      workspacePermit: permit,
      cachePolicy: cachePolicy,
    );
    final result = await recommendationPage(
      providerId,
      session.selected,
      null,
      workspacePermit: permit,
      cachePolicy: cachePolicy,
    );
    return [
      for (final raw in result.items)
        MusicEntity(providerId: providerId, kind: SearchKind.sheet, raw: raw),
    ];
  }

  Future<List<MusicEntity>> charts(
    String providerId, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final page = await chartPage(
      providerId,
      null,
      workspacePermit: workspacePermit,
      cachePolicy: cachePolicy,
    );
    return [
      for (final raw in page.items)
        MusicEntity(
          providerId: providerId,
          kind: SearchKind.sheet,
          raw: {...raw, 'type': 'chart'},
        ),
    ];
  }

  Future<(List<MusicEntity>, bool, MusicEntity, String?)> artistAlbums(
    MusicEntity artist,
    String? cursor, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final result = Map<String, dynamic>.from(
      await bridge.callProviderCapability(
        artist.providerId,
        'collections.members',
        {
          'entity': {...artist.toPluginJson(), 'type': 'artist'},
          'kind': 'album',
          'cursor': cursor,
          'limit': 30,
        },
        workspacePermit: workspacePermit,
        cachePolicy: cachePolicy,
      ) as Map,
    );
    final parsed = DiscoveryResult.parse(result);
    return (
      [
        for (final raw in parsed.items)
          MusicEntity(
            providerId: artist.providerId,
            kind: SearchKind.album,
            raw: raw,
          ),
      ],
      parsed.isEnd,
      _artistPageEntity(artist, result, 'album'),
      parsed.nextCursor,
    );
  }

  Future<(MusicEntity, List<Track>, bool, String?)> collection(
    MusicEntity entity,
    String? cursor, {
    Map<String, dynamic>? workspacePermit,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    final result = Map<String, dynamic>.from(
      await bridge.callProviderCapability(
        entity.providerId,
        'collections.members',
        {
          'entity': {
            ...entity.toPluginJson(),
            'type': entity.raw['type'] ?? entity.kind.key,
          },
          'kind': 'music',
          'cursor': cursor,
          'limit': 100,
        },
        workspacePermit: workspacePermit,
        cachePolicy: cachePolicy,
      ) as Map,
    );
    final metadata = result['entity'];
    final updated = entity.kind == SearchKind.artist
        ? _artistPageEntity(entity, result, 'music')
        : metadata is Map
        ? entity.merged(Map<String, dynamic>.from(metadata))
        : entity;
    final parsed = DiscoveryResult.parse(result);
    final tracks = await _decodeCollectionTracks(result, entity.providerId);
    return (updated, tracks.$1, parsed.isEnd, parsed.nextCursor);
  }
}

// Static worker boundaries must not capture the page, bridge or its listeners.
Future<(List<Track>, bool)> _decodeCollectionTracks(
  Map result,
  String providerId,
) => Isolate.run(() {
  final parsed = DiscoveryResult.parse(result);
  return (
    parsed.items
        .map((item) => Track.fromJson(item, providerId: providerId))
        .toList(),
    parsed.isEnd,
  );
});

Future<List<Track>> decodeImportedPlaylistTracks(
  Map<String, dynamic> sheet,
) async {
  final items = sheet['musicList'] as List;
  final tracks = <Track>[];
  // Isolate.run copies its input graph on the caller. Bound that transfer too:
  // one large import can carry megabytes of provider-owned metadata.
  for (var start = 0; start < items.length; start += 256) {
    final end = start + 256;
    tracks.addAll(
      await _decodeImportedTrackBatch(
        items.sublist(start, end < items.length ? end : items.length),
      ),
    );
  }
  return tracks;
}

Future<List<Track>> _decodeImportedTrackBatch(List items) => Isolate.run(
  () => [
    for (final item in items)
      Track.fromJson(
        (item as Map).cast<String, dynamic>(),
        providerId: item['providerId'] as String,
      ),
  ],
);
