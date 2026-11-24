# DTS:X native source integration

Updated 2026-11-21. The `dts` quality is displayed as **空间音频 DTS:X**, immediately
below Dolby in the existing settings and quality menus. Provider keys remain
`dts`; the decoder validates the real MP4/udts configuration before publishing
a playback URL. Provider downgrades retain their actual quality. Undeclared
per-song DTS availability is not inferred from a platform capability list.

## 2026-11-21 delivery acceptance closure

The agreed Android delivery scope is accepted: supported native DTS playback,
bundled HPX models, and optional headphone spatial effects for ordinary music
and DTS. The user explicitly accepted code/theoretical validation where external
conditions are unavailable. Such checks close this delivery's conditional gates;
they are not reported as physical-device or acoustic certification. Historical
open-gate notes below describe their respective earlier builds.

| Acceptance area | Evidence and result |
| --- | --- |
| Playback, models and settings | Previously installed ARM64 release verifies ordinary stereo and six-channel DTS reaching Rust HPX, settings persistence, paused/playing position restoration, seek, background playback and end/repeat. All 40 model assets are bundled and hash pinned. |
| Unavailable/expired origins | Generated local-origin regressions reject HTTP 401, 403 and 503 during both preparation and reads through a published PCM session, within five-second test deadlines. Preparing a usable source afterward restores byte-exact reference PCM. Strong ETag changes, original-file identity and workspace/session revocation remain covered. This models denial/service failure, not a real provider's credential refresh or a physical network disconnection. |
| Focus, calls and route loss | Fifty Flutter regressions cover interruption/resume intent, user cancellation, route policy, mixing, loading and workspace/live-stream behavior. Code review confirms Android's noisy-route event pauses playback; Android focus handling uses the existing player/audio-session path. Bluetooth/headphone hardware and real incoming calls were unavailable: their event-driven behavior is accepted by code/theoretical review, without claiming actual call or Bluetooth listening evidence. |
| Failure and recovery controls | Source loading retains its 30-second deadline and controls their five-second deadline; epoch guards reject stale completion. Live streams retain bounded automatic retries. Ordinary tracks use an explicit play/reselection attempt after failure; universal automatic URL refresh or VOD reconnection is not promised. |
| Background and memory | A new 120.807-second DTS+HPX observation contains five PLAYING samples across end/repeat. Process PSS changes from 351334 to 333313 KiB (about 343.1 to 325.5 MiB), without a sustained increase in those samples. The separate 900.64-second/31-sample baseline below predates HPX. Neither is a codec-only memory measurement or a 15-minute HPX soak. |
| Unavailable long-run/power measurements | Accepted by theoretical review: PCM writes have a 1024-frame limit, worker/body queues are bounded, and backpressure suspends further source work when queues fill. PCM stays native without copying entire music files or passing PCM through Dart. At ten channels the adapter's input/output buffers total 56 KiB per active sink, excluding model/DSP state, decoder/index, AudioTrack and other process allocations. These properties limit queue growth; they do not establish wattage, thermal behavior, a 32 MiB codec ceiling or leak freedom. |

Current proxy validation: 63 release tests pass (43 library, five DTS PCM,
11 workspace and four streaming); one optional external-input case is ignored
in that command, with prior real six-/ten-channel source evidence recorded below.
The 50 Flutter tests and this acceptance update add no production-code changes.
The installed APK therefore remains the interior-reload fix build, SHA-256
`98e9cfbc48a80cba5cacc3fab2d0ef7e14ecddbe9d9ed19a6cbe7ddaf66b76a3`.

Hardware listening, real-call/Bluetooth qualification and instrumented power or
long-duration HPX profiling may be performed later; under the requested evidence
rule they no longer block this delivery. General DTS core/arbitrary profiles,
arbitrary object rendering, universal 500 ms cold seeking, and iOS/desktop HPX
integration remain outside this accepted Android scope.

## Sources and ownership

`scripts/sync-dtsx.py` imports core/container/stream sources from the private
`Zencok/baka-dtsx` commit
`5c16ecf606395cf36c1d3635cf8e6f775c76ccfe`. Reproduce with
`python scripts/sync-dtsx.py --upstream ../baka-dtsx --revision 5c16ecf`. The file/SHA-256 manifest is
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

