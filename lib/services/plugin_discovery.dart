import 'package:baka_music/l10n/strings.dart';

import 'dart:isolate';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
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
    required this.platform,
    required this.kind,
    required this.raw,
  });
  final String platform;
  final SearchKind kind;
  final Map<String, dynamic> raw;
  Object? get id => raw['id'];
  String get title =>
      (raw['title'] ?? raw['name'] ?? raw['albumName'] ?? tr("未命名")).toString();
  String? get artwork =>
      (raw['artwork'] ??
              raw['coverImgUrl'] ??
              raw['coverImg'] ??
              raw['picUrl'] ??
              raw['avatar'] ??
              raw['cover'])
          ?.toString();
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
    return _displayCreator(
      creator ?? (platform == Track.localPlatform ? tr("本地音乐") : platform),
    );
  }

  /// Search-only presentation, matching MusicFree's album `date` contract.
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
  MusicEntity merged(Map<String, dynamic> info) => MusicEntity(
    platform: platform,
    kind: kind,
    raw: {...raw, ...info, 'id': id},
  );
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
  final metadata = result['artistItem'];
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
  const DiscoveryResult(this.items, this.isEnd);
  final List<Map<String, dynamic>> items;
  final bool isEnd;
  factory DiscoveryResult.parse(Object? value) {
    final list = value is Map ? value['data'] ?? value['musicList'] : value;
    final items = list is List
        ? list.whereType<Map>().map((v) => v.cast<String, dynamic>()).toList()
        : <Map<String, dynamic>>[];
    return DiscoveryResult(
      items,
      value is Map && value['isEnd'] is bool
          ? value['isEnd'] == true
          : items.isEmpty,
    );
  }
}

