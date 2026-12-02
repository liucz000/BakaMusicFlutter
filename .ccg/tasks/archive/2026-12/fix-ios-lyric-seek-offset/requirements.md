# Lyric seek and offset synchronization

- Repair the reported iOS lyric viewport staying at its previous location after a progress seek, and ineffective lyric offset adjustments.
- Trace and test the production player-to-clock-to-viewport path, including sparse position updates, manual browsing, paused playback and retained hidden lyrics.
- Preserve native Rust offset/timeline calculations, normal playback following and the existing local/online player UI.
- Validate with focused host regressions and Dart analysis; Apple build/device verification remains separate and pending on this Windows host.
- External Claude analysis/review is disabled by the user's machine-wide instruction. Perform local review instead.
- Keep pre-existing staged collection changes and unstaged native metadata work outside this task's atomic commit.
