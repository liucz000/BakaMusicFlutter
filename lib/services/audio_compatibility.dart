import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../data/model/models.dart';

/// Native lossless preparation is shared by every native playback target.
bool get preferSoftwareFlac => !kIsWeb;

/// Retry an explicitly prepared PCM source once for a format failure.
/// Darwin retries require an explicitly identified native codec fallback.
/// Network failures, interruptions and stale requests never trigger decoding.
bool isDarwinNativePcmFallback(MediaSource? fallback) =>
    fallback?.audioInfo['nativePcmFallback'] == true;

/// Error numbers belong to the sink platform, never to the source origin.
bool isAudioFormatFailure(MediaSource? fallback, int code) {
  if (fallback == null) return false;
  return switch (defaultTargetPlatform) {
    TargetPlatform.android =>
      code == 1 || code == 3003 || (code >= 4000 && code < 6000),
    TargetPlatform.iOS ||
    TargetPlatform.macOS => isDarwinNativePcmFailure(fallback, code),
    _ => false,
  };
}

bool isDarwinNativePcmFailure(MediaSource? fallback, int code) =>
    isDarwinNativePcmFallback(fallback) &&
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
    if (!isAudioFormatFailure(fallback, error.code)) {
      rethrow;
    }
    onAttempt(fallback!, error.code);
    await load(fallback);
    return isCurrent() ? fallback : null;
  }
}
