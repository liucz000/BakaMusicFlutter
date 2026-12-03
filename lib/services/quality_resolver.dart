import '../l10n/strings.dart';
// BakaMusic - 音质三级兜底：
//
//   1. 智能选优：从用户偏好音质起播
//   2. 有序降级：按音质阶梯向下逐档重试（全部失败才进第三级）
//   3. 跨插件换源：拿「标题 + 第一位歌手」去其他平台搜同名曲，
//      时长 ±10s 内视为同一首，逐平台重走 1-2 级
//
// Rust owns fallback policy, deadlines, caching and provider routing.
// This facade maps native results to the existing UI/download models.

import '../data/model/models.dart';
import '../rust/bridge.dart';
import 'local_media_resolver.dart';

class QualityResolver {
  QualityResolver(
    this._bridge, {
    this.preferredQuality = defaultPreferredQuality,
    this.localResolver,
  });

  final RustBridge _bridge;

  /// Owner supplied by local-library lifecycle; null fails local playback closed.
  LocalMediaResolver? localResolver;

  Future<LocalPlaybackMedia> _resolveLocal(
    Track track, {
    bool softwareFlac = false,
    bool original = false,
  }) async {
    final resolver = localResolver;
    if (resolver == null) {
      throw StateError('local_playback_library_not_open');
    }
    final source = original
        ? await resolver.resolveOriginalDetailed(track)
        : await resolver.resolveDetailed(track, softwareFlac: softwareFlac);
    if (!identical(resolver, localResolver)) {
      await LocalMediaResolver.releasePlaybackLease(
        source.source.playbackLease,
      );
      throw StateError('local_playback_library_changed');
    }
    return source;
  }

  /// 偏好音质。默认 master；设置页经 [PlayerService.setPreferredQuality] 改，
  /// 持久化在 SharedPreferences（settings页 恢复也走那边）。
  String preferredQuality;

  static const defaultPreferredQuality = 'master';

  static Map<String, String> get qualityChoices =>
      _qualityChoices.map((key, value) => MapEntry(key, tr(value)));

  static const _qualityChoices = <String, String>{
    'master': '无损音质 Master',
    'atmos_pro': '空间音频 Pro',
    'atmos_plus': '空间音频 Plus',
    'atmos': '空间音频 Atmos',
    'dolby': '空间音频 Dolby',
    'dts': '空间音频 DTS:X',
    'vinyl': '无损音质 Vinyl',
    'hires': '无损音质 Hires',
    'flac24bit': '无损音质 FLAC 24bit',
    'flac': '高清音质 FLAC',
    '320k': '高清音质 320K',
    '192k': '中等音质 192K',
    '128k': '普通音质 128K',
    '96k': '流畅音质 96K',
  };

  /// 单平台、单音质的一次解析。
  Future<MediaSource> resolveOnce(Track track, String quality) => track.isLocal
      ? _resolveLocal(track, original: true).then((media) => media.source)
      : _bridge.getMediaSource(track, quality: quality);

  Future<MediaSource> resolveDownloadOnce(
    Track track,
    String quality, {
    required String taskLease,
  }) => _bridge.getDownloadMediaSource(
    track,
    quality: quality,
    taskLease: taskLease,
  );

  /// Resolves a source while retaining the actual quality and fallback track.
  /// Downloads need both values for filename templates and embedded metadata.
  Future<ResolvedMedia> resolveDetailed(
    Track track, {
    String? preferred,
    int? token,
    bool fresh = false,
    bool fallback = true,
    bool softwareFlac = false,
  }) async {
    if (track.isLocal) {
      final media = await _resolveLocal(track, softwareFlac: softwareFlac);
      return ResolvedMedia(
        requestedTrack: track,
        resolvedTrack: media.track,
        source: media.source,
        quality: 'local',
        diagnostics: const {'cacheHit': false, 'local': true},
      );
    }
    final result = await _bridge.resolvePlayback(
      track,
      preferred: preferred ?? preferredQuality,
      token: token,
      fresh: fresh,
      fallback: fallback,
      softwareFlac: softwareFlac,
    );
    return ResolvedMedia(
      requestedTrack: track,
      resolvedTrack: Track.fromJson(
        (result['track'] as Map).cast<String, dynamic>(),
        providerId: result['providerId'] as String,
      ),
      source: MediaSource.fromJson(
        (result['source'] as Map).cast<String, dynamic>(),
      ),
      quality: result['quality'] as String,
      diagnostics: result,
    );
  }

  /// 三级兜底入口。
  Future<MediaSource> resolve(Track track, {String? preferred}) async {
    return (await resolveDetailed(track, preferred: preferred)).source;
  }
}

class ResolvedMedia {
  const ResolvedMedia({
    required this.requestedTrack,
    required this.resolvedTrack,
    required this.source,
    required this.quality,
    this.diagnostics = const {},
  });

  final Track requestedTrack;
  final Track resolvedTrack;
  final MediaSource source;
  final String quality;
  final Map<String, dynamic> diagnostics;
}
