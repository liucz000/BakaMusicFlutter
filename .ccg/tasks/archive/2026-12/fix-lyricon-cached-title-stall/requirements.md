# Requirements and local analysis

User reports many songs on a second Android device show only titles in Lyricon while lyrics render normally inside BakaMusic. Read-only device inspection found 85 saved lyric documents: 76 predate lyriconLines, nine include it. The native durable store returns parsedLines unchanged, and LyriconPublisher treats the absent derived field as empty lyrics.

Upgrade derived Lyricon data at native disk-cache hydration from the existing repaired Line model, preserving raw, parsed and all other fields. Preserve existing array exports (including empty); preserve unreadable legacy models without forcing network. Do not clear caches, redownload, replay raw decryption/repair, or write during hydration. Existing account/cache publication fences continue to own durable updates.

Scope: lyric_store.rs and lyric_lifetime_tests.rs. Local independent analysis/review only; no external Claude calls. Validate offline shared hydration, cache reuse, persistence fencing and original-data preservation, plus current publisher regressions and release artifact. Device validation remains user-controlled; upstream PR/issue remains unpublished.
