# Plan

1. Review the 15 commits after release 0.6.1 across downloads, local browsing, shared rendering and Android audio fallback.
2. Downloads service: eliminate repeated linear order membership scans during native ledger reload without changing task order, revision checks or native ownership. Measure large-ledger scaling and cover reload/removal/retry behavior.
3. Downloads UI: compute category summaries in one pass and retain static header/configuration during byte-only progress changes. Test notification-driven behavior and rebuild counts, retaining wallpaper/category/menu behavior.
4. Local statistics: assess reducing platform round trips for scoped cumulative counts while preserving SQLite compatibility, input scoping and frozen playback order. Implement only a measured, behavior-preserving improvement.
5. Run focused regressions and analysis, review all changes locally (external Claude disabled), archive this task and commit only this work. Keep pre-existing staged files out of the commit.

File ownership: download worker owns lib/download/download_service.dart and test/download_manager_service_test.dart; UI worker owns lib/features/downloads/downloads_page.dart and test/download_manager_page_test.dart. Root owns local statistics/tests and task records. Workers may add one focused performance test per owned area if useful; no shared file edits.
