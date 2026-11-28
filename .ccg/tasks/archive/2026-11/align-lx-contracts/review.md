# Review and validation

Independent local reference and implementation reviews completed. External
Claude was not called, per user machine-wide override.

Resolved review findings:

- LX abort must deliver one error callback, not just suppress callbacks. Rust
  per-request cancellation now closes transport, while promise rejection settles
  the original callback exactly once. Scope/workspace cancellation stays intact.
- Native cancellation registered before returned futures are polled. Immediate
  abort opens no socket; stalled headers/body close without JS driving progress;
  another request remains healthy. Raw duplicate-ID cleanup now compares handle
  identity; invalid/zero/noncanonical IDs cannot alias cancellation token zero.
- Android Base64 skips nonalphabet characters and unused pad bits but rejects
  partially supplied padding. Fixed vectors cover those rules, CESU-8, malformed
  decoder bytes, lone surrogates and original binary identity.
- Timer integer conversion uses parseInt, including scientific notation. Numeric
  IDs start at0; long waits chain native60s segments and preserve cancellation.
  Nonfinite delays deliberately reject rather than invoking uncertain JNI casts.
- MD5 validates string input and percent-encoded native guard; AES/RSA use Java
  UTF8 for strings and LX decoder/base64 for arrays, including CBC IV adjustment
  and empty buffer on native cipher failure. Native crypto remains Rust.
- Previous fcdebc3 adapter hashes verified in LF/CRLF and added to refresh pins.
  Existing literal exports/manifests remain exact. Newly supported git/local
  protocols require source update/reimport if absent from the old manifest.
- MusicUrl normalized result is bounded to2MiB. Exact original native envelope
  includes an opaque request key/status and may reject slightly earlier near the
  boundary; this is bounded normalized-response parity, not exact envelope bytes.

No remaining concrete release blocker found in changed paths. Remaining UI,
provider/binding, background interval and Android/device boundaries are explicit
in docs/design/plugin-v2/LX_COMPATIBILITY.md. Prepared git/local musicUrl fixture
success does not establish complete provider installation/product journeys or
local lyric/pic resolver support.

Validation:

- cargo test -p baka-ffi --lib --quiet -- --test-threads=4:502 passed,17 ignored,
  including actual60s HTTP timeout and actual65s never-inited rejection.
- Initial default-concurrency FFI:500 passed,2 failed,17 ignored. Two audio resume
  tests saw a missing If-Range header; each passed isolated and the controlled
  full rerun passed. Inspection found audio uses direct reqwest/local headers,
  not the changed plugin HTTP shim. The cause is unconfirmed; no audio code or
  timeouts were modified, and the initial failure is retained here honestly.
- cargo test -p baka-plugin-host --quiet:110 passed,2 ignored. Includes independent
  socket abort, call cancellation, shutdown, timers, native SDK and V2 isolation.
- cargo rustc -p baka-ffi --lib --crate-type cdylib -- -C link-arg=/DEBUG:NONE:
  current Windows DLL built successfully.
- D:/flutter/bin/flutter.bat test --no-pub test/plugin_lx_import_test.dart
  test/plugin_lx_upgrade_test.dart test/plugin_v2_bridge_test.dart
  test/lazy_plugin_bridge_test.dart test/plugins/plugin_binding_policy_test.dart:
  9 passed,1 explicit private-source probe skipped.
- node --test docs/design/plugin-v2/authoring/contract.test.cjs:5 passed.
  Authoring check.cjs smoke/negative checks passed. SDK declarations updated.
- rustfmt --check changed modules, node --check changed JS, git diff --check pass.
- verify-security JS scanner:3 FFI/4 host JS files,no findings. Rust reviewed
  manually. verify-quality:114 files,0 errors,28 existing module warnings.
  verify-change passes. Skill launchers use temporary CommonJS loader to respect
  machine package.json; no installed skill or machine setting was modified.
- No APK, Android device, Apple build or live third-party source evidence.
