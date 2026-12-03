// 与 Rust baka-core 对齐的领域模型。
//
// 关键约定（见 baka-core/src/track.rs）：插件返回的 id 保留 JSON 原始标量类型
// —— 网易是 number，QQ 是 string。Dart 侧用 Object? 原样承载，永远不要把它
// 统一成 String；备份 v3 与逐字歌词都依赖这一点。

import '../../plugins/plugin_contract.dart' show normalizeEntityId;

/// 插件返回的一条搜索结果 / 一首歌。
class Track {
  static const localProviderId = '__local_library__';
  bool get isLocal => providerId == localProviderId;

  Track({
    required this.providerId,
    required Object? id,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationMs,
    this.artwork,
    Map<String, dynamic> raw = const {},
  }) : id = normalizeEntityId(id),
       raw = _trackMetadata(raw, providerId, id);

  /// Exact provider package ID, or the reserved internal local-library owner.
  final String providerId;

  /// 插件原样的 id（number 或 string），二次请求时原样传回。
  final Object? id;

  final String title;
  String get lyricSearchArtist => artists.join('、');
  String get lyricSearchKeyword => [
    lyricSearchArtist,
    title,
  ].map((part) => part.trim()).where((part) => part.isNotEmpty).join(' - ');
  final List<String> artists;
  final String? album;
  final int? durationMs;
  final String? artwork;

  /// 插件返回的其余字段，原样保留（部分脚本把私有 token 藏在这里）。
  final Map<String, dynamic> raw;

  factory Track.fromJson(
    Map<String, dynamic> json, {
    required String providerId,
  }) {
    final artists = <String>[];
    void addArtists(Object? value) {
      if (value is List) {
        for (final artist in value) {
          if (artist is Map) {
            final name =
                artist['name'] ?? artist['artistName'] ?? artist['singerName'];
            if (name != null && name.toString().trim().isNotEmpty) {
              artists.add(name.toString().trim());
            }
          } else if (artist != null && artist.toString().trim().isNotEmpty) {
            artists.add(artist.toString().trim());
          }
        }
      } else if (value is Map) {
        final name =
            value['name'] ?? value['artistName'] ?? value['singerName'];
        if (name != null && name.toString().trim().isNotEmpty) {
          artists.add(name.toString().trim());
        }
      } else if (value != null && value.toString().trim().isNotEmpty) {
        artists.add(value.toString().trim());
      }
    }

    addArtists(json['artists']);
    if (artists.isEmpty) addArtists(json['singerList']);
    if (artists.isEmpty) addArtists(json['artist']);

    String? album;
    final rawAlbum = json['album'];
    if (rawAlbum is Map) {
      album = (rawAlbum['name'] ?? rawAlbum['title'] ?? rawAlbum['albumName'])
          ?.toString();
    } else if (rawAlbum != null) {
      album = rawAlbum.toString();
    }
    album ??= (json['albumName'] ?? json['album_name'])?.toString();

    final durationMs = _trackDurationMs(json);

    return Track(
      providerId: providerId,
      id: json['id'],
      title: (json['title'] ?? json['name'] ?? '').toString(),
      artists: List.unmodifiable(artists),
      album: album,
      durationMs: durationMs,
      artwork: json['artwork']?.toString(),
      raw: json,
    );
  }

  /// Decode a current native or durable snapshot without legacy aliases.
  factory Track.fromSnapshot(Map<String, dynamic> json) {
    if (json.containsKey('platform') ||
        json['kind'] != 'music' ||
        json['providerId'] is! String) {
      throw const FormatException('Invalid canonical music snapshot');
    }
    return Track.fromJson(json, providerId: json['providerId'] as String);
  }

  /// Flat provider request and persistence snapshot; identity is authoritative.
  Map<String, dynamic> toPluginJson() => {
    'title': title,
    'artist': artists.join(' / '),
    if (album != null) 'album': album,
    if (durationMs != null) 'duration': durationMs! / 1000,
    if (artwork != null) 'artwork': artwork,
    ...raw,
    'providerId': providerId,
    'kind': 'music',
    'id': id,
  };
}

