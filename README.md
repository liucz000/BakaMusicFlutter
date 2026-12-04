<div align="center">

<img src="assets/branding/logo.png" alt="BakaMusic logo" width="112" />

# BakaMusic

Online discovery supports plugin-owned daily picks. QQ plugin 1.3.0 obtains a user ID from LyraMesh `/connect` (original domain or `https://qm.xww.ccwu.cc/connect`). The client contains no provider-specific API, fixed track count or timezone rules. See [the daily recommendations contract](docs/plugin-daily-recommendations.md).

### Your library. Your lyrics. Your listening space.

The new **Live PV** player style turns synchronized lyrics into animated
landscape compositions while keeping word timings and the current playback
session. Choose it in Player appearance. [Coverage and lyric strategy](docs/REALTIME_PV.md).

Lyric search defaults to `artist - title`, preserving spaces in both fields.
Plugins declaring lyric search may accept `search(query, page, 'lyric', context)`;
the optional context contains `title`, `artist`, and known `durationMs` in milliseconds.
Only same-platform searches include `musicItem` with `id`, `hash`, `kg_song_id`
and `album_audio_id`. Cross-platform searches receive text and duration only;
legacy music-search providers retain their three-argument contract.

A music player built with Flutter and Rust, bringing local collections,
expressive lyrics and optional plugin-powered discovery into one experience.

**English** · [简体中文](README.zh-CN.md)

