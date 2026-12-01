# Requirements

Reduce unnecessary waits before the bootstrap frame and workspace readiness.
Keep locale/custom branding restored before attaching UI. Keep logging initialized
before guarded service startup. Both overlay services must follow restored playback
and finish before workspace activation. Preserve optional service error reporting,
first-failure stack traces and settling of all started work on failure.

Scope: startup orchestration and its tests, plus the log initialization barrier and its tests.
Use the existing StartupTrace phase names. No external Claude calls (machine-wide
user override). No connected adb devices; deterministic host timings are scheduling
evidence only and cannot establish real cold-start, raster, CPU or battery gains.

Analysis: pre-frame logging, platform inbox registration and locale/branding reads
are independent but currently serialized. Lyricon and desktop overlay initialization
use separate channels/state and both depend only on the already restored player.
Their waits can overlap. Logging must buffer writes from concurrent stages until
its own native initialization settles; debugPrint tracing can write before then.

Validation: controlled delayed tasks comparing previous serial schedule with the
new schedule, held-task and sync/async failure tests, actual main failure regression,
startup/workspace/player/overlay regression tests, targeted static analysis.
