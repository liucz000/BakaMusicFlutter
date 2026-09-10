import '../models/media_source_result.dart';
import '../models/track.dart';
import 'audio_source_service.dart';
import 'download_service.dart';
import 'player_service.dart';

/// Coordinates the full play flow:
/// 1. Add track to queue / set context
/// 2. Prefer locally cached file (offline) if present
/// 3. Otherwise call AudioSourceService to get URL
/// 4. Hand MediaSourceResult to PlayerService
class PlaybackCoordinator {
  PlaybackCoordinator._();
  static final instance = PlaybackCoordinator._();

  String _preferredQuality = '320k';
  String get preferredQuality => _preferredQuality;
  void setQuality(String q) => _preferredQuality = q;

  /// Play a single track, optionally with a queue context.
  Future<void> play(Track track, {List<Track>? queue, int? index}) async {
    // 1. Set track in PlayerService (shows loading state immediately)
    await PlayerService.instance.playTrack(track, queue: queue, index: index);

    // 2. Check local cache first — offline playback fast-path
    final localPath = DownloadService.instance.localPathFor(track);
    if (localPath != null) {
      await PlayerService.instance.setMediaSource(
        MediaSourceResult(url: Uri.file(localPath).toString()),
      );
      return;
    }

    // 3. Fetch URL from audio source
    final result = await AudioSourceService.instance.getMediaSource(
      track,
      _preferredQuality,
    );

    if (result == null || result.url.isEmpty) {
      // Try fallback quality
      final fallback = await AudioSourceService.instance.getMediaSource(
        track,
        '128k',
      );
      if (fallback == null) return;
      await PlayerService.instance.setMediaSource(fallback);
      return;
    }

    // 4. Start playback
    await PlayerService.instance.setMediaSource(result);
  }
}
