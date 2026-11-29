# Capacity rebalance review

User-directed local review only; external Claude unavailable by explicit override. Local read-only reviewer found native inspect/reload/LX5MiB remnants and mobile picker5MiB remnants. All now use the new10MiB policy; re-review has no Critical/Warning. SDK additions are frozen and existing signatures preserved. SQLite Immediate transaction rejects over-quota changes without replacing acknowledged data. HTTP declared and streamed bounds both enforced.

Initial real-DLL Flutter test reproduced native5MiB rejection; fixed all discovered second-stage paths, rebuilt DLL and replaced workspace-local ignored DLL used by Windows tests. Final source tests pass. Cargo test can relink the debug DLL; local artifacts are never committed.

Validation:
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host:113passed,2existing ignored. Exact32MiB HTTP text/JSON/bytes and encode/decode/zlib pass under256MiB heap; quota errors assert explicit limit errors rather than accepting OOM. Capacity suite final rerun2passed.
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --locked plugin_source_request:4passed. Declared6MiB/chunked10MiB accepted;10MiB+1 rejected both framings; revoked epoch rejected. Test socket held through response consumption to avoid Windows close races.
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --locked lx_v2_migration:25passed,1existing ignored. Existing unused-function warning remains.
- cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked:passed; copied debug DLL to ignored workspace location before Flutter integration.
- flutter test --no-pub test/plugin_source_capacity_test.dart test/workspace_plugin_source_test.dart:2passed. Covers local6/10MiB admission,10MiB restore and update, online6MiB/subscription10MiB, over-limit UTF8/wrong-ID rollback and workspace lifecycle.
- flutter test --no-pub test/corrupt_plugin_registry_test.dart test/phone_plugin_import_bridge_test.dart test/plugins/plugin_contract_test.dart:12passed.
- worker local_plugin_import_test:7passed; iOS shell checks16passed.
- dart analyze scoped fivechanged source/test files:0errors,0warnings,13existing infos; dart format fivefiles:0changes.
- git diff --check:passed. verify-change analyzer passed after running a temporary CommonJS copy because installed skill inherits an incompatible type=module package. Its heuristic report is supplementary to explicit review, tests and documentation updates.

Total unique tests across these suites179passed,3existing ignored. No Apple compilation/XCTest/device or Android APK/device memory evidence. Private ignored IOS_STATUS/IOS_BUILD updated locally and kept private. Templates not changed, deployed or pushed. Per-template snapshots retain their own budgets; native streamed media/offline foundation remain out of scope.
