import 'package:just_audio/just_audio.dart';

import '../data/model/models.dart';

/// Retry only an explicitly prepared PCM compatibility source, once, for a
/// renderer/format failure. Network failures and stale requests never downmix.
Future<MediaSource?> loadWithAudioCompatibility({
  required MediaSource source,
  required Future<void> Function(MediaSource) load,
  required bool Function() isCurrent,
  required void Function(MediaSource, int?) onAttempt,
}) async {
  if (!isCurrent()) return null;
  onAttempt(source, null);
  try {
    await load(source);
    return isCurrent() ? source : null;
  } on PlayerException catch (error) {
    final fallback = source.compatibilitySource;
    if (!isCurrent()) return null;
    // just_audio preserves ExoPlaybackException.TYPE_RENDERER (1).
    // Direct Media3 errors use the 4xxx/5xxx decoder/sink ranges.
    if (fallback == null ||
        !(error.code == 1 ||
            error.code == 3003 ||
            (error.code >= 4000 && error.code < 6000))) {
      rethrow;
    }
    onAttempt(fallback, error.code);
    await load(fallback);
    return isCurrent() ? fallback : null;
  }
}
