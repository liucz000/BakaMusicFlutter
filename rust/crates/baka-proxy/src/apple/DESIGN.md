# Design and trust boundaries

The owning registered plugin is supplied by baka-ffi, never chosen by descriptor
data. All source/key API calls retain that plugin generation and the original
workspace request guard. API keys do not enter audio HTTP requests. Template
JSON is size/base64/register validated before the pinned Temari Rust API.

Supported: one audio track, AAC, ALAC or supported 48 kHz E-AC-3/JOC, finite media playlists with byte-range
segments and optional explicit MAP, SAMPLE-AES streaming-keydelivery, key changes,
tfhd/trun/trex sample metadata, senc/PIFF subsamples, coherent tfdt timelines.
Master/live/discontinuous playlists, pattern skipping, unbounded boxes, multiple
audio tracks and incompatible sample descriptions fail explicitly. Up to sixteen
protected descriptions may share one clear audio configuration: each entry's
encryption scheme, IV size, codec and clear configuration is validated, then the
flat MP4 retains one description. Fragment/default indexes must remain within
the validated input table; different audio configurations are rejected.

All fragment/header/sample counts and byte ranges are bounded. Fragment reads
verify the indexed layout before decryption. Signed media failures 401/403/410
refresh once using the same plugin; replacement header/codec/length must match.
Refreshed media URLs may change, decoded structure may not. No disk cache or
full-track PCM file is created. Sessions expire under the existing proxy TTL.

ALAC reuses `local_alac::AlacReader::open_media`; arbitrary WAV ranges use its
existing seek/reset and packed PCM conversion. AAC and E-AC-3 stay encoded for
system playback. E-AC-3 attaches a lazy optional compatibility source; only its
first HTTP request validates dec3 against complete in-band access units and
opens the shared float PCM reader. Native profile limits therefore do not block
system decoding. Ordinary programmes preserve channel locations; supported JOC
programmes reconstruct 7.1.4 speaker feeds. Nonsequential ranges replay from the
beginning to preserve inherited metadata and overlap, so seek work grows with
the target time. No full-track PCM cache is created. Container edit lists must
use one rate-1 entry; a leading media priming interval is preserved and the edit
duration must match the remaining PCM to the nearest movie tick. Flattened
fragmented sources materialize zero-duration edits while preserving that offset.
Other timeline edits fail explicitly. Downloads
retain clear encoded MP4 with the original codec rather than generating PCM.
Workers and channels are bounded; dropped consumers cancel pending virtual reads.
Workspace revocation cancels bodies through existing admission guards. Removing
a plugin denies subsequent reads/callback publication via its generation lease.

The FFI provider checks the playback guard and plugin generation sequentially.
A workspace-bound plugin lease already acquires the transport policy mutex;
calling its publication method inside `WorkspaceRequestGuard::publish` would
recursively lock that mutex and freeze playback and other policy operations.
Network admission and callback-result publication still enforce revocation.
Regression coverage uses a workspace-bound slot, an external OS-thread watchdog,
and an actual plugin-to-proxy HTTP stream rather than only an unbound test slot.

Known limits: JOC reconstruction is profile-bounded and does not recover original
authored objects or establish proprietary renderer equivalence. Actual providers may expose
unsupported MP4/playlist variants. Template request failure at initial preparation
is reported, rather than repeatedly refreshing credentials. No real-provider or
device audio proof is implied by synthetic host tests. iOS is not validated here.

Source behavior reference: kunyin a76f2f353be1508bc92ac68654a27885709c0dbe,
FairplayMp4.kt, AppleHlsPlaylist.kt, AppleInitSegment.kt, AppleMoovBuilder.kt and
AppleTrackIndexer.kt. Copyright (c) 2026 ikunshare, MIT: KUNYIN_LICENSE.
Temari is vendored separately with its own license and pinned provenance.
