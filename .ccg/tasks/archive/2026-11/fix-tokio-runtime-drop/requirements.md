# Requirements and diagnosis

The complete native backtrace locates Runtime -> Arc<Runtime> -> apple_playback::Provider -> Apple Track/Session -> proxy Shared -> axum router/server task destruction. The callback retains the runtime that schedules the proxy, so engine destruction can move its final runtime drop onto an async worker.

Keep the runtime owned by the engine. Initialize/retain the registered plugin host before constructing the long-lived callback; preserve the registered slot/generation checks, workspace admission, V2 payload, license timeout and refresh arguments. Do not suppress panic, leak runtime, or introduce detached cleanup threads. Validate final callback release on an async worker, HLS proxy teardown, all native FFI regressions, and the original AM plugin with actual PCM decode and clean native teardown. No ABI/Flutter changes. Claude calls remain disabled; use local review.
