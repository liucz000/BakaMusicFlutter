# Android system artwork publication boundary

`MediaArtworkPublisher` owns workspace-admitted image fetching and private local
artifacts. The audio service prepares metadata on its existing serialized worker;
`SessionPlayer` and notification updates remain on the main thread. This document
describes the Android Media3 artwork adapter, not decoder or queue ownership.

## Threat model and decision

An application-private file is readable by this app but not necessarily by
SystemUI, lock-screen or external media controllers. Publishing its `file:` URI
does not transfer that access. Repeated metadata updates can make those clients
retry an inaccessible path. The adapter sends prepared image data rather than
loosening file permissions or granting access to an entire cache directory.

## Limits and lifetime

- Only the already-loaded artwork bitmap is encoded. The adapter does not fetch
  URLs, expand the workspace's network permissions or copy music files.
- The metadata worker scales thumbnails to at most 320 pixels per side and
  encodes JPEG at quality 85. Payloads over 128 KiB are not published.
- A service-owned LRU counts encoded bytes, retains at most 1 MiB and is cleared
  on destruction. Player publication only reads that cache; it does not encode.
- Cache keys and private paths stay inside the service. Media3 receives image
  bytes with the front-cover type. Missing private artwork is omitted rather
  than advertised through a URI the consumer cannot read.
- Existing non-file URI behavior is preserved. Artwork failure is optional and
  does not fail a playback metadata update. Existing media/rating/lyric metadata
  and the original source artwork remain intact.

## Verification and limits

The Android host regression decodes the actual encoded bytes, checks thumbnail
dimensions and size, exercises cached publication through a lyric-title update,
and verifies private-URI suppression and non-file URI compatibility. The complete
audio service test suite also covers system sessions, notification transport and
engine lifetime. This does not substitute for system UI checks on the affected
phone, or establish that artwork failures caused a playback stall or process exit.

## Remote triage, 2026-11-14

An Android 16 / Xiaomi phone running 0.4.6+2009 exposed repeated SystemUI
permission-denied reads of the app's private artwork file (66 in one recent
capture window). This confirms the publication defect. The retained exit records
on this phone instead identified task-swipe force stops; no OOM/ANR/crash was
established. Sampled playback advanced from 72 to 130 seconds with about 20
seconds buffered, and the user reported that playback was still normal.

All 35 audio service Android host tests pass, including actual native image
encoding/decoding and the private-URI regression. The Java security scanner
reports no findings across 14 files; the publication boundary and memory/thread
limits were also reviewed manually. The shared `D:/flutter` SDK builds the
release split APK, verified to contain only arm64 native libraries.

Remote ADB began resetting new requests before this test APK could be installed.
On-device artwork verification and reproduction of the original mid-song stall
remain pending. These host results do not close those device checks. Raw device
logs, identifiers, tunnel credentials and APKs are excluded from this commit.

The platform contract for compressed image data is documented in the
[Media3 metadata builder API](https://developer.android.com/reference/androidx/media3/common/MediaMetadata.Builder).
