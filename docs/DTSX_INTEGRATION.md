# DTS:X native source integration

Updated 2026-11-13. The `dts` quality is displayed as **空间音频 DTS:X**, immediately
below Dolby in the existing settings and quality menus. Provider keys remain
`dts`; the decoder validates the real MP4/udts configuration before publishing
a playback URL. Provider downgrades retain their actual quality. Undeclared
per-song DTS availability is not inferred from a platform capability list.

## Sources and ownership

`scripts/sync-dtsx.py` imports core/container/stream sources from the private
`Zencok/baka-dtsx` multichannel commit
`3602c9c217d06a5c86048c8680957537376c0da7`, with only the two LFE source/test
files from fix `985fdad33a5f33fbc9ec63840271baf5d43c57e9`. Newer HPX/object work
and the upstream working tree are excluded. Reproduce with
`python scripts/sync-dtsx.py --upstream ../baka-dtsx --revision 3602c9c --fix 985fdad`. The file/SHA-256 manifest is
`rust/crates/baka-dtsx-core/UPSTREAM.json`; `--check` rejects drift across all
three crates. Application Cargo manifests are separate from the imported files.
No SDK, oracle, research reports, native decoder binaries or media are imported.

The app-owned adapter is `baka-proxy/src/dtsx.rs`. Playback resolution decrypts
an eligible source through the existing pipeline, then explicitly prepares DTS
when the resolved quality is `dts`. The adapter indexes the original seekable
MP4, maps presentation edits, and exposes a virtual float WAV through the same
native loopback server used by the existing PCM adapters. PCM never crosses Dart
and no music/PCM file is copied into application storage. Downloads retain the
original source and do not call this playback adapter.

Each Range owns a fresh decoder session. For an interior offset, the imported
stream restores complete native checkpoint history with sequential preroll;
it never treats a container sync flag as sufficient history. Byte-level slicing
handles partial float/sample frames and ranges crossing the WAV header.
Output is 48 kHz float32 with six channels for a matching 5.1 source or ten for
5.1.4. Selection validates both the udts speaker mask and channel count; other
layouts fail instead of being guessed or silently mixed. Buffers, RIFF size,
HTTP lengths and seek/range arithmetic use the actual 24/40-byte frame size and
68-byte WAVE_FORMAT_EXTENSIBLE header. No stereo compatibility source is attached.
Native output does not use the stereo-only certified reconstruction accelerator;
cold seeks may require decoding the full prefix.