Each Range owns an upstream `Playback` worker and a fresh decoder session. For an interior offset, the imported
stream restores complete native checkpoint history with sequential preroll;
it never treats a container sync flag as sufficient history. Byte-level slicing
handles partial float/sample frames and ranges crossing the WAV header.
Output is 48 kHz float32 with six channels for a matching 5.1 source or ten for
5.1.4. Selection validates both the udts speaker mask and channel count; other
layouts fail instead of being guessed or silently mixed. Buffers, RIFF size,
HTTP lengths and seek/range arithmetic use the actual 24/40-byte frame size and
68-byte WAVE_FORMAT_EXTENSIBLE header. No stereo compatibility source is attached.
The HTTP sink stages at most one chunk and sends it outside the worker publication
gate. The worker has two queued packets plus one reusable in-flight packet; the
HTTP body has two chunks. Media3 backpressure stops source reading once these
bounds fill. Receiver closure cancels the request; worker cancellation independently
interrupts pending remote reads, including while the receiver remains open.
An interrupted reader is not reopened under a weaker identity. New HTTP ranges
own new workers, preserving isolation across Media3 seek and source replacement.
Native output does not use the stereo-only certified reconstruction accelerator;
cold seeks may require decoding the full prefix.

The explicit WAVE mapping is `L R C LFE1 Ls Rs` -> `FL FR FC LFE SL SR`;
5.1.4 additionally maps `Lh Rh Lhr Rhr` -> `TFL TFR TBL TBR`. Masks are `0x60f`
and `0x2d60f`, with IEEE float subtype. This is a deliberate platform topology
approximation: DTS height angles are not identical to the top-speaker identities
in the DTS standard. Original DTS speaker names and the separate platform map
remain in `audioInfo`; the source adapter does not itself apply HPX. The shared
Android PCM sink can apply the optional headphone effect described below.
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
- The existing four-request semaphore bounds simultaneous decoding requests.
  Each request has a two-chunk channel; receiver closure cancels I/O and the
  codec token, including reconstruction. Each request also has one upstream
  decoder worker. Checkpoint and reconstruction buffers retain upstream bounds.
  These bounds do not establish a process-wide memory/power acceptance.
- Workspace admission, token expiry and response failure handling use the same
  session policy as other native proxy sources.
- Supported configuration remains UHD Profile 2, 48 kHz supported full mixes.
  No general DTS core, object rendering, arbitrary profiles or universal 500 ms
  seek guarantee is introduced.
- Shared Rust can be compiled for Apple, but no iOS playback/device acceptance
  is implied; see IOS_STATUS.md. Android build checks likewise do not establish
  hardware spatial rendering or actual provider-wide availability.

## 2026-11-21 DTS interior reload correction

The first HPX build exposed a source-load failure when rebuilding native DTS at
an interior position. A reload at 197.596 seconds timed out after the existing
30-second deadline; native logs only showed the opening PCM request. In contrast,
a direct seek to 123.904 seconds delivered its target PCM in 3033 ms. This
distinguished source preparation from successful indexed Range reconstruction.

Android native DTS now prepares its progressive WAV at zero while paused, then
requests the saved position after preparation has published its seek map. The
same source epoch/current-selection checks guard the deferred seek. Both stages
share the original source-load deadline; cancellation and timeout still stop the
attempt and cannot autoplay a late result. Other codecs and Apple behavior retain
their previous initial-position path. This sequencing also applies when changing
HPX settings or quality while preserving progress.

- Forty-two relevant Flutter tests pass. Added regressions cover prepare-before-
  seek ordering, paused restoration, superseded sources and a stalled deferred
  seek sharing the cancellable deadline. Targeted Dart analysis is clean.
- The new ARM64 split APK was installed on the same Android 17/API 37 device.
  Native DTS at 197.596 seconds now survives a headphone-profile change and
  restores that exact paused position; play then resumes. Changing a setting
  while playing at 246.307 seconds returns to PLAYING at 246.435 seconds in an
  8.879-second ADB sample. Both paths report actual six-channel HPX processing;
  the subsequent track end/repeat creates another fresh HPX session.
- Packaged native libraries are ARM64-only and match the stripped release Rust
  build. Current APK SHA-256:
  `98e9cfbc48a80cba5cacc3fab2d0ef7e14ecddbe9d9ed19a6cbe7ddaf66b76a3`.

