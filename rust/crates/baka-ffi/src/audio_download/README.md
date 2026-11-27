# Native audio download transport

The `audio_download.rs` module and this directory provide native HTTP transport,
resume validation, format checks and file publication for managed downloads.
Flutter polls progress and results through the existing FFI task runner.

The workspace task layer owns source resolution and execution leases. Start,
poll and cancel operations must carry the same task lease and job identity.
Terminal jobs can be forgotten after their result is consumed.

Publication receipts protect the interval before the download ledger commits
the transfer checkpoint. After that handoff, Rust retires owned partials and
sidecars through the ledger's durable cleanup queue. Cancellation retains
resumable data; explicit discard and task removal clean owned internal files
after writers exit. Unknown or ambiguous files remain untouched.

This module does not resolve plugins, download artwork or lyrics, or modify
original local music files. Transport validation is not a full media decode.

Run the module tests from `rust/`:

```sh
cargo test -p baka-ffi audio_download --lib
```

The Flutter task-chain regressions in `test/workspace_audio_task_chain_test.dart`
and `test/workspace_audio_download_test.dart` require a matching host native library.
