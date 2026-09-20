// 与 Rust baka-core 对齐的领域模型。
//
// 关键约定（见 baka-core/src/track.rs）：插件返回的 id 保留 JSON 原始标量类型
// —— 网易是 number，QQ 是 string。Dart 侧用 Object? 原样承载，永远不要把它
// 统一成 String；备份 v3 与逐字歌词都依赖这一点。

/// 插件返回的一条搜索结果 / 一首歌。
class Track {
  static const localPlatform = '__local_library__';
  bool get isLocal => platform == localPlatform;

  Track({
    required this.platform,
    required this.id,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationMs,
    this.artwork,
    this.raw = const {},
  });

  /// 来源插件的 id（wy/qq/kg/kw/mg/bilibili/joox），用于二次请求路由。
  final String platform;

  /// 插件原样的 id（number 或 string），二次请求时原样传回。
  final Object? id;

  final String title;
  final List<String> artists;
  final String? album;
  final int? durationMs;
  final String? artwork;

  /// 插件返回的其余字段，原样保留（部分脚本把私有 token 藏在这里）。
  final Map<String, dynamic> raw;

  factory Track.fromJson(
    Map<String, dynamic> json, {
    required String platform,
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

    int? durationMs;
    final rawDurationMs = json['durationMs'] ?? json['duration_ms'];
    if (rawDurationMs is num) {
      durationMs = rawDurationMs.toInt();
    } else if (json['duration'] is num) {
      final duration = (json['duration'] as num).toInt();
      // LX/MusicFree plugins generally return seconds, while a few sources
      // already return milliseconds. The magnitude disambiguates real tracks.
      durationMs = duration > 0 && duration < 10000
          ? duration * 1000
          : duration;
    }

    return Track(
      platform: platform,
      id: json['id'],
      title: (json['title'] ?? json['name'] ?? '').toString(),
      artists: List.unmodifiable(artists),
      album: album,
      durationMs: durationMs,
      artwork: json['artwork']?.toString(),
      raw: json,
    );
  }

  /// 二次请求（getMediaSource / getLyric）时的参数形状。
  Map<String, dynamic> toPluginJson() => {
    'id': id,
    'title': title,
    'artist': artists.join(' / '),
    if (album != null) 'album': album,
    if (durationMs != null) 'duration': durationMs! / 1000,
    if (artwork != null) 'artwork': artwork,
    ...raw,
  };
}

/// 可播放地址。Rust 侧 MediaSource 的镜像。
class MediaSource {
  MediaSource({
    required this.url,
    this.headers = const {},
    this.audioInfo = const {},
    this.compatibilitySource,
  });

  final String url;
  final Map<String, dynamic> audioInfo;
  final MediaSource? compatibilitySource;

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
      headers: headers,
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