List<String> parseHotSearchWords(Object? value) {
  if (value is Map) {
    value =
        value['data'] ?? value['list'] ?? value['hotSearches'] ?? value['hots'];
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
  if (value is Map) value = value['data'] ?? value['list'] ?? value['sheets'];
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

class PluginDiscovery {
  PluginDiscovery(this.bridge);
  final RustBridge bridge;
  Future<DailyRecommendations> dailyRecommendations(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    if (!supports(platform, 'getDailyRecommendations')) {
      return const DailyRecommendations(state: 'unsupported');
    }
    final raw = await bridge.callEntry(
      platform,
      'getDailyRecommendations',
      [],
      workspacePermit: workspacePermit,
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
        platform: platform,
        kind: SearchKind.sheet,
        raw: sheet.cast<String, dynamic>(),
      ),
    );
  }

  static final _sessions = Expando<Map<String, RecommendationSession>>();
  Map<String, RecommendationSession> get _tagSessions =>
      _sessions[bridge] ??= {};

  Future<RecommendationSession> recommendationTags(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final id = bridge.pluginFor(platform)?.id ?? platform;
    final cached = _tagSessions[id];
    if (cached != null) return cached;
    if (!supports(platform, 'getRecommendSheetTags')) {
      return _tagSessions[id] = RecommendationSession(
        pinned: const [],
        groups: const [],
        all: const [],
        selected: {'id': '', 'title': ''},
      );
    }
    final raw = await bridge
        .callEntry(
          platform,
          'getRecommendSheetTags',
          [],
          workspacePermit: workspacePermit,
        )
        .timeout(const Duration(seconds: 25));
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString('home.randomTag.v1.$id');
    Object? previousId;
    try {
      previousId = previous == null ? null : jsonDecode(previous);
    } on FormatException {
      previousId = null;
    }
    final normalized = await bridge.callEntry('', '__discoveryTags', [
      {'tags': raw, 'previous': previousId},
    ]);
    final session = RecommendationSession.fromJson(
      Map<String, dynamic>.from(normalized as Map),
    );
    final winner = _tagSessions[id] ??= session;
    if (identical(winner, session)) {
      await prefs.setString(
        'home.randomTag.v1.$id',
        jsonEncode(session.selected['id']),
      );
    }
    return winner;
  }

  Future<DiscoveryResult> recommendationPage(
    String platform,
    Map<String, dynamic> tag,
    int page, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    if (!supports(platform, 'getRecommendSheetsByTag')) {
      return const DiscoveryResult([], true);
    }
    final raw = await bridge.callEntry(platform, 'getRecommendSheetsByTag', [
      tag,
      page,
    ], workspacePermit: workspacePermit);
    final parsed = DiscoveryResult.parse(raw);
    return DiscoveryResult(parseDiscoveryCards(raw), parsed.isEnd);
  }

  Future<List<DiscoveryGroup>> chartGroups(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    if (!supports(platform, 'getTopLists')) return [];
    final raw = await bridge.callEntry(
      platform,
      'getTopLists',
      [],
      workspacePermit: workspacePermit,
    );
    final list = raw is Map ? raw['data'] ?? raw['list'] ?? raw['sheets'] : raw;
    if (list is! List) return [];
    final groups = <DiscoveryGroup>[];
    final ungrouped = <Map<String, dynamic>>[];
    for (final item in list.whereType<Map>()) {
      if (item['id'] != null) {
        ungrouped.add(item.cast<String, dynamic>());
      } else {
        final cards = parseDiscoveryCards(item);
        if (cards.isNotEmpty) {
          groups.add(
            DiscoveryGroup(
              (item['title'] ?? item['name'] ?? '').toString(),
              cards,
            ),
          );
        }
      }
    }
    if (ungrouped.isNotEmpty) groups.insert(0, DiscoveryGroup('', ungrouped));
    return groups;
  }

  bool _declaresLyricSearch(String platform) =>
      bridge.pluginFor(platform)?.supportedSearchTypes.contains('lyric') ??
      false;

  // Lyric selection also accepts legacy music search + getLyric providers,
  // while an explicit lyric-only provider stays out of ordinary song search.
  List<String> searchablePlatforms(SearchKind kind, {bool forLyrics = false}) =>
      [
        for (final platform in bridge.platforms)
          if (forLyrics
              ? supports(platform, 'search') &&
                    supports(platform, 'getLyric') &&
                    (_declaresLyricSearch(platform) ||
                        supportedKinds(platform).contains(SearchKind.music))
              : supportedKinds(platform).contains(kind))
            platform,
      ];
  List<SearchKind> supportedKinds(String platform) {
    final plugin = bridge.pluginFor(platform);
    final kinds = plugin?.supportedSearchTypes ?? const <String>[];
    return kinds.isEmpty && !(plugin?.searchTypesDeclared ?? false)
        ? SearchKind.values
        : SearchKind.values
              .where(
                (v) =>
                    (kinds.contains(v.key) ||
                    (v == SearchKind.sheet && kinds.contains('musicSheet'))),
              )
              .toList();
  }

  Future<DiscoveryResult> search(
    String platform,
    String query,
    SearchKind kind,
    int page, {
    bool forLyrics = false,
    Track? lyricTarget,
    Map<String, dynamic>? workspacePermit,
  }) async => DiscoveryResult.parse(
    await bridge.callEntry(platform, 'search', [
      query,
      page,
      forLyrics
          ? (_declaresLyricSearch(platform) ? 'lyric' : 'music')
          : kind == SearchKind.sheet &&
                (bridge
                        .pluginFor(platform)
                        ?.supportedSearchTypes
                        .contains('musicSheet') ??
                    false) &&
                !(bridge
                        .pluginFor(platform)
                        ?.supportedSearchTypes
                        .contains('sheet') ??
                    false)
          ? 'musicSheet'
          : kind.key,
      if (forLyrics && _declaresLyricSearch(platform) && lyricTarget != null)
        {
          'title': lyricTarget.title,
          'artist': lyricTarget.lyricSearchArtist,
          if (lyricTarget.durationMs != null && lyricTarget.durationMs! > 0)
            'durationMs': lyricTarget.durationMs,
          if (lyricTarget.platform == platform)
            'musicItem': {
              'id': lyricTarget.id,
              for (final key in ['hash', 'kg_song_id', 'album_audio_id'])
                if (lyricTarget.raw[key] != null) key: lyricTarget.raw[key],
            },
        },
    ], workspacePermit: workspacePermit),
  );
  String? hotMethod(String platform) {
    final methods = bridge.pluginFor(platform)?.methods ?? [];
    for (final name in [
      'getHotSearch',
      'getHotSearches',
      'getHotSearchList',
      'getHotSearchWords',
      'hotSearch',
    ]) {
      if (methods.contains(name)) return name;
    }
    return null;
  }

  Future<List<String>> hotSearch(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final method = hotMethod(platform);
    if (method == null) return [];
    return parseHotSearchWords(
      await bridge.callEntry(
        platform,
        method,
        [],
        workspacePermit: workspacePermit,
      ),
    );
  }

  bool supports(String platform, String method) =>
      bridge.pluginFor(platform)?.methods.contains(method) ?? false;

  Future<List<MusicEntity>> recommendations(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final permit = workspacePermit ?? await bridge.capturePluginPermit();
    if (!supports(platform, 'getRecommendSheetsByTag')) return [];
    final session = await recommendationTags(platform, workspacePermit: permit);
    final result = await recommendationPage(
      platform,
      session.selected,
      1,
      workspacePermit: permit,
    );
    return [
      for (final raw in result.items)
        MusicEntity(platform: platform, kind: SearchKind.sheet, raw: raw),
    ];
  }

  Future<List<MusicEntity>> charts(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    if (!supports(platform, 'getTopLists')) return [];
    final groups = await chartGroups(
      platform,
      workspacePermit: workspacePermit,
    );
    return [
      for (final raw in groups.expand((group) => group.items))
        MusicEntity(
          platform: platform,
          kind: SearchKind.sheet,
          raw: {...raw, '_discoveryTopList': true},
        ),
    ];
  }

  /// Existing third-party contract, executed by the native Rust plugin host.
  Future<(List<MusicEntity>, bool, MusicEntity)> artistAlbums(
    MusicEntity artist,
    int page, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final result = await bridge.callEntry(artist.platform, 'getArtistWorks', [
      artist.raw,
      page,
      'album',
    ], workspacePermit: workspacePermit);
    if (result is! Map) throw FormatException(tr("插件未返回专辑数据"));
    final parsed = DiscoveryResult.parse(result);
    return (
      [
        for (final raw in parsed.items)
          MusicEntity(
            platform: artist.platform,
            kind: SearchKind.album,
            raw: raw,
          ),
      ],
      parsed.isEnd,
      _artistPageEntity(artist, result, 'album'),
    );
  }

  Future<(MusicEntity, List<Track>, bool)> collection(
    MusicEntity entity,
    int page, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    final method = entity.raw['_discoveryTopList'] == true
        ? 'getTopListDetail'
        : switch (entity.kind) {
            SearchKind.album => 'getAlbumInfo',
            SearchKind.artist => 'getArtistWorks',
            _ => 'getMusicSheetInfo',
          };
    final result = await bridge.callEntry(entity.platform, method, [
      entity.raw,
      page,
      if (entity.kind == SearchKind.artist) 'music',
    ], workspacePermit: workspacePermit);
    if (result is! Map) throw FormatException(tr("插件未返回详情数据"));
    final metadata = result['albumItem'] ?? result['sheetItem'];
    final updated = entity.kind == SearchKind.artist
        ? _artistPageEntity(entity, result, 'music')
        : metadata is Map
        ? entity.merged(metadata.cast<String, dynamic>())
        : entity;
    final decoded = await _decodeCollectionTracks(result, entity.platform);
    // Legacy chart providers return their entire list without pagination.
    // Only an explicit isEnd:false opts a chart into subsequent pages.
    final end = method == 'getTopListDetail' && result['isEnd'] is! bool
        ? true
        : decoded.$2;
    return (updated, decoded.$1, end);
  }
}

// Static worker boundaries must not capture the page, bridge or its listeners.
Future<(List<Track>, bool)> _decodeCollectionTracks(
  Map result,
  String platform,
) => Isolate.run(() {
  final parsed = DiscoveryResult.parse(result);
  return (
    parsed.items
        .map((item) => Track.fromJson(item, platform: platform))
        .toList(),
    parsed.isEnd,
  );
});

Future<List<Track>> decodeImportedPlaylistTracks(
  Map<String, dynamic> sheet,
) async {
  final platform = sheet['platform'] as String;
  final items = sheet['musicList'] as List;
  final tracks = <Track>[];
  // Isolate.run copies its input graph on the caller. Bound that transfer too:
  // one large import can carry megabytes of provider-owned metadata.
  for (var start = 0; start < items.length; start += 256) {
    final end = start + 256;
    tracks.addAll(
      await _decodeImportedTrackBatch(
        items.sublist(start, end < items.length ? end : items.length),
        platform,
      ),
    );
  }
  return tracks;
}

Future<List<Track>> _decodeImportedTrackBatch(List items, String platform) =>
    Isolate.run(
      () => [
        for (final item in items)
          Track.fromJson(
            (item as Map).cast<String, dynamic>(),
            platform: platform,
          ),
      ],
    );
