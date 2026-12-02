# Requirements

Implement the current approved proposal from the previous evaluation, honoring user corrections: no local Library refresh/letter rail, no independent normal-state sorting or management buttons; add one trailing More menu to each Library playlist heading; long-press the existing songs-list text in the shared collection viewport to manage songs. Preserve actual shared Miuix components, theme, wallpaper, hero, player and list geometry.

Library: select by stable playlist IDs, select all, confirmed batch delete only collection relationships, preserve playback and source files; custom draft drag order and move-to-top, cancel/done, durable independent local/online order with new playlists prepended. Long-press card enters selection, single-item overflow retained outside selection.

Collections: owned playlist removal, favorites cancellation and history removal with correct labels; no remote readonly deletion. Freeze current loaded filtered view when entering selection. Selected rows must never play. Preserve failed selection after awaited errors; successful transactions produce actual feedback. Return dismisses popup, exits selection, then navigates, under actual WorkspaceShell and local-tab history. Workspace/tab hiding must retire selection without leaking into another catalog.

Prioritize native local schema/transactions through existing JSON bridge, no source-file copying/deletion. Existing online SQL ownership remains in its service. No external Claude calls. Host tests are distinct from device proof.
