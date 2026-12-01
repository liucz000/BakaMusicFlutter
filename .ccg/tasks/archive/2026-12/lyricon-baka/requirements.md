# Requirements

Provide native Lyricon support in BakaMusic for both local and online playback. Identifier: baka. Reference: published Lyricon API 0.1.85. Provider author: Zencok. Use published Maven dependency; do not depend on reference checkout at runtime/build time.

Preserve Rust-owned parsing, lyric repair, duet/background handling and time calculations. Publish complete timed lyrics with translation, romanization, aligned duet and background voices, current track metadata, pause/resume, seek, offsets and speed. Clear old lyrics on track/source changes, ignore stale asynchronous results, support central reconnect/background playback, and do not interfere with Bluetooth/desktop lyric controls.

Deliver arm64 release APK for manual validation. Device functionality remains awaiting user verification. Prepare upstream native-adaptation listing request locally; do not publish upstream PR/issues until user confirms functionality. No external Claude calls.
