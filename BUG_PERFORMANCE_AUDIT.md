# Bug and performance audit — 2026-11-28

This round reviewed persistence, backup/restore, plugin upgrades, playback queues, downloads, preferences and their UI integration. It includes full project Flutter regression and local cross-review; it does not establish that every possible bug has been eliminated. External Claude was not invoked.

## Fixed

- V2 plugin execution still used the old application identity/storage model in favorites, recent playback, statistics, playlist members, queue overrides and downloads. Current snapshots now use `providerId/kind/typed id`; collections use a separate owner. See [the storage contract](CANONICAL_STORAGE.md).
- Old backup source aliases could pass parsing but fail current restore planning. V1–V4 conversion normalizes modeled source roots while preserving opaque metadata; V5 rejects old aliases and conflicting identities.
- Upgrade handling confused remote imported metadata with local playlist ownership. Genuine schema6 fixtures now preserve both, including import sources.
- Library upgrades depended on SQLite column-rename support absent from older supported Android systems. Transactional table rebuild retains rows, indexes, triggers, literal defaults and sequence high water.
- Explicit current sort defaults could fall back to old custom order. Numeric integral IDs could also create different collection preference keys. Current precedence and typed normalization now have regression coverage.
- External backup confirmations allowed overlapping manual operations; arrivals during busy work could be stranded, and disposal could lose the tail of a drained batch. Shared exclusion, resumption and complete requeue now have real Settings widget tests.
- Some regression tests assumed old transport shapes, retired tooltip labels or completion after a fixed 100 ms. Fixtures now validate current contracts or explicit legacy readers; favorite tests wait for actual persistence completion.

## Measured optimization

Identity extraction no longer clones complete provider metadata. The paired Windows debug benchmark compares equal output vectors and alternates implementations over seven samples: 50,000 identities decreased from 142.408 to 49.828 ms. This is a local CPU measurement, not a device startup/frame/memory/power result.

## Remaining work

- Profile artwork fallback queries across many playlists and peak memory/UI responsiveness during large backup encode/decode. No unmeasured benefit is claimed.
- Reproduce analogous external-plugin inbox concurrency/disposal behavior before changing plugin admission.
- Verify physical-device upgrades on older Android systems and iOS linking/XCTest/playback; the host suites and built Android exports are separate evidence.
- Existing analyzer informational lints and Rust file-size warnings remain. The skill scanners have limited Dart/Rust coverage; their empty security findings are not evidence of a complete security audit.

Exact final host results and commit references are retained in the archived CCG task records for `migrate-canonical-provider-storage` and `project-bug-performance-audit`.
