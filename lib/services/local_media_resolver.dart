import '../data/model/models.dart';
import '../data/lyric/lyric_line.dart';
import '../rust/bridge.dart';
import 'local_library_service.dart';

class LocalPlaybackMedia {
  const LocalPlaybackMedia({required this.track, required this.source});
  final Track track;
  final MediaSource source;
}

/// Thin playback adapter. Native storage and root bindings own file resolution.
class LocalMediaResolver {
  LocalMediaResolver(this.library);
  final LocalLibraryService library;

  /// Queue identity is trackId; assetId remains a reference, never a saved URI.
  static Track track(LocalAsset asset, {required String title}) => Track(
    providerId: Track.localProviderId,
    id: asset.trackId,
    title: title,
    raw: {'assetId': asset.id},
  );

  Future<MediaSource> resolve(Track track) async =>
      (await resolveDetailed(track)).source;

  Future<LyricText> resolveLyrics(Track track) async {
    final assetId = track.raw['assetId'];
    if (!track.isLocal || assetId is! String || assetId.isEmpty) {
      throw StateError('local_playback_invalid_identity');
    }
    final result = await library.resolveLyrics(assetId);
    if (result['trackId'] != track.id || result['assetId'] != assetId) {
      throw StateError('local_playback_identity_mismatch');
    }
    final lyrics = result['lyrics'] as Map<String, dynamic>;
    return LyricText(
      rawLrc: lyrics['rawLrc'] as String,
      translation: lyrics['translation'] as String?,
      romanization: lyrics['romanization'] as String?,
      downloadLrc: lyrics['downloadLrc'] as String?,
      systemLrc: lyrics['systemLrc'] as String?,
      lyriconLines: (lyrics['lyriconLines'] as List?)
          ?.map((line) => Map<String, dynamic>.from(line as Map))
          .toList(growable: false),
      parsedLines: (lyrics['parsedLines'] as List)
          .map(
            (line) =>
                LyricLine.fromAmll(Map<String, dynamic>.from(line as Map)),
          )
          .toList(growable: false),
    );
  }

  Future<LocalPlaybackMedia> resolveDetailed(
    Track track, {
    bool softwareFlac = false,
  }) => _resolveDetailed(track, softwareFlac: softwareFlac);

  /// Original bytes for non-playback consumers; never acquires a player lease.
  Future<LocalPlaybackMedia> resolveOriginalDetailed(Track track) =>
      _resolveDetailed(track, preparePlayback: false);

  Future<LocalPlaybackMedia> _resolveDetailed(
    Track track, {
    bool softwareFlac = false,
    bool preparePlayback = true,
  }) async {
    final assetId = track.raw['assetId'];
    if (!track.isLocal || assetId is! String || assetId.isEmpty) {
      throw StateError('local_playback_invalid_identity');
    }
    final resolved = preparePlayback
        ? await library.resolvePlayback(assetId, softwareFlac: softwareFlac)
        : await library.resolveAsset(assetId);
    if (resolved.trackId != track.id) {
      final lease = resolved.playbackSource?['_playbackLease'];
      if (lease is String) {
        await releasePlaybackLease(lease);
      }
      throw StateError('local_playback_identity_mismatch');
    }
    final metadata = resolved.metadata;
    return LocalPlaybackMedia(
      track: Track(
        providerId: Track.localProviderId,
        id: resolved.trackId,
        title: metadata.title ?? track.title,
        artists: metadata.artists,
        album: metadata.album,
        artwork: resolved.artwork,
        durationMs: metadata.durationMs,
        raw: {'assetId': resolved.assetId, 'localQuality': metadata.quality},
      ),
      source: MediaSource.fromJson({
        'url': resolved.originalUri,
        ...?resolved.playbackSource,
        'audioInfo': {
          'metadataStatus': metadata.status,
          'metadataPersistence': resolved.metadataPersistence,
          'sampleRate': metadata.sampleRate,
          'channels': metadata.channels,
          'bitDepth': metadata.bitDepth,
          'sourceBits': metadata.bitDepth,
          'sourceChannels': metadata.channels,
          'format': metadata.format,
          'codec': metadata.codec,
          'bitrateKbps': metadata.bitrateKbps,
          'fileQuality': metadata.quality,
          ...?(resolved.playbackSource?['audioInfo'] as Map?)
              ?.cast<String, dynamic>(),
        },
      }),
    );
  }

  /// Retires prepared native resources before ownership reaches the player.
  static Future<void> releasePlaybackLease(String? lease) async {
    if (lease == null) return;
    try {
      await RustBridge.instance.callEntry('', '__releasePlaybackSource', [
        lease,
      ]);
    } catch (_) {
      // Engine shutdown owns remaining resources.
    }
  }
}