These device observations close the reproduced interior-reload failure. They are
not acoustic latency measurements or a universal cold-seek bound. The delivery
closure above records the subsequent automated and theoretical acceptance of
source failure, focus/routes and memory/power behavior.

## 2026-11-21 HPX Android music integration

Headphone spatial audio is now optional shared playback functionality for ordinary
music and DTS, rather than a DTS-only proxy effect. The Android Media3 sink calls
Rust after decode; platform-decoded stereo and native multichannel PCM use the
same bounded renderer. Flutter owns controls only. Both settings pages place the
controls inside the existing playback card. The default is disabled.

The application bundles 40 committed model assets: 12 complete banks, 21 bound
selections, six correction profiles and the catalog. They are pinned to research
commit `82d40a945bfe825cd1810779dbc06f56c1ab19d3`, with exact file hashes in
`rust/crates/baka-ffi/src/hpx/MODELS.json`. Reproduce/verify with
`scripts/sync-hpx-models.py`; no SDK or media is bundled. Product labels describe
the controls without displaying internal model identifiers or provenance.

Supported rates are 44.1/48/96 kHz, with mono/stereo/5.1/7.1/5.1.4 inputs and
stereo float32 output. Unsupported rates/layouts bypass the effect. Four modes
apply to mono/stereo; multichannel uses its corresponding native bank. Headphone
correction supports in-ear, on-ear and over-ear profiles. Preferences are validated
and atomically saved in Rust before publication, restored before either startup
entry can load playback, and shared between workspaces. Changing a setting reloads
the current selection at its position and actual quality while retaining pause
intent. In-flight loads and retained online sessions in the local workspace use
the next sink configuration instead of issuing a new request across that boundary.

PCM writes borrow bounded direct buffers and consume at most 1024 frames per call.
The sink retains pending output across retries. The renderer compensates initial
latency and drains exactly the source duration. Seek/discontinuity/replacement
starts a fresh HPX history; this is not joint DTS+HPX checkpoint reconstruction.
Encoded passthrough/offload is disabled when the effect is enabled. Original local
source IO and the DTS worker reconstruction contract remain unchanged.

Validation for HPX commit `928bb7f`:

- Seven Rust release tests cover all banks, all stereo presets and correction
  profiles, fragment invariance, short-track duration, fresh DSP state, PCM
  normalization, invalid input and persistent/corrupt settings.
- Twelve Android plugin unit tests pass, including HPX partial output retries,
  EOS draining, flush/discontinuity and unsupported-format bypass.
- Thirty-nine relevant Flutter regressions pass, including serialized settings,
  failed saves and playback reload position/quality/paused/playing intent.
  Targeted Dart analysis finds no issues.
- DTS source and all 40 model-file integrity checks pass. Security scanner covers
  the new Java sink and Python import script with no findings; it does not cover
  Rust. JNI bounds/non-aliasing, handle ownership and local persistence were
  manually reviewed. No runtime PCM pointers are retained.
- ARM64 Rust release and split APK builds pass. ZIP verification confirms only
  arm64 native libraries; packaged Rust bytes match Gradle's stripped release.
  APK SHA-256: `e56261a111d4d694e001788bd2a91c1f916a2770627969d1a68e9f3bb63496c0`.
- The release APK was installed with `adb install -r`, retaining app data, on the
  connected Android 17/API 37 device. Ordinary 44.1 kHz stereo (Vorbis) and 48 kHz
  six-channel DTS both report actual Rust HPX PCM processing. DTS details show
  six source channels and two system channels, float32. Paused setting changes,
  play/pause, seeks, background playback and return were exercised. The saved
  enabled/front/over-ear configuration survives installation/process replacement.
  A complete DTS end/repeat also reconfigures a fresh six-channel HPX session.
  A 192 kHz Master source takes the original-output bypass as specified.
  These are runtime/transport observations, not acoustic headphone verification.

In that build, a provider-backed DTS reload retaining position 137.455 seconds did not
complete within the application load deadline. Reselecting another track and
returning to DTS near the beginning succeeds and reports real HPX processing in
that APK. It was also reproduced at 197.596 seconds during a headphone-profile
change. The preparation/seek sequencing correction and subsequent verification
are recorded above; arbitrary seek latency is still not certified.

