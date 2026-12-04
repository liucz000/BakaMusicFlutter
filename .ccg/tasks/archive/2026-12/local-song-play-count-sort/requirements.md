# Requirements
Add descending play-count sorting to local songs, persist the selection, reuse cumulative local listening statistics and keep browse/playback ordering consistent. Never count online songs or truncate to recent history.
# Plan
1. Read existing cumulative local statistics into the scope only for play-count sorting.
2. Validate and sort counts in Rust using existing stable numeric ordering.
3. Add the shared menu option and translations.
4. Add native order and Flutter preference/queue regression coverage, run relevant checks and review the diff locally. External Claude is disabled by user instruction.
5. Archive task and commit only this change; preserve pre-existing staged files.
