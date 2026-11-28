# AM playback log inspection

- Read application diagnostics SQLite through ADB; raw copy retained outside Git.
- At 2026-11-29 01:00:40 and 01:00:41, request 6 media.resolve succeeded (1336 ms and 744 ms).
- At 01:00:42, native FFI reported apple_plugin_callback_failed; resolveSource failed after 3444 ms, followed by Player RustBridgeException.
- Current source: apple_playback.rs passes a flat request to media.license. The V2 bridge forwards the request unchanged. The local public AM plugin expects {payload}, so getAppleMusicKey receives undefined and rejects it before HTTP.
- Node reproduction confirmed the argument mismatch and successful payload-envelope admission. This verifies the source diagnosis, not real playback or the exact installed plugin bytes.
- Native callback mapping suppresses the original exception, so persisted logs alone cannot establish the underlying plugin error or exclude additional failures after this mismatch is corrected.
- No application code or device state changed. Diff review/check passed; no external Claude calls per user instruction.
