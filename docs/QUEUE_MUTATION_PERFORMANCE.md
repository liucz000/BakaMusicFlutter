# Large queue mutation performance (2026-10-19)

This change reduces UI-isolate work during track selection and playback settings
changes. It supports the existing P0 listening journey with a large queue; it
does not expand local-music scope or close device acceptance gates.

## Implementation

- Rust `Queue` retains songs, playback order and the three metadata collections
  in separate `Arc<Vec<...>>` buffers. Candidate commands, active playback and
  source-owned drafts share those buffers. `Arc::make_mut` detaches only buffers
  that an actual edit changes. Index/repeat changes no longer deep-copy songs,
  and shuffle rebuilds order without copying songs.
- Workspace commands still evaluate a candidate and validate it before committing
  either draft or active playback. Denied network actions, stale row identities,
  corrupt drafts and invalid commands retain their original rollback behavior.
  Sharing introduces no interior mutation or new unsafe code.
- Covers remain materialized in the song records. Only commands introducing
  songs or setting covers apply overrides; normal navigation, snapshots and
  preference changes no longer rescan all songs against every cover override.
  Reset still restores the retained original cover.
- Identity lookup and row validation borrow queue entries directly, instead of
  constructing full JSON snapshots to find one entry. Workspace adoption reuses
  a full result when one is already available.
- `compact: true` opts `lyricOffset` and `lyricSource` into scalar responses.
  Default responses remain compatible with callers expecting full metadata and
  tracks. Both modes retain identical native state and stored queue bytes.
- Flutter requests compact metadata results and replaces its immutable song list
  only when native state includes tracks. Notifications still publish the current
  index/workspace; publishing no longer recopies an unchanged list. Old snapshots
  remain immutable and survive later queue edits/clear without changing contents.

Queue/draft ownership, shuffle/repeat policy, persistence namespaces, checkpoint
acknowledgements and stored JSON formats are unchanged. The previous progress
optimization is documented in [QUEUE_PROGRESS_PERSISTENCE.md](QUEUE_PROGRESS_PERSISTENCE.md).

## Before/after measurement

Windows host, Rust 1.99.0 debug. The same ignored benchmark was added and run
before the implementation change, then run again after the change. Each case
uses 5,000 synthetic songs and four cover overrides, three warm-up rounds and
the median of seven measured rounds, 30 commands per round. Timing includes
workspace command evaluation and JSON response encoding, excludes fixture
construction and assertions, and is never a CI pass/fail threshold.

| 30 native commands | Before | After |
| --- | ---: | ---: |
| Next track | 783.5455 ms | 0.1918 ms |
| Cycle repeat mode | 759.9560 ms | 0.1879 ms |
| Set lyric offset with compact response requested | 1141.1896 ms | 0.2263 ms |

Next/repeat responses stayed at 171 bytes; lyric-offset responses fell from
493,477 to 171 bytes because the older implementation ignored `compact`.
The benchmark request sequence and fixture are identical before/after.

Reproduce with:

```text
cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi queue_mutation_measurement --lib -- --ignored --nocapture
```

These are native command timings, not complete track-switch latency or device
FPS. Audio source resolution/loading and subsequent persistence are outside the
measurement. Actual song edits/full snapshots and the first full save after a
queue/configuration change still have work proportional to queue size. Some
identity/order lookups remain linear; shuffling still generates a new order.
No claim is made about peak memory, Android profile/release or Apple devices.

## Validation

- Native tests verify shared-buffer reuse during navigation/configuration changes,
  retained candidate isolation during edits, compact/full metadata equivalence
  and byte-identical queue storage. Existing tests cover numeric/string identity,
  cover updates/reset, local/online draft separation, denied commands, stale row
  validation, shuffle/repeat, clear and delayed persistence acknowledgements.
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi --lib -- --test-threads=2`:
  308 passed, 5 manual benchmarks ignored. Initial default-concurrency execution
  stalled in the unchanged LX initialization/crypto test; that test passed alone
  immediately, and the complete two-thread rerun passed. No tests were weakened.
- The paired native benchmark passed; the host DLL was rebuilt for Flutter FFI
  verification. Dart analysis of changed source/test files passed.
- Flutter restore tests additionally verify song-list identity survives repeat,
  shuffle and lyric-offset changes; old snapshots reject mutation and retain
  their original contents after clear. Flutter regressions passed all 78 tests
  across `player_queue_test.dart`, `playback_restore_test.dart`,
  `workspace_queue_drafts_test.dart`, `workspace_queue_startup_test.dart`,
  `workspace_queue_startup_local_test.dart`, `workspace_queue_startup_disabled_test.dart`,
  `workspace_local_queue_startup_test.dart`, `workspace_local_queue_startup_disabled_test.dart`,
  `workspace_local_queue_startup_unavailable_test.dart`, `queue_progress_persistence_test.dart`,
  `queue_panel_test.dart`, `workspace_queue_panel_test.dart`,
  `search_selection_test.dart`, `playback_loading_test.dart`,
  `sleep_timer_playback_test.dart` and `playback_state_persistence_test.dart`.
- Non-strict crate Clippy completed with the same 55 existing warnings; none
  originate in the added code. Changed-file formatting and manual diff review
  cover data isolation and unchanged storage/network boundaries. Skill scanners
  inspect zero Rust files, so their output is not treated as Rust validation.

No APK was installed and no physical-device frame timing was collected.
