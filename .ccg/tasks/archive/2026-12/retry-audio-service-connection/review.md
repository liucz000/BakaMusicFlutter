# Local review

No Critical or unresolved Warning findings in this change. External Claude calls skipped per user override.

The main-thread connection owner shares one sequence across engine/activity/configure, retains pre-configure terminal causes, caps attempts at three and bounds each pending future to five seconds. Backoff is 250/750 ms (16 seconds scheduled total for three stalled attempts, subject to main-looper scheduling). All failed futures are released, stale callbacks are fenced, successful future ownership is retained until detach and pending configure replies settle once. Final errors retain up to three bounded failure stacks, with attempt/elapsed and activity/service diagnostics also sent to platform logging and the existing diagnostic bridge. Duplicate configure cannot overwrite its pending predecessor.

Verification:
- Android: gradlew :audio_service:testDebugUnitTest --console=plain passed all 45 tests, including 10 new retry/configure regressions.
- Shared Flutter startup: D:/flutter/bin/flutter.bat test test/startup_tasks_test.dart passed all 8 tests.
- Java compilation and staged diff whitespace checks passed.
- verify-quality scanned 15 Java files: no errors; existing long-file warnings for AudioService and AudioServicePlugin. No unrelated refactoring performed.
- verify-change staged analysis passed; its added-file README suggestion is not applicable to a private connection helper with unchanged user configuration. Its line totals report zero despite the staged diff; actual Git diff was reviewed manually.
- Skill scripts required a process-local CommonJS loader because the machine's parent package declares ES modules. Skill files were not modified.

No APK build or affected-device reproduction is claimed. Runtime behavior on the reporting device remains to be verified. Existing unrelated player/spec edits were excluded. No reusable spec addition is necessary beyond the connection ownership contract captured here.
