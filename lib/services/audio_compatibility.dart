import 'package:just_audio/just_audio.dart';

import '../data/model/models.dart';

/// Retry an explicitly prepared PCM source once for a format failure.
/// Darwin AC-4 retries require native identification of an AC-4 fallback.
/// Network failures, interruptions and stale requests never trigger decoding.
bool isDarwinAc4Failure(MediaSource? fallback, int code) =>
    fallback?.audioInfo['decoder'] == 'baka-ac4-rust' &&
    const {-11828, -11833, -11821}.contains(code);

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
    final darwinAc4 = isDarwinAc4Failure(fallback, error.code);
    if (fallback == null ||
        !(darwinAc4 ||
            error.code == 1 ||
            error.code == 3003 ||
            (error.code >= 4000 && error.code < 6000))) {
      rethrow;
    }
    onAttempt(fallback, error.code);
    await load(fallback);
    return isCurrent() ? fallback : null;
  }
}
