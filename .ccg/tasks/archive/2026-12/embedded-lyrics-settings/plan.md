# Scope

Implement the accepted design in archive/2026-12/embedded-lyrics-settings-design/requirements.md. No external Claude calls. Local analysis/review and tests required.

# Ownership

- Native worker: Rust configurable export, native entry routing and Rust tests. Preserve legacy default export and independent sidecar serialization.
- UI worker: new embedded lyric settings page, existing settings entry, UI tests and localization strings. Use shared cards and AdaptivePageRoute.
- Lead: Dart options model, Rust bridge, download snapshots/persistence/migration, integration tests and final validation/review/commit.

# Contract

EmbeddedLyricOptions holds ordered selected parts (original, translation, romanization), independent wordByWord and romanizationWordByWord booleans. Null options represent legacy output. Fresh installs use original+translation with both booleans false. Existing preferences and queued jobs without this field retain legacy output. Explicit user configuration replaces the legacy sentinel. Every newly enqueued task snapshots these options. Sidecar always uses existing downloadLrc.

# Verification

Rust tests cover content subsets/orders, independent timing and missing content. Dart tests cover preferences, task snapshots and separate embedded/sidecar output. Widget tests cover selection/sorting/dependencies/save/preview. Run analyzer, relevant Flutter tests and three required navigation regression suites; native host build for FFI tests as needed. Review full diff, archive task and atomic commit without pushing.
