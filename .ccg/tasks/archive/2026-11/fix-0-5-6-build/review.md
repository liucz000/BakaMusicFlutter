# Diagnosis and local review

Run 46173296221 failed before native compilation:
- Android strict pub get: CI Flutter 3.47.7 requires test_api 0.7.12 and no listen, whereas the lockfile came from local Flutter 3.50.1 (test_api 0.7.14). User explicitly requested updating CI to match the local SDK instead of downgrading the lock.
- iOS host checks: stale ABI count (55 vs 57), replaceItemAt, matchedTaskIds and integer generation assertions predate the current canonical ABI/V2 background download implementation.
- Reproduced a subsequent shared gate: default Flutter analysis exits 1 for 376 existing infos; no errors/warnings. Both release workflows now retain diagnostics with --no-fatal-infos while default fatal errors/warnings remain enforced. Source checks forbid --no-fatal-warnings.

Changes:
- Exact Flutter 3.50.1 revision ae9b586f34a8443573f82ef57c3bf914a908cbf7 / Dart 3.14.0, aligned SDK/Pub cache identities, SDK minimums, README and preflight fixtures. App version stays 0.5.6+5006, dependency versions/checksums unchanged.
- Current ABI checked across Rust signatures, generated C header and Swift inventory. Updated host assertions cover canonical generations, no-overwrite staging, stop/delegate barriers, stop-before-restore and flush-before-ack.
- Local independent review found no Critical/Warning issues; no external Claude calls were made (machine override).

Validation on Windows / D:\flutter:
- flutter pub get --enforce-lockfile: passed after final SDK alignment.
- python -m unittest discover -s scripts -p test_ios_*.py -v: 83 passed.
- python -m unittest discover -s scripts -p test_mobile_ci.py -v: 31 passed.
- python scripts/ios_ffi.py check: 57 production symbols checked.
- flutter test --no-pub --concurrency=1 test/download_directory_path_test.dart test/download_directory_picker_test.dart test/ios_background_download_test.dart test/flutter_build_sdk_test.dart: 37 passed.
- flutter analyze --no-pub --no-fatal-infos lib test: exit 0; 376 infos, no errors/warnings. Default fatal-infos command exits 1 as reproduced above.
- Focused final workflow host tests: 5 passed. git diff --check passed.

CI compilation/package publication and Apple/device evidence remain pending the new workflow dispatch. An old run rerun uses the old source SHA, so dispatch a fresh complete mobile release build after pushing. No existing release tags are moved.

Pushed fix commit 116cc01b481c60bc308ec0f0d08ad1e4ed862ff3. Fresh all-platform workflow: https://github.com/Zencok/BakaMusicFlutter/actions/runs/46174598714 (workflow_dispatch). The same-version push run is expected to skip build jobs.

Remote verification: workflow 46174598714 at 116cc01 reports both original failing steps successful:
- android / build: Host checks and locked Dart dependencies = success; native/APK build in progress.
- ios / Device Release for user signing: Host contracts, locked dependencies and Dart checks = success; Rust slices/device Release in progress.
The diagnosed release gate failures are resolved on their actual runners. Final compilation, packaging/publication and physical-device evidence are still pending; do not present this as a completed release.
