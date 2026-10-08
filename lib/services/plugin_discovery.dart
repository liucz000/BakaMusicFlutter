import 'package:baka_music/l10n/strings.dart';

import 'dart:isolate';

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
  int? get trackCount => int.tryParse(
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

class PluginDiscovery {
  PluginDiscovery(this.bridge);
  final RustBridge bridge;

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
    Map<String, dynamic> tag = {};
    if (supports(platform, 'getRecommendSheetTags')) {
      final tags = await bridge.callEntry(
        platform,
        'getRecommendSheetTags',
        [],
        workspacePermit: permit,
      );
      final pinned = tags is Map
          ? parseDiscoveryCards(tags['pinned'])
          : <Map<String, dynamic>>[];
      tag = pinned.firstOrNull ?? parseDiscoveryCards(tags).firstOrNull ?? {};
    }
    final result = await bridge.callEntry(platform, 'getRecommendSheetsByTag', [
      tag,
      1,
    ], workspacePermit: permit);
    return [
      for (final raw in parseDiscoveryCards(result))
        MusicEntity(platform: platform, kind: SearchKind.sheet, raw: raw),
    ];
  }

  Future<List<MusicEntity>> charts(
    String platform, {
    Map<String, dynamic>? workspacePermit,
  }) async {
    if (!supports(platform, 'getTopLists')) return [];
    final result = await bridge.callEntry(
      platform,
      'getTopLists',
      [],
      workspacePermit: workspacePermit,
    );
    return [
      for (final raw in parseDiscoveryCards(result))
        MusicEntity(
          platform: platform,
          kind: SearchKind.sheet,
          raw: {...raw, '_discoveryTopList': true},
        ),
    ];
  }

  /// Existing third-party contract, executed by the native Rust plugin host.
  Future<(List<MusicEntity>, bool)> artistAlbums(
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
    if (method == 'getTopListDetail' && page > 1) {
      return (entity, <Track>[], true);
    }
    final result = await bridge.callEntry(entity.platform, method, [
      entity.raw,
      if (method != 'getTopListDetail') page,
      if (entity.kind == SearchKind.artist) 'music',
    ], workspacePermit: workspacePermit);
    if (result is! Map) throw FormatException(tr("插件未返回详情数据"));
    final metadata = result['albumItem'] ?? result['sheetItem'];
    final updated = metadata is Map
        ? entity.merged(metadata.cast<String, dynamic>())
        : entity;
    final parsed = DiscoveryResult.parse(result);
    final items = parsed.items;
    final platform = entity.platform;
    final tracks = await Isolate.run(
      () => items
          .map((item) => Track.fromJson(item, platform: platform))
          .toList(),
    );
    return (updated, tracks, method == 'getTopListDetail' || parsed.isEnd);
  }
}
