# HPX model package

A bounded native Rust loader and authoring API for caller-owned component models.
V1 prepares 48 kHz native 6/10-channel Headphone Default. V2 prepares full stereo
preset banks and native Default at 44.1/48/96 kHz, with 2/6/8/10 channels.
It does not include
vendor coefficients, a bundled catalog, license grants or a product selection UI.

## Usage

```rust,ignore
use baka_dtsx_core::hpx::{package::Package, session::HeadphoneSession};
let package = Package::read(std::fs::File::open(path)?)?;
let metadata = package.metadata(); // stable ID, display title, declared source
let session = HeadphoneSession::with_spatial(max_packet_bytes, package.processor())?;
```

`from_bytes` validates a bounded byte slice. `read` reads the declared extent and
one trailing-byte check, capped at 1 MiB for V1 or 16 MiB for V2. `encode` writes V1;
`encode_spatial` writes V2. Both validate before returning bytes.
Every `processor()` call returns independent fresh DSP history. Loading prepares
models and can allocate; do it outside the audio callback. Source-bound sessions
and control journals retain their existing seek/reset contracts.

## Wire format

### V1

All words are little endian. Header: `BHPXPK01`, total byte length, rate (48000),
channels (6/10), section count (5..10), UTF-8 byte lengths for ID/title/attribution,
and a zero reserved word (40 bytes total). Metadata follows the header, then
sections, each with u32 kind/u32 payload length and payload. Exact extent required.
IDs allow ASCII letters/digits/dot/underscore/hyphen, at most 64 bytes. Title and
attribution are at most 128/1024 bytes. Empty, invalid UTF-8, control characters,
and leading/trailing whitespace are rejected. Metadata is caller-declared.

| ID | Component | Required |
|---|---|---|
| 1 | Room profile | yes |
| 2 | 12 Q30 room words | yes |
| 3 | AEQ profile | yes |
| 4 | MBHL profile | yes |
| 5 | Loudness profile | yes |
| 6 | Device profile | paired with 7 |
| 7 | Six Q30 device words | paired with 6 |
| 8 | Peak profile | optional |
| 9 | GEQ profile | optional |
| 10 | Signed i32 balance | optional |

Sections must have strictly increasing IDs. Duplicate/unknown IDs, missing
required sections, mismatched rates/layouts, incomplete device pairs and malformed
components are rejected. Component formats keep their existing version checks.

### V2

`BHPXPK02` retains the 40-byte header/metadata/TLV framing. Rate is explicitly
44100, 48000 or 96000; channels are 2, 6, 8 or 10. Sections 1..4 are forbidden:
the complete bank owns room/control/AEQ/MBHL data. LC (5) and bank (12) are required.
Device (6/7), peak (8), GEQ (9) and balance (10) retain V1 component validation.
Stereo requires MF upmix (11) and exactly four ordered presets; native layouts
require one Default preset and forbid upmix. 96 kHz requires sampling (13): stereo
BHPXMR01 with automatic high-band compensation, native BHPXRS01 independent
conversion. Other rates forbid it. Room/device/AEQ/LC/GEQ/MF use min(rate,48000);
MBHL/peak use the full output rate. LC targets are already internal low-band
targets; loading does not subtract 96 kHz headroom again.

Bank payload: `BHPXSB01`, u32 room count (1..16), preset count (1 or 4), reserved
IR capacity (2..8192 frames), then length-prefixed room profiles. Each ordered
preset has u32 room index, 12 Q30 room words, length-prefixed AEQ and MBHL profiles.
Exact extent is required. Shared indices identify the same room and retain its
history; distinct indices identify different models even for equal coefficients.
Every model is checked for rate, routing and capacity, and every preset is
validated before playback. `encode_bank` creates this payload from caller
components; `encode_spatial` validates the contextual whole package.

`processor_for(mode)` returns a fresh chain already at that mode with unity gain.
Runtime `select` still uses the normal fade. Unsupported modes fail without
modifying the package or other returned chains. Loading/preparing can allocate.

## Command examples

```text
cargo run --release -p baka-dtsx-cli --example pack_hpx -- PROFILES NEW.hpx ID TITLE ATTRIBUTION 6
cargo run --release -p baka-dtsx-cli --example decode_hpx -- INPUT.mp4 NEW.hpx OUTPUT.f32 6 --package --verify-seeks
```

Without --spatial, the authoring example accepts room.profile/room.q30/eq.profile/mbhl.profile/
loudness.profile plus optional device.profile/device.q30/peak.profile/geq.profile/
balance.i32. It rejects limiter/upmix/ILDetect files rather than silently dropping
those topologies. Both commands refuse to overwrite output. The directory-based
research decode command remains available without `--package`.

For V2, add `--spatial RATE` to pack_hpx. Supply loudness.profile and an
encode_bank-generated spatial-bank.profile, optional device/peak/GEQ/balance
files, stereo upmix.profile, and 96 kHz sampling96.profile. Loose room/room.q30/
AEQ/MBHL files and ILDetect/limiter topologies are rejected rather than ignored.
The compressed MP4 example remains limited to its proven 48 kHz native 6/10 source
scope. Other rates/presets use the PCM processor/SpatialRenderer API:

```rust,ignore
let processor = package.processor_for(SpatialMode::Front)?;
let renderer = SpatialRenderer::new(processor);
```


## Caller-owned catalog

