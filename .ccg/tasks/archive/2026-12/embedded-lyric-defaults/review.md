# Local review

- Default selected order is explicitly romanization, original, translation; both word-time options default true.
- Independent LRC still defaults false in DownloadPostprocessOptions and preference restoration. Existing saved JSON and queued snapshots are not rewritten.
- Added explicit first-use service/UI assertions and a restart regression preserving previously saved custom content, disabled timing and enabled LRC.
- Tests requiring a specific custom untimed/two-track setup now provide it explicitly rather than depending on application defaults.
- Current README configuration descriptions updated in place; no changelog appended. No new spec convention needed.
- External Claude calls skipped under user override; local diff review completed.

# Validation

- Combined embedded preferences/settings/export, download postprocess and managed postprocess suite: 42 passed before the additional saved-choice regression.
- Final preferences suite rerun includes saved-choice regression: 14 passed; total distinct covered tests across these runs: 43.
- Scoped analyzer --no-fatal-infos exit 0, no errors/warnings; one existing material import SDK deprecation info.
- Formatting and diff whitespace checks passed. Rust serialization itself unchanged.
