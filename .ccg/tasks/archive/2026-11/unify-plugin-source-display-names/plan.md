# Plan

1. Audit browsing and other UI independently; confirm shared subtitle leak and
   enumerate remaining ID fallbacks. (Completed.)
2. Lead owns shared presentation helpers in lib/plugins/plugin_display_name.dart,
   PluginCatalogItem cleanup, plugin management integration and resolver/helper
   regression tests. Implement the shared helper before dependent workers.
3. Content worker owns MusicEntity subtitles; collection catalog observation;
   home/search/discovery labels and their relevant tests (including album dates).
4. Playback/download worker owns player_service.dart media metadata,
   track_identity_menu.dart and download filename presentation plus related tests.
   Workers run in parallel with disjoint file ownership and no subdelegation.
5. Run Flutter analysis and relevant native-backed widget/unit regressions;
   independent local review, address findings, record audit coverage and results.
6. Update shared specification/design documentation; inspect staged diff; commit
   coherent fix. Archive this task and commit its archive separately as required.

Acceptance: installed names across all audited ordinary displays; no raw fallback
IDs; rename/disabled/restored/missing metadata covered; typed request/identity
payloads preserved. Platform device behavior is unverified unless actually run.
