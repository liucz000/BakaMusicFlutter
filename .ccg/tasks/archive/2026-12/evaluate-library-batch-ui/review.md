# Review

Product proposal only. Read shared LibraryOverviewSections / LibraryPlaylistCard, online LibraryPage, CollectionView / CollectionPageFrame and local LocalPlaylistsPage. Existing online playlist long-press menu is deliberately superseded by direct selection per user feedback; single-item overflow remains. Existing song order editing is not confused with the requested Library playlist ordering.

Local review: recommend contextual list toolbar instead of extra bottom chrome; keep source-specific action meaning and read-only constraints. No claim of remote editing, file deletion, user-experiment results or inspected video. Prototype is illustrative, has no app persistence and does not establish device/UI parity. The unrelated unintended local Library alphabetic rail was fixed in separate commit 2e610d0.

Validation: collection_sort_test.dart + local_library_overview_test.dart baseline: 9 passed. After the independent overview fix, local_library_overview_test.dart + local_playlists_page_test.dart + collection_alphabetic_scope_test.dart: 59 passed. Prototype script syntax and mocked local event paths for selection, all, confirmation cancel/delete, sort cancel, and mode/page changes passed via node work/validate.cjs. Browser rendering not inspected. Shared theme and navigation code unchanged.

All four value-realization dimensions are addressed in proposal.md. Implementation decisions involving durable batch writes, sync membership exclusion and recovery remain explicitly open. External Claude calls skipped per machine-wide instruction. No public README or shared authoring convention change required.
