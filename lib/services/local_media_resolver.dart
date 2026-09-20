import '../data/model/models.dart';
import 'local_library_service.dart';

/// Thin playback adapter. Native storage and root bindings own file resolution.
class LocalMediaResolver {
  LocalMediaResolver(this.library);
  final LocalLibraryService library;

  /// Queue identity is trackId; assetId remains a reference, never a saved URI.
  static Track track(LocalAsset asset, {required String title}) => Track(
    platform: Track.localPlatform,
    id: asset.trackId,
    title: title,
    raw: {'assetId': asset.id},
  );

  Future<MediaSource> resolve(Track track) async {
    final assetId = track.raw['assetId'];
    if (!track.isLocal || assetId is! String || assetId.isEmpty) {
      throw StateError('local_playback_invalid_identity');
    }
    final resolved = await library.resolveAsset(assetId);
    if (resolved.trackId != track.id) {
      throw StateError('local_playback_identity_mismatch');
    }
    return MediaSource(url: resolved.uri.toString());
  }
}
