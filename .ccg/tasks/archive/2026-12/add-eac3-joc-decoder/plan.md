# Native E-AC-3 / JOC integration plan

## Objective
Preserve system-first playback for Apple ec-3 byte-range SAMPLE-AES and generic E-AC-3 MP4; provide lazy native Rust fallback, support ordinary E-AC-3 and supported JOC object reconstruction, and keep ownership/cancellation/ranges/seek coherent with the existing player. Preserve upstream scope limitations. No new provenance labels in listener UI. Existing uncommitted changes belong to other work and must not be reverted or committed.

## Research decision
Prefer OpenJOC at pinned upstream a4ed13b8f48d7350bb100d1903f895944d4f862f (0.21.0, Apache-2.0). It exposes native base E-AC-3 decoding and a separate JOC-only session. oadec is a relevant GPL-3.0 alternative with strong claimed corpus evidence but a less direct embedding interface. E-AC-3 uses JOC; A-JOC is an AC-4 tool. Keep ordinary/JOC branches explicit and never silently discard unsupported object data.

## Ownership / layers
1. Decoder worker: only new rust/crates/baka-eac3/**. Bounded AU ingestion, base/JOC dispatch, float PCM + precise channel order, reset/flush/latency, dec3 semantic validation, meaningful fixture tests and module README/DESIGN.
2. Proxy worker: new rust/crates/baka-proxy/src/eac3/** and eac3.rs; Rust float PCM reader over seekable decrypted MP4 using shared decoder. Tests for ranges, seek, startup/EOF and corruption. Wait for agreed core interface.
3. Lead: Cargo workspace/dependencies/lock; Apple MP4 admission/session wiring, codec presentation, copyright attribution, integration/regression tests and device proof. Only stage own hunks in any pre-existing dirty file.

## Acceptance
- Immutable upstream pin and license notices retained; native Android arm64 build works.
- Ordinary E-AC-3 and JOC source produce finite, non-silent PCM with correct timing and stable layout; compare ordinary decoder output against an independent generated reference.
- Apple ec-3/dec3 accepted only after bounded validation; AAC/ALAC unchanged; invalid encryption/config rejected.
- Actual player path retains encoded ec-3 for system decoding and offers Rust PCM only on format failure; native probing is lazy and cannot block the primary. Downloads retain encoded MP4.
- Validate overlap/preroll, complete access-unit grouping, decoder reset, cancellation and arbitrary byte ranges.
- Existing Apple tests and relevant proxy tests pass. Device verification and host-only tests are reported separately. Do not mark JOC complete from metadata inspection alone.

## Exclusions
No unrelated worktree changes, no external Claude, no iOS-specific implementation, no decoder provenance in ordinary UI. No claims of original authored Atmos-object recovery or proprietary-renderer equivalence.
