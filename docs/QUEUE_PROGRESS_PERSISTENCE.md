# Queue progress persistence (2026-10-19)

## Workspace regression assertion update (2026-10-30)

The workspace playback lifecycle regression still expected the full queue
checkpoint to contain every new position. It now decodes the progress sidecar,
checks its checkpoint ID against the saved queue, and verifies the 42-second
position. Existing checks still verify silent online reentry, resume at that
position, cancellation of stale resolution/load, and uninterrupted local playback.
Production persistence and the storage format are unchanged.

`flutter test --no-pub --concurrency=1 test/workspace_player_lifecycle_test.dart
test/queue_progress_persistence_test.dart test/playback_state_persistence_test.dart
test/playback_restore_test.dart test/workspace_queue_drafts_test.dart` passed all
8 tests. Targeted static analysis and formatting passed. These are host results;
device restart and platform storage verification remain separate.

The two-second playback checkpoint previously serialized the complete queue
through synchronous Rust FFI, even when only the position changed. This work
removes that repeated queue traversal from the UI isolate. It addresses playback
continuity while browsing a large queue; it does not add a new local-music feature
or close outstanding P0 device acceptance gates.

## Storage and ownership

- Rust owns checkpoint identity, serialization, invalidation and progress restore.
  Flutter captures snapshots synchronously, writes them in capture order using
  the existing persistence tail, then explicitly acknowledges successful writes.
- Existing `player.local.state.v1` and `player.state.v1` remain complete,
  independently readable queue checkpoints. Each new checkpoint adds a random
  128-bit `checkpointId`; its existing `positionMs` is a fallback position.
- `player.local.progress.v1` and `player.progress.v1` contain only `version: 1`,
  `checkpointId` and `positionMs`. Normal periodic saves write these small records
  and the existing owner record, without returning or parsing the full queue.
- Queue mutations invalidate that lane's checkpoint, including selection, loop
  and shuffle changes, lyric sources/offsets, artwork, edits and clearing. The
  first subsequent save serializes the new checkpoint. An unacknowledged encoded
  checkpoint is retained for retries; acknowledgement releases that cache.
- Both workspace drafts and the standalone/legacy entry use this Rust path.
  Saving progress does not clone either queue or reinterpret playback policy.

## Failure and compatibility rules

Write the full checkpoint before its progress record and acknowledge only after
every write succeeds. A failed write leaves the checkpoint eligible for retry.
Acknowledgements match the captured ID, so completion of an older save cannot
acknowledge a queue edited or cleared while that save was pending.

Restore accepts a progress record only when its version, ID and nonnegative
integer position are valid and its ID matches the stored queue. Missing, corrupt
or stale progress falls back to the checkpoint position. If a process exits
between checkpoint and progress writes, old progress cannot attach to the new
queue. Corrupt workspace drafts remain preserved and cannot be overwritten by
ordinary progress capture.

Existing installations without IDs/sidecars restore normally and acquire a
checkpoint on their next save. Downgrading to an older application restores the
fallback checkpoint position rather than newer sidecar progress. If that older
application rewrites a queue without an ID, an upgrade ignores the old sidecar.
No music files, workspace startup preferences or saved queues are migrated away.

## Measurement and validation

Windows host Rust 1.99.0 debug, 5,000 tracks and 30 consecutive saves: same-process
paired comparison, three warm-up rounds and seven alternating measured rounds,
median per path. The reference reconstructs the previous full-queue serialization
and JSON envelope; the new path uses an acknowledged queue checkpoint.

| Native serialization and response generation | Full queue | Progress only |
| --- | ---: | ---: |
| 30 saves | 474.1469 ms | 0.3254 ms |
| Last response size | 573,062 bytes | 282 bytes |

Reproduce with `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi
progress_checkpoint_measurement --lib -- --ignored --nocapture` (one command).
The benchmark excludes first-checkpoint generation, Dart decoding, preferences
storage and device rendering. No timing thresholds are used in CI. Full saves on
queue changes still have work proportional to queue size, and the OS preferences
backend may rewrite a larger backing file. These numbers are not an FPS or disk
I/O speedup claim; Android profile/release frame timing remains unverified.

Regression coverage includes bounded periodic payloads and restart with 5,000
tracks, failed/partial writes, stale acknowledgements, malformed progress,
independent draft edits/switches, metadata/preference invalidation and clear.
`queue_progress_persistence_test.dart` exercises the actual PlayerService with
real FFI and failed/delayed platform writes. Startup tests verify the baseline
stays unchanged as subsequent progress advances.

Validation in this commit:

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi --lib`:
  303 passed, 4 manual benchmarks ignored. The subsequently added
  `queue_preferences_metadata_and_edits` regression also passed independently.
- The manual paired native benchmark above passed.
- Flutter regressions: 76 tests passed across persistence, restore, startup,
  sleep/exit, playback loading, queue panels, workspace playback and source
  selection. Files: `playback_state_persistence_test.dart`,
  `playback_restore_test.dart`, `workspace_queue_drafts_test.dart`,
  `workspace_queue_startup_test.dart`, `sleep_timer_playback_test.dart`,
  `queue_progress_persistence_test.dart`, `workspace_queue_startup_local_test.dart`,
  `workspace_queue_startup_disabled_test.dart`, `playback_loading_test.dart`,
  `search_selection_test.dart`, `queue_panel_test.dart`,
  `workspace_queue_panel_test.dart` and `workspace_playback_binding_test.dart`.
- `D:/flutter/bin/flutter.bat analyze --no-pub` on the two changed Dart sources
  and two changed/added Dart tests: no issues. Dart format, changed-file rustfmt
  and whitespace checks passed. The host DLL was rebuilt for FFI tests.
- Strict crate Clippy (`-D warnings`) is blocked by existing `baka-crypto`
  warnings. `cargo clippy -p baka-ffi --lib --no-deps` completed with existing
  warnings; none originate in the added persistence logic. Skill scanners run
  through a temporary CommonJS package because their installed `.js` scripts
  inherit an incompatible ESM setting. Their Rust file scans inspect zero files,
  so those results are not used as Rust security/quality evidence. Manual diff
  review covers storage-key restrictions, corrupt-state preservation, checkpoint
  matching, write ordering and explicit acknowledgements.
- Initial Flutter failures used the old, locked host DLL; the relevant tests
  passed after loading the rebuilt DLL. No APK installation, Apple build or
  physical-device frame timing was performed.
