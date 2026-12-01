# Plan

1. Lead owns lib/main.dart, lib/core/startup_tasks.dart and their startup tests:
   overlap independent pre-frame stages and independent restored-player overlays.
   Preserve all readiness/failure barriers, stage traces and optional error state.
2. Logging worker owns lib/core/app_log.dart and test/app_log_test.dart only:
   preserve bounded buffering and serialize flush/read/export behind initialization,
   including debug trace/error writes during a held database initialization.
   Initialization must be able to flush without waiting on itself.
3. Lead runs timing, real-main failure, branding, workspace and overlay regressions;
   worker runs logger tests. Local reviewer checks integrated diff without edits.
4. Lead addresses findings, runs appropriate final checks, records accurate host
   evidence and remaining device verification, archives task and commits atomically.

No Claude calls. Parallel agent work uses the current Codex model only.
No user-facing README change: features, APIs and settings are unchanged.