Map<String, dynamic> _trackMetadata(
  Map<String, dynamic> raw,
  String providerId,
  Object? id,
) {
  if (providerId.isEmpty ||
      (raw.containsKey('providerId') && raw['providerId'] != providerId) ||
      (raw.containsKey('platform') && raw['platform'] != providerId) ||
      (raw.containsKey('kind') && raw['kind'] != 'music') ||
      (raw.containsKey('id') &&
          normalizeEntityId(raw['id']) != normalizeEntityId(id))) {
    throw const FormatException('Conflicting music identity');
  }
  return Map.unmodifiable(
    Map<String, dynamic>.from(raw)
      ..remove('platform')
      ..remove('providerId')
      ..remove('kind')
      ..remove('id'),
  );
}

int? _trackDurationMs(Map<String, dynamic> json) {
  final gitcode = json['_gitcodeData'];
  for (final candidate in [
    json['duration'],
    json['interval'],
    json['DURATION'],
    if (gitcode is Map) gitcode['duration'],
  ]) {
    final seconds = _parseDuration(candidate);
    final milliseconds = seconds == null
        ? null
        : _validMilliseconds(seconds * 1000);
    if (milliseconds != null) return milliseconds;
  }
  for (final candidate in [
    json['dt'],
    json['durationMs'],
    json['duration_ms'],
  ]) {
    final value = _parseDuration(candidate);
    final milliseconds = value == null ? null : _validMilliseconds(value);
    if (milliseconds != null) return milliseconds;
  }
  return null;
}

int? _validMilliseconds(num value) =>
    value.isFinite && value >= 0 && value <= 9007199254740991
    ? value.toInt()
    : null;

final _decimalDurationPattern = RegExp(r'^\d+(?:\.\d+)?$');
final _durationPartPattern = RegExp(r'^\d+$');

num? _parseDuration(Object? value) {
  if (value is num) return value.isFinite && value >= 0 ? value : null;
  if (value is! String) return null;
  final text = value.trim();
  if (_decimalDurationPattern.hasMatch(text)) {
    final number = num.tryParse(text);
    return number != null && number.isFinite ? number : null;
  }
  final parts = text.split(':');
  if (parts.length < 2 ||
      parts.length > 3 ||
      !parts.every(_durationPartPattern.hasMatch)) {
    return null;
  }
  var seconds = 0.0;
  for (final part in parts) {
    seconds = seconds * 60 + double.parse(part);
  }
  return seconds.isFinite ? seconds : null;
}

/// 可播放地址。Rust 侧 MediaSource 的镜像。
class MediaSource {
  MediaSource({
    required this.url,
    this.headers = const {},
    this.audioInfo = const {},
    this.compatibilitySource,
    this.playbackLease,
    this.isLive = false,
    this.reconnect = true,
  });

  final String url;
  final Map<String, dynamic> audioInfo;
  final MediaSource? compatibilitySource;

  /// Native ownership retained by the installed source, independent of codec.
  final String? playbackLease;
  final bool isLive;
  final bool reconnect;

  /// 播放该地址所需的请求头（bilibili 缺 Referer 直接 403）。
  final Map<String, String> headers;

  factory MediaSource.fromJson(Map<String, dynamic> json) =>
      MediaSource._parse(json, true);

  static MediaSource _parse(Map<String, dynamic> json, bool allowFallback) {
    final headers = <String, String>{};
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((k, v) => headers[k.toString()] = v.toString());
    }
    final info = json['audioInfo'];
    final fallback = json['compatibilitySource'];
    return MediaSource(
      url: json['url'].toString(),
      isLive: json['isLive'] == true || json['is_live'] == true,
      reconnect: json['reconnect'] != false,
      headers: headers,
      playbackLease: allowFallback ? json['_playbackLease'] as String? : null,
      audioInfo: info is Map
          ? Map<String, dynamic>.unmodifiable(info.cast<String, dynamic>())
          : const {},
      compatibilitySource:
          allowFallback && fallback is Map && fallback['url'] is String
          ? MediaSource._parse(fallback.cast<String, dynamic>(), false)
          : null,
    );
  }
}
