# Restore local presentation during online startup

## Local review

The restored selected local track now initializes the existing local runtime before publishing the selection. Both legacy and workspace queue restore paths share this behavior. Already bound libraries are reused; online tracks keep local initialization lazy. Metadata and artwork read failures retain recoverable saved state. Existing track, resolver, asset identity and playback guards prevent stale presentation publication. Late resolver binding invalidates lyric consumers. No audio source is prepared and no playback or workspace switch is introduced.

No blocking issue found in the scoped diff. External Claude calls were skipped per the machine-wide instruction. This is local code review and host-test evidence, not device verification.

## Value assessment (value-realization)

- Value clarity: clear. The listener retains the selected song's identity, cover and lyrics after restarting. Success is a restored listening screen without manually opening local music.
- Value timeline: immediate at startup. Initialization belongs before restored selection publication because requiring a play action postpones the expected result.
- Value perception: visible through the existing title, artist, album, artwork and lyrics. Additional explanatory copy would add no useful evidence of success.
- Value discovery: automatic in the existing journey. No new page, action or onboarding is necessary. The key acceptance question is whether reopening the app alone produces the expected song state; the new cold-library tests exercise that condition.

## Validation

- Focused Flutter analysis: passed, with only an existing informational material-import deprecation in the old artwork test.
- Latest ten-file host regression run: 20 passed, 1 failed. Both new restore tests passed, covering a real tagged original, closed/reopened native library, actual artwork and embedded lyrics, unchanged saved state, no audio calls, online workspace ownership, failed initialization retry and lazy online-only restore.
- Existing baseline failure: workspace_local_queue_startup_disabled_test expects an initial 8-second position but receives null. The same failure was reproduced with HEAD player_service.dart before this change.
- Another baseline failure previously checked separately: workspace_local_queue_startup_test times out waiting for autoplay. The same timeout was reproduced with HEAD player_service.dart.
- git diff --check: passed.
- No device verification performed.

The pre-existing uncommitted Rust lyrics change is excluded from this task.