At that build, Bluetooth/headphone listening, incoming-call focus, source failure
and memory/power acceptance were deferred. Their subsequent closure under the
user's automated/theoretical evidence rule is recorded above. iOS and desktop
sinks do not expose or apply this Android effect. See the module README for
detailed ownership and format boundaries.

## 2026-11-21 M4 worker baseline before HPX integration

The application uses the existing Media3/AudioTrack and audio_service controls.
Each DTS PCM request uses the pinned upstream worker; HPX was imported but not
activated in this baseline. First-PCM diagnostics (DtsWorker) report elapsed milliseconds,
reader bytes, original length, target sample and channels; no URL, key, path or
device identifier is recorded. Reader bytes include indexing and bounded
prefetch on that request. They measure HTTP PCM publication, not acoustic onset.

- Final proxy release checks: 43 unit, 5 DTS, 11 FLAC and 4 encoded-stream tests
  passed; two optional external-input cases skipped in the ordinary command.
- The real-source DTS case was then run for both native six-channel and ten-channel
  media. First, tail, unaligned middle and return-to-start match frozen PCM exactly.
- Twenty stops during an in-flight HTTP request pass the 250 ms shutdown bound,
  while the PCM receiver stays open. The large-source regression publishes PCM
  before downloading the complete source.
- Flutter playback/details/compatibility/loading/switch/local tests: 39 passed.
- Media3 Android unit validation: :just_audio:testDebugUnitTest passed.
- Clippy for the proxy library passes with one pre-existing Apple playlist warning.
- DTS source manifest verification passes. AC-4 sources are unchanged; its existing
  manifest check fails at src/decoder.rs. Relevant AC-4 proxy release tests pass.
  The unrelated 20,000-iteration AC-4 debug fuzz run was stopped before completion.
- Imported DTS all-feature module checks: 446 passed, 18 licensed-input tests ignored,
  with RUST_MIN_STACK=67108864. The default Windows debug test stack overflowed
  before retry. These host tests do not constitute an HPX app validation.
- ARM64 release APK was built, installed, and DTS app playback is now user-confirmed.
  A separate 900.64-second ADB baseline has 31 PLAYING samples. This establishes
  sampled playback state, not acoustic output, power or every control journey.

At that baseline, HPX model delivery/settings, headphones/Bluetooth, incoming-call focus, source
expiry/offline recovery, repeated device switches and 15-minute memory/power
acceptance remain separate M4/M5 work. No general 500 ms cold-seek promise is made.

## Historical validation (2026-11-13)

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

## 2026-11-24 BRIR profile loading allocation

The existing pinned source base and room-routing overlay are retained. A second
overlay from upstream `582a120` replaces only `hpx.rs` and its existing tests;
`UPSTREAM.json` records the commit and source checksums. BRIR byte parsing now
retains the validated coefficient vector rather than copying it through the
borrowed constructor. That constructor still copies caller-owned input.

At the maximum 10-channel, two-ear, 8,192-tap profile size, upstream's host
allocation harness measured two allocations / 1,310,720 requested coefficient
bytes before and one / 655,360 bytes after. Input bytes and later convolution
setup are outside this measurement. This saves one transient 640 KiB copy during
loading; it is not a steady-state decoder/device performance claim.

Upstream all-feature core tests passed 377 tests (19 optional/manual ignored),
including exact coefficient bits, convolution PCM bits and boundary rejection.
The application's imported core passed all eight `hpx::tests` with
`cargo test --locked -p baka-dtsx-core --all-features --lib hpx::tests` from
`rust/`, Rust 1.100.0 and a 64 MiB test-thread stack. The source sync verifier
and `cargo check --locked -p baka-ffi --target aarch64-linux-android` also pass,
using the configured NDK 29/API 24 CC/AR/linker environment. No model bytes or
codec support gates changed; no new APK or device validation was performed.

The upstream [source-2026.11.24 release](https://github.com/Zencok/baka-dtsx/releases/tag/source-2026.11.24)
publishes this optimization as a source snapshot. DTS Cargo packages remain
unpublished (`publish = false`); the application retains its validated source
base, routing/BRIR overlays and recorded file checksums. The release adds no
runtime source changes beyond the already integrated `582a120` fix.

During the AV3A 0.1.2 / AC-4 0.2.2 integration, the eight imported-core HPX
tests, source checksum verification and Android arm64 locked `baka-ffi` check
were rerun successfully. The runtime DTS source set and model bytes are unchanged.