The explicit WAVE mapping is `L R C LFE1 Ls Rs` -> `FL FR FC LFE SL SR`;
5.1.4 additionally maps `Lh Rh Lhr Rhr` -> `TFL TFR TBL TBR`. Masks are `0x60f`
and `0x2d60f`, with IEEE float subtype. This is a deliberate platform topology
approximation: DTS height angles are not identical to the top-speaker identities
in the DTS standard. Original DTS speaker names and the separate platform map
remain in `audioInfo`; the adapter neither renders objects nor enables HPX.
The WAVE bit order follows [Microsoft's format contract](https://learn.microsoft.com/en-us/windows/win32/api/mmreg/ns-mmreg-waveformatextensible).

Media3 1.11.1 parses the float subtype and maps the WAVE mask into
`Format.channelMask`, which `Util.getAudioTrackChannelConfig(Format)` honors.
The current ten-channel default is 5.1.4 with back surrounds; the explicit mask
selects side surrounds for DTS Ls/Rs instead. Older platform support may differ. The
shared WAV fixtures test the actual extractor and its mask/encoding/sample preservation.
An AudioTrack receiving the configured channels remains separate from physical
speaker placement, platform spatialization or listening verification. See
[Android channel masks](https://developer.android.com/reference/android/media/AudioFormat).
`outputVerified` remains false; systems may mix for their actual output route.

## Boundaries

- HTTP requires Range support and a strong ETag. Subsequent requests use
  If-Match and verify ETag and length. A source lacking a reliable identity fails
  this attempt and follows the existing quality fallback policy. Existing
  encrypted loopback sources without strong identity are not silently exempted.
- File access uses original-IO scope leases and direct reads; size/mtime changes
  since indexing reject later PCM requests. These checks do not establish
  immutability against an external writer that preserves both values.
- The existing four-worker semaphore bounds simultaneous decoding requests.
  Each request has a two-chunk channel; receiver closure cancels I/O and the
  codec token, including reconstruction. Checkpoint and reconstruction buffers
  retain upstream bounds. Per-request reconstruction can use up to eight scoped
  threads; these bounds do not establish a process-wide memory/power acceptance.
- Workspace admission, token expiry and response failure handling use the same
  session policy as other native proxy sources.
- Supported configuration remains UHD Profile 2, 48 kHz supported full mixes.
  No general DTS core, object rendering, arbitrary profiles or universal 500 ms
  seek guarantee is introduced.
- Shared Rust can be compiled for Apple, but no iOS playback/device acceptance
  is implied; see IOS_STATUS.md. Android build checks likewise do not establish
  hardware spatial rendering or actual provider-wide availability.

## Validation

Real source tests use local input paths supplied through `DTS_MP4` and `DTS_PCM`;
these inputs are never committed. The ordinary test suite uses generated silent
fixtures and a local Range origin, with no provider credentials.

- Upstream import checks: both DTS and AC-4 pass; the AC-4 source is unchanged.
- Imported core/container/stream: 201 release tests with all features pass.
- `cargo test -p baka-proxy --release --locked --test dtsx_pcm -- --include-ignored`:
  four pass with the two local input environment variables supplied. Real-source
  ranges cover first PCM, far tail, an unaligned middle offset and return to start,
  each compared byte-for-byte with frozen PCM. These are host results.
- Existing proxy unit tests: 19 pass. FLAC PCM: ten pass, one optional external
  sample test ignored. Workspace streaming: eleven pass. Native playback FFI
  integration: seventeen pass. Quality metadata: three pass.
- Flutter quality preference, playback details, compatibility and Android audio
  dependency tests: 29 pass. Targeted Flutter analyze finds no issues.
- Library clippy (`--lib --no-deps`) passes with existing warnings. Strict
  all-target clippy is not green: pre-existing Rust 1.99 warnings and the existing
  unchecked socket read in `baka-ffi/src/playback_tests.rs:487` remain. Imported
  decoder sources are kept byte-identical instead of changed for newer lints.
- Structural/quality/change scanners pass with four pre-existing file-length
  warnings in proxy files/tests. The import Python script scan covers one file
  with no findings; the scanner has no Rust security coverage. Source bounds,
  credentials, entity checks and cancellation were reviewed separately.
- Rust ARM64 release library and Flutter ARM64 split release APK build pass.
  ZIP verification finds only `arm64-v8a` native libraries and the DTS decoder
  identifier in the packaged Rust library. No APK/native binaries are committed.

The current APK is `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
No device installation/listening, hardware spatial output, live-provider HTTPS,
power or long-duration memory acceptance was performed in this task. The local
build inputs contain the shared Flutter SDK and NDK 29.0.14206865/API 24 with the
project's pinned Rust 1.99.0 toolchain. These host/build results do not close the
separate iOS/Android device gates.

## 2026-11-12 encrypted source preparation fix

Device diagnostics showed QQ obtaining a DTM3 .mmp4 source, then failing prepareSource and falling back to FLAC. The owned QMC/CENC plaintext endpoint has no ETag; requiring the external HTTP entity validator rejected it before DTS indexing. A generated encrypted QMC MP4 reproduced the exact `DTS source requires a strong ETag` failure before the fix.

Only registered, live QMC/CENC sessions on this proxy's own port may use native session ownership instead. The PCM entry retains its parent against TTL/eviction; length checks and chained workspace policy remain enforced. External/no-ETag loopback URLs still fail. Regression covers encrypted source resolution, PCM ranges/seeks and revocation of both layers. Validation: 19 streaming/workspace/DTS regressions passed, plus the optional real-source PCM comparison (20 total). ARM64 Rust release build, clippy (one existing relay warning), APK build and arm64-only packaging checks passed. APK installed with adb install -r on the connected Android 17 device, retaining data. Ordinary playback was visible, but DTS device playback was not established. Commit: 0c8c9c6. APK SHA256: e1f2482a0196672a2307f08dcb6a760c4a381b7ed0883ec764037f1c33d3b68e.


## 2026-11-13 native multichannel integration validation

- Imported core/container/stream all-feature release tests: 225 passed.
- Proxy release unit tests: 20 passed; DTS PCM: 4 passed and the external-input
  test skipped by default; workspace streaming: 11 passed.
- The optional native real-source test was run separately for both a six-channel
  and a ten-channel input using the upstream LFE-corrected frozen PCM. First,
  tail, unaligned middle and return-to-start ranges match byte-for-byte. Both pass.
  No media or reference PCM is checked in.
- Flutter playback details, compatibility and Android dependency regressions:
  26 passed. The details test separately covers source/intermediate 6/10 channels
  while system output reports 2. Targeted Flutter analyze: no issues.
- `:just_audio:testDebugUnitTest`: passed, including the real Media3 WAV extractor
  under Robolectric/API 35; subtype, explicit mask, channels and PCM bytes match.
- DTS and unchanged AC-4 import verification pass. Diff whitespace check passes.
- ARM64 Rust/APK build validation in progress.

No device listening or iOS output acceptance has been performed for this change.
The height mapping is a platform topology approximation. Native cold seeks use
sequential preroll rather than the stereo-certified accelerator; actual seek
latency, physical placement and spatialization remain device acceptance gates.
