# Local review and validation

Scope: source-only audit of opportunities that preserve visual, interaction,
audio, navigation and persistence behavior. No production or test source changed.
The report separates eight concrete opportunities from candidates needing more
measurement/equivalence work. It makes no device FPS, memory or battery claim.

External Claude was never invoked, following the user's machine-wide override.
Semantic code search returned HTTP 401; local rg was used without retries.

## Review ownership

- Flutter explorer: search probe lifetime, local playlist materialization and
  harmony-group measurement callbacks; read-only, no descendants.
- Rust explorer: capability checks, prefetch construction, transport/notification
  and lyric consumer sharing; read-only, no descendants.
- Lead: SQLite/artwork, backup codec, history notifications, deduplication against
  prior work, evidence consolidation and final report.
- Independent local reviewer: report claims, call chains and preservation limits.

## Completed validation

Shared Windows Flutter SDK: D:/flutter. Existing host FFI DLL was used; no DLL,
APK, platform export, source, settings or device session was changed.

- Flutter first batch: 38 passed / one opt-in measurement skipped. Files:
  library_artwork_pagination_test.dart, large_playlist_loading_test.dart,
  backup_v3_test.dart, settings_backup_test.dart, lyric_performance_test.dart,
  realtime_pv_performance_test.dart.
- Flutter second batch: 53 passed. Files: lyric_search_result_test.dart,
  local_playlists_page_test.dart, lyric_group_view_test.dart,
  lyric_group_geometry_test.dart, local_library_overview_test.dart.
- Total Flutter: 91 passed / one skipped. Existing 60/120-Hz lyric tests report
  zero release row rebuilds and unchanged two rasterizations.
- cargo test -p baka-core --locked backup:: -- --nocapture: four passed.
- cargo test -p baka-plugin-host --locked --test v2_contract: seven passed.
- Rust explorer ran native_prefetch_is_bounded_and_reused_by_next_track:
  one passed; lyric_request::lifetime_tests: four passed. Existing dead-code
  warning retained. Total native tests in this audit: 16 passed.
- flutter analyze --no-pub lib test: zero errors, zero warnings, 368 informational
  lints; exit 1 due to those pre-existing lints. Not described as a clean pass.
- Final report is UTF-8 without replacement characters; whitespace and staged
  file review are checked before commit. Generated logs/caches stay ignored.

## Preservation issues addressed during synthesis

- Explicit cover precedence permits skipping fallback reads; keep keyset tie
  ordering, invalid JSON tolerance and old Android SQLite compatibility.
- Moving backup work to an isolate does not itself reduce peak memory. Preserve
  version migration, byte/count bounds, complete metadata and import exclusion.
- Playlist caches need actual metadata/order/source/language invalidation;
  global LRU size increases and input debounce do not remove build work.
- Retiring search generations must share the scheduler and preserve explicit
  retry and selection. Independent review identified that timeout ends only the
  wrapper Future: three lanes are not proof of three actual native requests.
  Report wording now distinguishes scheduling lanes from underlying work and
  requires controlled timeout/concurrency cases before implementation.
- Prefetch network/parse deduplication and native lyric sharing already exist.
  Report only remaining copies/transport; preserve JSON key ordering.
- Harmony callbacks differ in floating-point accumulation and timing. They stay
  measurement candidates; do not recommend deleting a callback directly.
- Source-only audit introduces no accepted new implementation convention;
  existing spec already covers behavior/evidence boundaries, so no spec update.

## Independent review disposition

Critical: zero. Warning: zero. One informational wording refinement resolved:
the report consistently calls the existing search limit three scheduling lanes,
not a proof of a hard bound on underlying requests after timeout.

Reviewer rechecked findings 1/2/3/4/5/8 in depth and sampled 6/7. No duplicate
completed optimization, unsupported benefit promise, or missing behavior
precondition that changes the recommendations was found. Report is deliverable;
all concrete changes remain recommendations, not implemented optimizations.
