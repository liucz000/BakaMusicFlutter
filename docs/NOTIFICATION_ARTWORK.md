# Notification artwork HTTP policy

The notification must use `kArtworkRequestHeaders`, like the player artwork
loader. Some image CDNs reject Dart's default User-Agent. On 2026-09-11 the
connected device logged an artwork HTTP 403; requesting that same wy image
with the player headers returned HTTP 200, while a Dart User-Agent returned 403.

The vendored audio_service `MediaItem.copyWith` now preserves `artHeaders`.
Otherwise duration/metadata updates silently drop the headers even if the
original media item was constructed correctly. Callers can explicitly replace
or clear the headers, consistently with the other nullable copyWith fields.

Validation: `flutter test test/media_notification_test.dart test/artwork_cache_test.dart`
and targeted Flutter analysis. A rebuilt app still needs notification/lock-screen
verification on the affected device; the current installed APK is unchanged.
