# Local review

Critical: none. Reviewed startup orchestration and native-log readiness barrier
locally and with a separate Codex reviewer. External Claude was not invoked.

- Independent stages are wrapped by async StartupTrace.stage, so synchronous
  throws do not prevent remaining work from starting. Future.wait settles all
  peers before propagating the first observed error and its stack.
- Locale/custom logo restoration and log initialization still precede UI/service
  startup. Both lyric services still follow playback restore and finish before
  workspace activation. Their optional errors remain in the owning notifier.
- Log initialization gates the existing command tail before asynchronous setup.
  Native initialization releases it in finally, before its own flush. Bounded
  buffering and read/export ordering remain intact, including failure paths.
- Warning (nonblocking): real-main overlay-to-workspace activation is checked by
  static ordering plus helper/service tests; a held-overlay end-to-end startup
  test would improve coverage. Current awaits were inspected explicitly.

Validation (Windows, shared D:/flutter SDK):
- Related startup/branding/workspace/overlay/log suite: 76 tests passed.
- Startup/main-failure/log suite with BAKA_STARTUP_TRACE=true: 16 tests passed.
- Targeted Dart analysis: exit 0; two pre-existing material.dart deprecation infos,
  no errors or warnings. Format and git diff --check passed.
- Controlled scheduler comparison: original serial waits 360ms versus concurrent
  waits 160ms with identical synthetic 120/80/160ms tasks. This measures scheduling,
  not app cold-start speed. Real main failure test holds logger initialization
  while observing preference startup and verifies failure waits for all peers.
- Log tests include native FFI persistence, held init/timer/error/read/export,
  1000 error events bounded to 256 retained, and failed initialization release.
- verify-change script ran from an ignored CommonJS-compatible local copy after
  the installed script failed under the host ESM package context. It reported no
  issues but does not classify Dart code, so scope/docs were reviewed manually.
- No adb devices connected. Android/iOS device cold-start, raster, CPU, power and
  resident-memory changes remain unmeasured; no device performance claim made.

No public API/settings/feature change requiring README updates. Startup readiness
convention recorded in the existing internal guide. Diagnostics remain ignored
under artifacts/logs/optimize-startup-concurrency/.
