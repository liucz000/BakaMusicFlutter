# Diagnosis and local review

## Root cause

Original Windows native AM playback resolved and decoded successfully, then emitted a detached Tokio worker panic during baka_engine_free. Capturing a full backtrace while keeping the probe process alive showed: Tokio blocking shutdown -> Arc<Runtime> -> apple_playback::Provider -> Apple Track/Session -> proxy Shared -> axum router/server task destruction. The proxy retained a callback that owned the same runtime scheduling the proxy. Dropping the engine left the last runtime reference inside that asynchronous cleanup graph.

## Fix and review

Provider now retains the ready Arc<PluginHost> plus the same registered slot and workspace guard. Its constructor resolves the host while the engine is alive; license/refresh callbacks use that context. The engine retains runtime ownership, so normal synchronous runtime teardown cancels and reclaims proxy tasks. No detached cleanup thread, panic suppression, shutdown_background, timeout-based runtime leak, new ABI or Flutter change.

Reviewed callback initialization/cancellation races against immutable single-flight slots and generation publication. Existing pre-call and post-call publication gates still fence retired plugins. V2 license envelopes, original entity/quality refresh arguments and timeout are unchanged. Download callbacks already retain only a plugin host, not a runtime. No critical/warning findings remain in this patch.

## Validation

- Regression first: `cargo test -p baka-ffi apple_callback_release_on_async_worker --lib` failed with the exact Tokio panic in an observed JoinHandle. This models engine-owner release before the final callback drop on an async worker, avoiding a detached panic that the harness would otherwise miss.
- After fix: `cargo test -p baka-ffi apple_ --lib`: 6 passed.
- Strengthened HLS proxy integration checks actual output bytes, runtime and plugin-context reclamation, and closed listener after engine destruction.
- `cargo test -p baka-ffi --lib`: 504 passed, 0 failed, 17 ignored; 66.05 seconds. Existing unused baka_reload_plugins warning only.
- `cargo build -p baka-ffi --lib`: passed; refreshed Windows native DLL.
- `rustfmt --edition 2024 --check rust/crates/baka-ffi/src/apple_playback.rs` and `git diff --check`: passed.
- Original unchanged user AM 1.0.1 plugin, Windows rebuilt native FFI: three isolated full source/PCM/engine-free cycles. Resolve 4570/4427/4163 ms; each decoded two seconds to 352800 nonzero PCM bytes. Engine free 1/1/0 ms. All exit codes 0, stderr bytes 0; no panic. Probes wait after free and capture stderr rather than relying on process exit alone. Credential-bearing plugin/source/output and raw backtraces remain outside Git in temporary local storage.

## Evidence boundaries

Windows host lifecycle verified; no Android/iOS speaker playback, Apple build/XCTest or installed-APK proof. Existing iOS parity and free-account signing/renewal limits remain open. Private ignored docs/IOS_STATUS.md was updated and this task includes only its related status excerpt. External Claude calls were skipped per machine-wide user instruction; review was local.
