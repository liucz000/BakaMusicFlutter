# Local review

- Scope: frozen batch-selection identities in shared online collection and local playlist details; no gesture/layout/audio changes.
- Preserves source and numeric/string identity, duplicate first-match behavior, original local asset identity, inclusive range order and failed-removal retention.
- Index lifetime matches frozen selection lifetime; cleared on finish, hidden/changed owner, workspace retirement and successful local removal. Online partial removals rebuild the index from remaining tracks.
- Validation: 80 tests passed, one opt-in benchmark skipped, across seven suites covering real gestures, selection lifecycle, playback/menu actions, local detail routes and lazy track views. Separate benchmark run passed.
- Actual 1000-song CollectionPage instrumentation confirms single selection and select-all perform fewer than 100 ID reads rather than scanning all 1000 entries.
- Isolated median of seven host samples, 50 repeated count/endpoint queries: 1000 songs 34918 -> 13 us; 10000 songs 336598 -> 12 us. This excludes one-time O(n) index construction and does not measure device frame rate. One O(n) identity list/map lives only during selection.
- Analyzer passed with no errors/warnings (`--no-fatal-infos`); existing material import deprecation style remains. Diff whitespace check passed. External Claude review disabled; local review performed.
- Existing immutable selection/frozen identity spec covers this optimization; no public API/user documentation change.
