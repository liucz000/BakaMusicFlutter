# Design and trust boundaries

The owning registered plugin is supplied by baka-ffi, never chosen by descriptor
data. All source/key API calls retain that plugin generation and the original
workspace request guard. API keys do not enter audio HTTP requests. Template
JSON is size/base64/register validated before the pinned Temari Rust API.

Supported: one audio track, AAC or ALAC, finite media playlists with byte-range
segments and optional explicit MAP, SAMPLE-AES streaming-keydelivery, key changes,
tfhd/trun/trex sample metadata, senc/PIFF subsamples, coherent tfdt timelines.
Master/live/discontinuous playlists, pattern skipping, unbounded boxes, multiple
audio tracks and unsupported sample descriptions fail explicitly.

All fragment/header/sample counts and byte ranges are bounded. Fragment reads
verify the indexed layout before decryption. Signed media failures 401/403/410
refresh once using the same plugin; replacement header/codec/length must match.
Refreshed media URLs may change, decoded structure may not. No disk cache or
full-track PCM file is created. Sessions expire under the existing proxy TTL.

ALAC reuses `local_alac::AlacReader::open_media`; arbitrary WAV ranges use its
existing seek/reset and packed PCM conversion. AAC stays encoded for Media3.
Workers and channels are bounded; dropped consumers cancel pending virtual reads.
Workspace revocation cancels bodies through existing admission guards. Removing
a plugin denies subsequent reads/callback publication via its generation lease.

Known limits: no Apple downloads yet; no Atmos. Actual providers may expose
unsupported MP4/playlist variants. Template request failure at initial preparation
is reported, rather than repeatedly refreshing credentials. No real-provider or
device audio proof is implied by synthetic host tests. iOS is not validated here.

Source behavior reference: kunyin a76f2f353be1508bc92ac68654a27885709c0dbe,
FairplayMp4.kt, AppleHlsPlaylist.kt, AppleInitSegment.kt, AppleMoovBuilder.kt and
AppleTrackIndexer.kt. Copyright (c) 2026 ikunshare, MIT: KUNYIN_LICENSE.
Temari is vendored separately with its own license and pinned provenance.
