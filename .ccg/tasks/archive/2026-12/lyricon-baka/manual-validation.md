# Manual validation pending

Implementation and automated checks are separate from real Lyricon device evidence. Do not publish the upstream contribution until the user explicitly confirms functional behavior.

- Install the arm64 test APK over the current app. Enable the Lyricon central/display in the existing system configuration.
- Verify BakaMusic is discovered as a native provider with baka metadata. Installation alone is not a successful connection.
- In local and online listening, verify ordinary and word-timed lyrics, Chinese translation, romanization, duet alignment and background voices using known songs.
- Switch tracks quickly during lyric loading, switch the selected lyric source, and revisit the same track. Previous lyrics must disappear while new lyrics load.
- Pause/resume, drag forward/backwards, change speed and lyric offset; check timing after buffering and track completion.
- Hide the app, lock/unlock the screen, restart the Lyricon display/central, and verify playback and current lyrics resume. Verify existing floating/Bluetooth lyrics independently.
- Try a track with no lyrics or an unavailable lyric source; no prior track lyrics may remain.

Known API limits: Lyricon has no separate romanization-word timeline. Incomplete source word text is exported as a complete line with line timing to avoid receiver normalization dropping text. The central cannot represent a negative pre-zero lyric clock; its playback position clamps to zero. Very large payloads beyond the safe Binder budget are rejected without breaking audio.
