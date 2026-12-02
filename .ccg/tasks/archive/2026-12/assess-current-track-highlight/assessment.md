# Value-realization assessment

Scope: design advice only; no playback highlighting code changed.

Value clarity (clear outcome, incomplete presentation): listeners need to recognize the current track while browsing and confirm the locator destination. A persistent title treatment communicates the current item; a temporary locator treatment communicates arrival.
Value timeline (immediate and continuous): identification remains useful before and after the locate interaction. A timed-only title highlight expires while the underlying current item remains unchanged.
Value perception (current gap): inspected CurrentTrackLocator only scrolls, and MusicTrackTile has batch-selection styling but no current-playback title input. Recommend persistent accessible accent title and a small non-color current-item indicator. Optionally add one low-contrast row emphasis fading after roughly one second once scrolling completes.
Value discovery (no new controls required): playback, manual scrolling and locator use naturally expose the same marker. Do not add a setting. Validate with a long list, pause/resume, next track, filtering and batch selection; do not claim user validation has occurred.

Recommendation: prioritize persistent current-item styling. Pausing retains the current-item marker; advancing moves it. Preserve artwork, metadata contrast and batch-selection meaning. Match canonical source and track identity, not title text. Avoid persistent full-row fill, looping pulse and a transient title color that disappears after locating.

Accessibility reference: https://www.w3.org/TR/WCAG21/#use-of-color (use a non-color cue alongside color).
Validation: source inspection and product analysis only; no new executable behavior.