[Releases](https://github.com/Zencok/BakaMusicFlutter/releases) ·
[Report a bug](https://github.com/Zencok/BakaMusicFlutter/issues) ·
[Build from source](#build-from-source) · [License](#license)

![Flutter](https://img.shields.io/badge/Flutter-3.50.1-02569B?logo=flutter&logoColor=white)
![Rust](https://img.shields.io/badge/Rust-1.100.0-000000?logo=rust&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)
![License](https://img.shields.io/badge/license-source--available-6B7280)

</div>

---

BakaMusic pairs a Flutter listening interface with a native Rust core for
library indexing, plugin execution, lyric processing and downloads. Start with
the music on your device, organize a collection, and settle into a player with
word-synced lyrics and a look of your own.

This repository is **source-available**, with viewing and learning permissions
for project-owned code. It is not published under an open-source license.
Third-party components retain their own licenses; see [License](#license).

## Contents

- [Highlights](#highlights)
- [Platform status](#platform-status)
- [Get started](#get-started)
- [Build from source](#build-from-source)
- [Project structure](#project-structure)
- [Feedback and contributions](#feedback-and-contributions)
- [Acknowledgements](#acknowledgements)
- [License](#license)

## Highlights

### A home for your music

- Browse local songs, albums, artists and folders, with artwork and A–Z navigation.
- Keep favorites, playlists, listening history and statistics together in Library.
- Use the management icon beside My playlists to reorder or batch-delete playlists. Long-press a song to enter selection mode with that song selected, or long-press the Songs heading to start without a selection. Tap cards to toggle selection, or swipe left on both ends of a range: an unselected start selects the range, and a selected start clears it; removing entries keeps the original music files.
- Play original local files directly on Android, without importing audio copies
  into app storage. Source files and access permissions must remain available.
- In a local song's menu, **Remove from list** keeps the original file. In a
  playlist or favorites, it removes only that membership; in the song browser,
  it removes the song from the local library and subsequent scans. Remove and
  add its source again to include it. **Delete local file** asks for
  confirmation before deleting the original, with system approval when required.
- Use the same collection views and player across local and online workspaces,
  with separate saved queue drafts.

### Lyrics that follow the music

- Word-synced highlighting, translations, romanization and duet/background-vocal
  layouts, depending on the lyric source.
- Native parsing and decryption for supported lyric formats, including LRC,
  QRC, YRC and TTML compatibility paths.
- Cover/lyrics paging, portrait and landscape player layouts, and Android
  floating lyrics with the required overlay permission.

### Make listening feel personal

- Light and dark themes, configurable wallpaper, and custom in-app branding.
- Settings → Appearance → Display layout offers Auto, Standard and Car. Car
  enlarges the interface and groups side navigation in landscape; Standard
  restores the original sizing.
- Choose or turn off music visualization in Player appearance. Keep the decorative
  perspective wave, or choose an Android audio-reactive spectrum with adjustable
  height and opacity, with optional blur. Colors softly follow the artwork; the
  artwork spectrum uses gentle white highlights. Slider adjustments apply on
  release. Audio-reactive styles require audio permission.
- Playback quality preferences, queue controls, sleep timer and background
  playback with system media controls.
- Open Audio effects from the player or its song menu for playback speed.
  Android also offers parametric EQ, headphone presets, room/reverb effects,
  compression and loudness balance, with AutoEQ text and JSON preset exchange.
  The system equalizer opens when one is available on the device.
- Spatial Pro (`atmos_pro` / Galaxy 7.1.4) preserves supported source channels.
  Channel count alone does not establish speaker placement or spatial output.
  Native Vorbis PCM seeking counts decoded frames after its initial Ogg granule
  anchor, keeping playback continuous across pages with granule drift.
  A 2026-11-16 Android 17/API 37 device test of a Galaxy 7.1.4 CDN source
  retained 12-channel input and AudioTrack configuration through pause and a
  120-second seek; this does not verify physical spatial speaker output.
- E-AC-3 playback prefers system decoding, with native PCM fallback for supported
  48 kHz sources when the system cannot play them. Supported JOC streams
  reconstruct 7.1.4 channel output. Device and output-route support determine
  the actual listening format. Seeking may take longer on these streams.
- DTS:X source quality appears below Dolby. Supported DTS UHD sources use the
  native Rust decoder and bounded PCM streaming with discrete 5.1 / 5.1.4
  output. Actual surround playback depends on the platform and output route.
- Backup and restore, including WebDAV support.

### Optional online discovery

Import compatible source plugins from **Settings → Plugin management** to search
and browse plugin-provided playlists, charts and lyrics, or download tracks where
supported. MusicFree-style plugins and LX-compatible adapters run through the
Rust plugin host; JavaScript is retained for plugin compatibility contracts.

In **Settings → Download management**, view tasks by status, retry failed
downloads, or clear failed and finished records while keeping downloaded files.
Choose 1–5 simultaneous downloads; the limit is saved and does not interrupt
downloads already in progress. This page also follows your custom wallpaper.

In download settings, choose which lyric tracks to embed, arrange original,
translated and romanized lines, and optionally preserve word timing. These
choices apply to newly created download tasks and future local lyric search
selections. Embedded lyrics default to ELRC for compatibility. You can choose
TTML for complex lyrics only, or for every song, to retain selected vocal roles
and richer timing. ELRC simplifies duet and backing-vocal relationships; TTML
requires support for embedded TTML in the receiving player. Word highlighting
depends on the player. Separately saved LRC files keep their existing output.
First-time downloads embed romanized, original and translated lines in that
order, preserve both word-timing tracks when available, and leave separate LRC
file saving off by default.

Explicit lyric searches preserve the entered keyword, including traditional
Chinese characters, join multiple artists with `、`, and pass the selected track's
duration in milliseconds.

Source availability, search results, quality levels and downloads depend on the
installed plugin and its upstream service. Compatibility varies by plugin.
BakaMusic does not bundle a music catalog or grant rights to third-party media.
Import only plugins you trust and access content you are authorized to use.

## Platform status

| Platform | Status |
| --- | --- |
| Android ARM64 | Primary target; native integration and release packaging are available. |
| Android ARMv7 | Release build path is included; device coverage is more limited. |
| Android x86_64 | Available for explicit local/emulator builds. |
| iOS 15+ | Xcode project, Rust XCFramework integration and unsigned IPA pipeline are included. Build/package checks have passed; device acceptance and Android feature parity remain incomplete. |
| Windows, macOS, Linux | No complete desktop runner or supported release package is included. |
| Web | Unsupported by the current native FFI and file I/O architecture. |

Platform integration does not imply every file provider, audio format or device
has been validated. See each release's notes for package availability and limitations.

## Get started

Download an available package from [GitHub Releases](https://github.com/Zencok/BakaMusicFlutter/releases).
For most Android phones, choose the `arm64-v8a` APK; choose `armeabi-v7a` only
for a compatible 32-bit device. If provided, check the file against `SHA256SUMS`.

1. Open BakaMusic. A fresh Android installation starts in local music.
2. On the Music page, open the menu and add a music folder. Grant access when
   prompted and keep the original files in place.
3. Browse songs, albums, artists and folders. Each category remembers its own sort
   and layout; tap the search icon to find music. Play a track and open the player
   for lyrics and queue controls.

To enable online music, open **Settings → About**, activate the BakaMusic version
entry five times consecutively, then confirm. Switch from the **Settings → Workspace**
card. Confirmation keeps the current session; future launches default to online
unless you explicitly choose to remember the last workspace. Import a compatible
plugin to use online sources.

On Android 7.1 and later, touch and hold the app icon in a compatible launcher
for **Search**, **Favorites**, **Recently played** and **Settings** shortcuts.
These open the current workspace without starting playback. Search opens local
music search in the local workspace and source search in the online workspace.
The number of shortcuts displayed depends on the launcher.

### Android URL Scheme

Open BakaMusic from another app with `bakamusic://`. Common destinations are
`home`, `library`, `search`, `favorites`, `history`, `settings`, `player`, `queue`,
`downloads` and `plugins`. For example, `bakamusic://queue` opens the queue.

Search accepts optional `platform`, `type` and `keyword` parameters:

```text
bakamusic://search?platform=Example%20Music&type=album&keyword=Hello
```

`platform` identifies an installed provider by its exact package ID or unique
name. Supported types are `music`, `album`, `artist` and `sheet`; Chinese labels
歌曲、专辑、歌手、歌单 are also accepted. URL-encode each value. An unavailable
or incompatible requested provider prompts for a selection instead of searching
another provider automatically.

V2 integrations can open an entity with
`bakamusic://entity?ref=<encoded JSON reference>&data=<optional encoded metadata>`.
The reference contains exactly `providerId`, `kind` and `id`; preserve string and
numeric IDs as distinct values. Supported entity kinds are `music`, `album`,
`artist`, `sheet` and `chart`. Metadata must not override identity fields.
To preview a provider's share link, use
`bakamusic://link?providerId=<package ID>&url=<encoded HTTP(S) share URL>`;
the installed provider must support link resolution.

Links open pages without starting playback, importing a collection or changing
workspaces. Provider-specific searches, entities, share links, downloads and
plugin management require online music. If needed, follow the page's Settings
entry to enable and switch workspaces yourself. Ordinary search and library
pages follow the current workspace. Malformed links and duplicate or unknown
parameters are rejected; URL length is limited to 8192 UTF-8 bytes.

### iOS installation

An unsigned IPA, when provided, must be signed on your own computer with your
own Apple account and a compatible signing tool before installation. Free-account
signing requires periodic renewal and has Apple's provisioning limits. Keep a
consistent signing identity and bundle identifier when updating, and back up
your data first. An unsigned build is not an App Store release or proof of
completed device testing.

## Build from source

These commands describe the build process. Building, running, modifying or
redistributing project-owned code requires separate permission under the
[source-available terms](LICENSE). Third-party permissions are independent.

### Requirements

| Tool | Requirement |
| --- | --- |
| Flutter / Dart | Flutter **3.50.1**, including Dart **3.14.0**, matching CI. |
| Rust | **1.100.0**, pinned in [`rust/rust-toolchain.toml`](rust/rust-toolchain.toml). |
| Android | JDK 17, Android SDK Platform 37, platform/build tools, and the NDK selected by Flutter. |
| Android release script | PowerShell 7 and Python 3.11+. |
| iOS | macOS, compatible Xcode and iOS SDK, CocoaPods, Python 3.11+ and Rust. CI selects Xcode 26.3. |

Keep the committed Dart and Cargo lockfiles. Patched audio plugins and native
dependencies are included in `third_party/` and `rust/vendor/`; no adjacent
checkout of another project is needed for a normal app build.

```sh
git clone https://github.com/Zencok/BakaMusicFlutter.git
cd BakaMusicFlutter
flutter doctor -v
flutter pub get --enforce-lockfile
```

### Android development on Windows

Install the native targets and compile the Rust bridge before running Flutter.
Replace the NDK path with your installation:

```powershell
rustup target add aarch64-linux-android x86_64-linux-android --toolchain 1.100.0
pwsh ./scripts/build-plugin-android.ps1 -Ndk "C:/Android/Sdk/ndk/<version>"
flutter run -d <device-id>
```

The script builds optimized ARM64 and x86_64 libraries and copies them into
Android's `jniLibs` directories. Rebuild after changing Rust code; Flutter does
not invoke Cargo automatically. Normal builds must not enable the archived
`native-lyric-renderer` feature. Flutter owns lyric rendering.

### Android release

Android builds use the pinned official Flutter stable engine with HCPP explicitly
disabled. The default presentation path is SurfaceView with Impeller Vulkan.

Create your own signing keystore, then copy the template and fill in its values:

```powershell
Copy-Item android/key.properties.example android/key.properties
rustup target add aarch64-linux-android armv7-linux-androideabi --toolchain 1.100.0
pwsh ./scripts/build-release.ps1 -Ndk "C:/Android/Sdk/ndk/<version>"
```

The release script runs analysis and tests, compiles Rust, and produces ARM64
and ARMv7 APKs, checksums and separate symbols under
`artifacts/release/<version>-<timestamp>/`. Keep signing keys and local properties
outside version control.

Select a Flutter SDK with `-FlutterSdk` or `BAKA_FLUTTER_SDK`; the script also
reads ignored `android/local.properties` and then PATH. CI signing can use
`BAKA_ANDROID_STORE_FILE`, `BAKA_ANDROID_STORE_PASSWORD`, `BAKA_ANDROID_KEY_ALIAS`
and `BAKA_ANDROID_KEY_PASSWORD`.

### iOS on macOS

```sh
flutter pub get --enforce-lockfile
sh scripts/build-ios.sh
sh scripts/package-ios-unsigned.sh
```

The build prepares Rust device/simulator slices, creates an XCFramework,
integrates the local CocoaPod and builds an unsigned device app. Packaging audits
the app before creating the IPA. Pass `--plan` to `build-ios.sh` to inspect the
plan, or `--include-intel-simulator` for the optional Intel slice. Signing and
real-device validation are separate steps.

### Checks

```sh
flutter analyze
flutter test
```

Run native tests from `rust/` so Cargo selects the pinned toolchain:

```sh
cd rust
cargo test --workspace --locked
```

From the repository root, run build and packaging script tests with:

```sh
python -m unittest discover -s scripts -p "test_*.py"
```

Plugins are installed externally. Retired provider scripts and their live-service
acceptance tests are not bundled. Host tests do not replace target-device checks.

## Project structure

```text
lib/          Flutter interface, navigation, services and Dart FFI bridge
rust/         Native library, plugin host, lyrics, crypto and download logic
android/      Android app and platform integration
ios/          iOS app, CocoaPod and native integration
assets/       Branding and application assets
shaders/      Flutter visual effects
test/         Flutter regression tests and fixtures
scripts/      Build, packaging, generation and validation tools
third_party/  Patched dependencies and retained license notices
```

Flutter owns typography, painting, layout and gestures. Rust owns native data
processing and numerical lyric/timeline calculations. Rich AMLL data also retains
a lazily loaded JavaScript compatibility parser; the parser migration is not complete.

## Feedback and contributions

Bug reports, reproducible cases, translations and design feedback are welcome
in [Issues](https://github.com/Zencok/BakaMusicFlutter/issues). Include the app
version, platform, reproduction steps and expected behavior. Remove credentials,
private paths and personal media from logs and screenshots before sharing.

Android diagnostics collect platform warnings/errors, crash stacks, skipped-frame
reports and app media-session events. Routine platform debug/info traffic is
filtered at the logcat source to reduce UI-isolate and storage overhead; structured
application playback/network logs remain available. A restart without a fatal
record alone cannot distinguish a crash, memory kill or system process removal.

For code changes, request authorization from the maintainers before modifying
or submitting project-owned code. Agree on contribution and distribution terms
before opening a pull request; access to the source does not itself grant those
permissions. Keep authorized changes focused and include relevant validation.

## Acknowledgements

Thanks to the Flutter and Rust communities and the projects behind this work:

- **BakaMusic and Apple Music-like Lyrics** — lyric and plugin compatibility.
- **MusicFree and LX Music** — plugin ecosystems and compatibility conventions.
- **flutter_miuix / compose-miuix-ui** — UI components and adapted visual elements.
- **just_audio / audio_service** — audio playback and background media integration.
- **[baka-ac4](https://github.com/Zencok/baka-ac4)** — native AC-4 decoding.
- **QuickJS, Symphonia and OpenCC** — embedded runtime, audio and text processing.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and component notices for
attribution and license locations.

## License

Project-owned code is available **for viewing and learning only** under the
[BakaMusic Source-Available License](LICENSE). Other use, modification and
redistribution require separate authorization. This is not an OSI-approved
open-source license.

Third-party and derived code retains its original licensing, including AGPL-3.0,
GPL-3.0, Apache-2.0, MIT and other applicable licenses. Project-owned terms do not
restrict rights granted by those licenses or relicense that code. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Distribution of the combined
application must also satisfy applicable upstream copyleft obligations.
