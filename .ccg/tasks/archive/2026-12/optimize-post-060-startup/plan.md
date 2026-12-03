# Plan

1. Trace post-0.6.0 preparation changes and independent Rust/Dart critical paths.
2. Select demonstrated bottlenecks; record file ownership before implementation.
3. Implement localized Rust improvements and, where independent evidence warrants, Dart improvements with regression tests.
4. Compare baseline/candidate request or work counts; verify output, cancellation and source-boundary behavior. Run relevant native and Flutter suites.
5. Review staged changes, preserve unrelated edits, commit atomic changes and archive task with validation limits.

# Ownership

Lead owns task records and integration. Analysis workers are read-only until precise implementation ownership is assigned. No worker may invoke external Claude or spawn further agents.

# Confirmed Dart bottleneck and ownership

Local getLyric is queued ahead of source preparation both explicitly and via synchronous currentTrack consumers. Shared local-library and Android original-access queues serialize this optional work with audio admission. Worker fix_local_startup_order owns ONLY lib/services/player_service.dart and new test/local_playback_startup_test.dart. Reserve local resolution after required binding/original mutation barriers but before notifier publication and lyrics; keep online concurrency, existing stale-selection and abandoned-lease guards. Test a synchronous consumer and held lyric access using real original audio.

# Baseline

Existing shared_alac and alac_startup suites: 7 passed on unchanged production. Declared ALAC16 preparation = 1 origin request; ALAC24 = 3. Existing guarded slow-body path still requests initial header again after tail seek. These counts are preparation requests, not device latency.

# Confirmed native bottleneck and ownership

Generic opaque MP4 discovery discards its parsed FormatReader after identifying ALAC; declared ALAC preparation then reopens and reparses the same container. Worker reuse_discovered_alac_layout owns ONLY baka-proxy src/local_alac.rs, src/probe.rs, src/alac.rs, src/flac.rs and tests/alac_startup.rs. Extract construction from parsed format, return compact validated ALAC layout, and register it using the shared existing policy. Seed generic discovery with its unread first bounded response and preserve strong ETag, admission validation, source parent, bounded logical reads and cancellation. No URL cache or retained decoder. Record actual full-chain baseline and candidate request counts; audit predictions are not measurements.

# Integration ownership

Lead owns .ccg task/spec, module DESIGN and docs/IOS_STATUS.md, combined local review, broader proxy/FFI/Flutter validation and Git commits. Workers do not stage or commit. Local lyrics.rs initial SHA256 395A5E7F56D74F1C64CDEFB998B6537412EAB406E52EA888110D1F2EDAF4DDD8 is excluded.
