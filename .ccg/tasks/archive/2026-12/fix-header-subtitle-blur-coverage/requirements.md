# Requirements

- Fix the user's confirmed regression: effective wallpaper-header blur must cover the complete main and secondary title rows, matching the earlier full-header blur.
- The existing quartic alpha fade begins three sigma before the bottom and intrudes behind the secondary title; keeping widget dimensions alone is insufficient.
- Keep title geometry, text scaling, scrolling/collapse, bottom controls, safe areas, navigation, zero blur, high contrast and no-wallpaper tint intact.
- Limit edge treatment to available non-text padding and preserve a seamless edge without a solid strip. Do not restore segmented filters or density-dependent pass counts.
- Add patterned pixel coverage assertions at actual shared header subtitle bounds, not only flat-color seam tests or a one-row diagnostic scene.
- Validate constant-pass work, retained blur, sharp foreground, black lower content, fractional DPR and shared header states; run required navigation checks and separate real-device evidence.
- Preserve unrelated staged task files and concurrent download edits. External Claude calls remain prohibited; use local analysis/review and tests.
