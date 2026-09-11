# Local Android notification fixes

Based on pub.dev audio_service 0.18.19, retaining its MIT license. The Darwin
implementation is unchanged.

- Keep custom controls in the NotificationCompat action list as well as the
  MediaSession custom-action list. Upstream omits them from the former, so
  Android 12 and earlier cannot display all five BakaMusic controls.
- Dispatch explicit custom-action broadcasts through the active MediaSession,
  accepting only actions advertised by the current playback state.
- Mark the notification ongoing while playing or retaining foreground state
  through a pause, without enabling androidStopForegroundOnPause.
- Preserve `artHeaders` in Dart `MediaItem.copyWith`, including explicit
  replacement/clearing. Duration and metadata updates must retain CDN headers.

BakaMusic supplies five controls in this order: desktop lyrics (placeholder),
previous, play/pause, next, favorite. Compact indices [1, 2, 3] refer to the full
five-action list after this patch. Android 13+ and OEM media islands can choose
their own ordering from PlaybackState and are not forced into this layout.

For an upstream upgrade, reapply these changes and verify custom buttons on
Android 12 or earlier and Android 13+, plus foreground pause/resume and Stop.