`catalog::Catalog` registers at most 32 validated packages. A positive u32 model
revision is supplied by the caller, independently of the V1/V2 wire version.
One ID/revision may have several exact rate/layout variants; duplicate keys fail
without replacing an entry. Registration order does not determine the latest
revision. All registered revisions remain available for explicit rollback.

```rust,ignore
use baka_dtsx_core::hpx::package::catalog::{Catalog, Version};
let mut catalog = Catalog::default();
catalog.insert(3, package)?;
let entry = catalog.select("my-model", Version::Pinned(3), rate, layout)?;
let processor = entry.package().processor_for(mode)?;
```

`Latest` first chooses the highest revision for the exact case-sensitive ID, then
requires the requested rate/layout. If that revision lacks the requested topology,
selection fails; it never silently chooses an older revision, resamples, or changes
layout. Use `Pinned(revision)` for a deliberate rollback. Preparing an unsupported
mode still fails through the package API. Entries expose immutable package
templates; every prepared processor has independent history. Keep registration
and preparation outside the audio callback. Revision values are declarations,
not authenticated update metadata. Applications must persist their chosen ID,
revision and topology and establish trusted source/integrity separately.

```text
cargo run --release -p baka-dtsx-cli --example select_hpx -- my-model latest 48000 6 Default 1 OLD.hpx 3 NEW.hpx
```

This example registers explicit caller paths, resolves a model and
prepares its initial mode before printing metadata. It caps the number of input
packages, uses bounded package reads, rejects duplicate registration, and does not
interpret metadata as paths. It provides a native selection entry, not a product
settings UI or a player. No catalog manifest or automatic file discovery is used.

## Persisted choice and restore

`selection::Selection::from_entry(entry, mode)` freezes a resolved catalog entry
to its positive exact revision, including when it was selected as Latest. It
validates the requested initial mode before returning a persistable choice.
`encode` / `from_bytes` / `read` preserve ID, revision, rate, layout, mode and the
SHA-256 of the exact validated package bytes (including metadata).
`prepare(&catalog)` resolves the stored exact revision/topology and returns fresh
independent history. Missing models, changed bytes and incompatible choices fail; there is no
automatic reset to defaults or switch to a newer model. Existing processors and
the catalog are untouched. Preparation allocates outside the audio callback.

New BHPXSL02 records are at most 128 bytes: magic (8), six u32le words (positive
revision, rate, channels, mode, ID byte length, zero reserved), a 32-byte SHA-256,
then the same
1..64-byte ASCII ID allowed in packages. Exact extent is required. Rates are
44100/48000/96000, channels 2/6/8/10, modes 0..3 (Default/Front/Wide/Upmix);
native layouts permit Default only. Unknown versions, malformed UTF-8/IDs,
reserved values, truncation and trailing bytes reject. `read` consumes at most
129 bytes even for an endless reader. I/O errors propagate. No paths or coefficients
are stored. Package::sha256 is computed from the same bounded buffer used for
validation, avoiding a separate file-hash/read race. Equal IDs/revisions with
changed coefficients or metadata cannot restore a saved bound choice.
This is content equality, not source authentication: a party able to replace both
record and model can supply a matching hash. The caller must establish trusted
origin, protect the saved record and own persistence/update policy.

Legacy BHPXSL01 records (same header, no digest, at most 96 bytes) remain readable
and re-encode unchanged, but `prepare` refuses them. `bind_legacy(&catalog)` is an
explicit migration after the caller confirms the intended package; it returns a
new bound choice, leaving the old choice untouched. It cannot overwrite an
already-bound digest. There is no automatic migration or downgrade bypass.
For the CLI, explicitly select the intended package again and save to a new file;
decode_hpx rejects legacy unbound records before creating output.

```text
cargo run --release -p baka-dtsx-cli --example select_hpx -- my-model latest 48000 6 Default 3 NEW.hpx --save NEW.selection
cargo run --release -p baka-dtsx-cli --example decode_hpx -- INPUT.mp4 NEW.hpx OUTPUT.f32 6 --package --selection NEW.selection 3 --verify-seeks
```

`--save` creates a new record only after complete selection/mode validation, syncs
its bytes, refuses overwrite, and removes partial output on write failure.
`decode_hpx --selection` requires `--package` and an explicit caller-declared
package revision. It restores the choice through a catalog before creating PCM
output. The existing 48 kHz native 6/10 compressed source limits remain. This
connects persisted selection to native decode/seek, without adding product settings,
automatic file discovery, authenticated updates or real-time audio playback.

## Validation and scope

Tests cover malformed framing/metadata/section extents, cross-component rates,
missing routes, device pairing, bounded reads and independent prepared chains.
Private SDK captures remain outside the repository. Formal distributable model
sources, authenticated persistent catalog delivery, product settings and actual
playback remain separate work. Package evidence reuses frozen captures, not a
fresh SDK capture. Catalog tests cover revision ordering, explicit rollback,
exact topology, rejected replacement/capacity, and independent prepared history.
Selection tests cover pinned restore after a newer revision appears, all stereo
rates/modes, malformed records, bounded reads/I/O errors and rejection history.
Binding tests cover coefficient/metadata changes under an unchanged ID/revision,
corrupted digests, explicit legacy migration and rejection without history changes.
The pinned pure Rust hash implementation is [RustCrypto sha2 0.10.9](https://docs.rs/sha2/0.10.9/sha2/),
with default features disabled and no optional assembly dependency enabled.
