# Local Android notification fixes

Android Media3 artwork now publishes bounded, worker-prepared thumbnail bytes
instead of app-private file URIs that SystemUI cannot open. Encoded bytes are
cached across lyric-title updates; private URI fallback is suppressed. See
[artwork boundary and verification](DESIGN.md).

中文架构、协议与排障指南：[BakaMusic · 原子随身听适配指南](ORIGINOS_INTEGRATION.md)。

Based on pub.dev audio_service 0.18.19, retaining its MIT license. The Darwin
implementation is unchanged.

- Expose a pre-Dart engine initializer for app-owned Android plugins. The host
  installs it from Application.onCreate; it runs on every shared-engine creation
  before executing Dart, including service-first starts and engine recreation.
  Activity attachment remains responsible for activity/window-specific handlers.

- Keep custom controls in the NotificationCompat action list as well as the
  MediaSession custom-action list. Upstream omits them from the former, so
  Android 12 and earlier cannot display all five BakaMusic controls.
- Dispatch explicit custom-action broadcasts through the active MediaSession,
  accepting only actions advertised by the current playback state.
- Mark the notification ongoing while playing or retaining foreground state
  through a pause, without enabling androidStopForegroundOnPause.
- Preserve `artHeaders` in Dart `MediaItem.copyWith`, including explicit
  replacement/clearing. Duration and metadata updates must retain CDN headers.
- Use standard media play/pause keycodes in notification PendingIntents.
  The upstream play alias uses `KEYCODE_MUTE`, which Android 16 rejects in
  `MediaController.dispatchMediaButtonEvent` before the session callback.
  Route explicit media play/pause to `onPlay`/`onPause`, not the headset toggle.
  Keep legacy aliases accepted in the callback, and retain headset hook and
  play/pause-toggle click handling for actual toggle commands.

BakaMusic supplies five controls in this order: desktop lyrics (placeholder),
previous, play/pause, next, favorite. Compact indices [1, 2, 3] refer to the full
five-action list after this patch. Android 13+ and OEM media islands can choose
their own ordering from PlaybackState and are not forced into this layout.

For an upstream upgrade, reapply these changes and verify custom buttons on
Android 12 or earlier and Android 13+, plus foreground pause/resume and Stop.
Run `:audio_service:testDebugUnitTest` for the API 36 Robolectric notification
transport regression tests. These exercise PendingIntent key eligibility and
session callbacks on the host; they are not physical-device verification.
The test JVM exports `jdk.internal.access` for API 36 shared-memory setup on
JDK 21; this setting and the Robolectric dependencies do not affect production.

## Media3 system integration (2026-11-02)

The Android backend now publishes a Media3 MediaLibrarySession from a
MediaLibraryService. The Flutter client binds through a Media3 MediaBrowser.
SessionPlayer adapts the existing Dart playback snapshots and routes commands
back to the application handler. It does not implement independent queue or
source-resolution policies. The media-button receiver and notification style
also use Media3 1.11.1, aligned with the vendored just_audio decoder modules.

Keep the custom notification/foreground policy and current handler contract
while moving each ownership boundary separately. Remaining Compat metadata,
rating, queue and browser classes are temporary serialization DTOs only.
Metadata preparation is serialized; stale artwork results cannot update the
newest metadata or a recreated service, and Player updates run on the main
thread. Service recreation reattaches the cached engine's handler.

`Media3SessionTest` tests a connected Media3 controller, transport forwarding,
user-heart metadata, both rating forms, stale IDs, advertised custom commands,
capability removal, trusted-controller policy, browser roots, task removal and
explicit stop. Retain `MediaNotificationTransportTest` for notification intent
and headset behavior. See docs/background-playback.md for migration limits and
the remaining device checks. Actual engine ownership and Dart orchestration
have not yet been fully migrated.

Host validation: 16 Android tests (9 Media3 service/controller tests and 7
notification transport tests), 33 targeted Flutter playback tests, and the
shared-SDK debug APK build passed. Change/security checks passed; quality
checks reported only long existing service/plugin files and formatting advice.
Physical OriginOS 7 / Android 17 verification remains pending. This commit
completes the system-session migration stage, not actual decoder lifecycle
ownership or the entire architecture roadmap.

## Service-owned decoder lifetime (2026-11-02)

PlaybackEngineRegistry creates and tracks just_audio's physical Media3 ExoPlayer
through main-thread leases. AudioService adopts players configured before its
initial bind and releases its engines on destruction. Explicit player disposal
closes the same lease, so the decoder is released once. Bridge listeners and
pending seek/play replies are detached before release; Dart channels can later
create a fresh engine. Task removal and pause retain the service and decoder.

The dependency is one-way from just_audio to audio_service. Existing renderers,
AC4 policy, effects and diagnostics still configure the original ExoPlayer
builder. Rust remains the queue authority and Dart still orchestrates source
loading; this does not make background playback independent of the Flutter
engine. Registry tests cover early adoption, teardown, explicit disposal and
new decoder ownership after disposal. Host Android validation: 18 audio_service
tests and 6 just_audio decoder/policy/diagnostic tests passed.

## Authoritative queue mode commands (2026-11-02)

Standard repeat/shuffle commands now reach the same Rust queue as application
controls. Rust accepts explicit validated targets as well as the existing UI
toggle/cycle commands. Repeated shuffle-enable requests preserve the shuffled
order. Every native queue snapshot publishes its repeat/shuffle values back
through the handler to Media3; MV playback ignores music-mode commands.

Host validation: 19 audio_service tests, 6 just_audio tests, 34 targeted Flutter
tests and 18 Rust queue tests passed. Targeted Dart analysis passed. Rebuild
both Android Rust ABIs with scripts/build-plugin-android.ps1 before packaging:
Flutter alone packages the existing prebuilt native libraries.

The resulting ownership boundaries are Flutter for UI, Rust for queue/source
policy, Dart for command and asynchronous loading orchestration, and Android
Media3 for system session and service-owned ExoPlayer resources. Compat DTO
removal, further separation of the large legacy bridge files, and playback
independent of the Flutter engine remain future work. Host tests do not prove
OriginOS island behavior; device checks must cover heart add/remove, repeated
taps, track changes, screen-off, task removal, pause/resume and headset control.

The Android compilation classpath explicitly includes J2ObjC annotations 3.1
as compileOnly. This resolves javac's missing ReflectionSupport.Level.FULL
warning from the Media3/Guava future API without packaging annotation classes
or suppressing compiler diagnostics.

## System favorite button semantics and diagnostics (2026-11-02)

The supplied OriginOS 7 device log showed local playback and lifecycle events,
but contained no media command diagnostics. It cannot establish whether the
island sent a command or whether favorite persistence failed. Standard heart
rating support alone has therefore not been confirmed as an OriginOS fix.
The user confirmed that both the application and ordinary notification can
favorite the same song; only the island fails. This narrows the reproduction
to the system surface rather than a general local-library write failure.

Favorite CommandButtons now publish Media3 ICON_HEART_FILLED/UNFILLED instead
of ICON_UNDEFINED, and precede desktop lyrics in media button preferences.
The five native notification actions keep their existing order. Media3 1.11.1
MediaSessionLegacyStub also exports a defined semantic icon through
EXTRAS_KEY_COMMAND_BUTTON_ICON_COMPAT in the platform custom action extras.
This improves identification by system controllers without inventing a vivo
private command or accepting unadvertised actions. Reference:
https://developer.android.com/media/media3/session/control-playback

Exported diagnostics now include BakaMediaSession connection/command/dispatch
events and MediaFavorite Dart request, completion state and failures. No song
titles, source URLs or file paths are added to these media command messages.
The button-preferences v2 marker distinguishes this adapter in device logs.
Host regression tests check both semantic heart states, favorite priority and
unchanged notification ordering. Actual OriginOS behavior still needs device
verification: play a song, tap island favorite, compare with the application
and ordinary notification favorite, then export a fresh log after reproduction.
Validation: 20 Android service/notification/ownership tests and 12 Flutter
rating/notification/MV tests passed, including a connected controller reading
the semantic heart icon. Targeted Dart analysis and diff checks passed.

## Active media-button broadcasts and reliable diagnostics (2026-11-02)

A subsequent device report confirmed ordinary notification favorite writes,
but reported notification pause and island favorite failures. Media3 1.11.1's
MediaButtonReceiver intentionally drops non-play broadcasts on API 26+ because
its fallback is for restarting an absent service. Our custom notification uses
these broadcasts even while the service is running. Route valid initial key
down events directly to the existing service callback in that case. The absent
service path retains Media3's restart restrictions; pause must not launch a
foreground service. Receiver-level tests now cover pause/play/skip/stop, key-up
and repeat suppression, rather than only calling the final callback.

The supplied export contained Dart MediaFavorite events but no native protocol
events. Logcat availability or parsing is not established by that export.
Native protocol diagnostics therefore use the existing handler channel's
reserved _bakaMediaDiagnostic action and the normal AppLog recorder, including
readiness queuing. This internal action is never advertised to controllers and
does not trigger playback/favorites. Diagnostic messages use English with the
existing severity/category/tag/detail format; user-facing errors stay localized.
Command logs identify the notification receiver versus a controller package.
Logcat is a fallback when the bridge is absent/unavailable, avoiding duplicate
events on devices where logcat capture also works.
The island failure remains unverified pending a fresh reproduction with these
native events present; do not infer island success from notification writes.
Host validation: 24 Android service/receiver/diagnostic tests and 15 Flutter
notification/rating/MV/logging tests passed. Targeted Dart analysis passed.

## OriginOS protocol compared with Qishui 21.3.0 (2026-11-02)

Reference: user-supplied qishui-21-3-0.apk, package com.luna.music,
version 21.3.0 / 100213030, MD5 36e153073c58927b7008134b1ccff19c.
ddc 0.1.29 and droidasc 0.1.2.post2 were used for targeted class/reference
queries; critical constants and call sites were cross-checked in DEX disassembly.
No third-party implementation source or APK is included in this repository.

Observed static protocol:

- classes7: VivoOriginRemoteControl.update writes a LONG named
  vivomusicmix.media.metadata.support_event. VIVOSupportUtil.b includes the
  MediaSupportEvent.a() result when the current playable supports favorites;
  classes8 MediaSupportEvent.a() returns field h, initialized to 0x40 (64).
  The same eligibility predicate is used by VivoRemoteControlListener's rating
  path. The sample's base mask for a present playable is 2 | 4.
- classes7: CoreRemoteControl.maybeAddCollectView writes matching heart values
  to both android.media.metadata.USER_RATING and android.media.metadata.RATING.
  CoreRemoteControlListener.onSetRating reads hasHeart and passes a target state
  to its favorite operation. vivomusicmix.media.action.FAVORITE is used in error
  reporting; the observed favorite request handler is onSetRating, not a new
  favorite custom-action alias.
- PlayerService.onGetRoot returns VIVO_MUSIC_MIX_ROOT to
  com.vivo.musicwidgetmix. Its onLoadChildren lambda recognizes IDs containing
  vivomusicmix_current_list and returns the current item followed by queued items.

Baka publishes the base mask plus favorite bit (70) for heart-capable music,
preserves both rating fields, and omits the favorite bit for MV metadata without
a heart rating. The wire adapter uses Media3 metadata extras; a host regression
invokes Media3 1.11.1's actual legacy conversion to verify the LONG and both
ratings survive to platform metadata. Browser roots/current-list results now
follow the observed protocol, using only the installed session timeline. Rust
continues to own queue ordering. The caller exception requires the exact vivo
package, a verified package/UID pair and a system installation; a user-installed
lookalike or mismatched UID remains rejected. The manifest queries only that
specific package for this check.

Loop-mode/lyrics/session-error fields also exist in the reference but are not
advertised as implemented by this change. The optional capability bits are not
copied wholesale. Host validation: 27 Android tests and 14 targeted Flutter
tests passed, including platform conversion, live controller metadata, browser
paging and spoofed-controller rejection. These static/host observations identify
missing protocol pieces, but do not prove the OriginOS 7 device UI is fixed;
the supplied reference was not executed on a vivo device in this workspace.

Qishui 21.4.0 comparison: extracted the installed com.luna.music base APK via
ADB, versionCode 100214030, MD5 2b4ed73742fdcf0bd6fefe10221259da,
SHA-256 7c20fde8e28f1787aeb2c982796951672b819dc68e641c497fe459568ba2b578.
Targeted ddc queries and DEX disassembly confirmed the same favorite bit (64),
support_event key, matching USER_RATING/RATING heart metadata, browser root and
rating callback contract as 21.3.0. The extraction device is not the affected
vivo phone, so this is package analysis rather than OriginOS runtime proof.

The latest report clarifies that Baka's island favorite is grey/disabled, while
Qishui's works. The supplied export confirms originSupport=70 in the app's
session metadata view, with no rating callback. This does not establish which
fields/capabilities the OEM actually read, nor prove a whitelist restriction.
Compare media_session dumps on the affected phone with Baka grey and Qishui
enabled before changing additional capability bits or transport mappings.

## Origin Player service discovery (2026-11-02)

User-supplied system references: Origin Player com.vivo.musicwidgetmix
17.0.9.1 / 17091, MD5 6abf4d71318f7366318f427bfa956c0a; System UI kits
com.vivo.systemuiplugin 17.0.7.52 / 170070052, MD5
33ccf6edd8a5a80d6cd7d12ad5f7ecfa. Targeted ddc 0.1.29 queries and raw
DEX disassembly establish a discovery prerequisite missed by the earlier
Qishui comparison:

- MainApplication.s0 queries services with the action
  com.vivo.musicwidgetmix.support.service and collects their packages in v0.
  This method does not check a registration token or vendor signature.
- controller.d3.a selects CooperateController (b0) for packages in v0.
  Other unknown packages use MediaSessionController (z2), whose e0 publishes
  support masks 7 or 23 depending on seek support. Neither includes bit 64;
  its inherited c3.L favorite handler is a no-op. Thus publishing a heart
  rating and support_event=70 cannot enable favorites on that generic path.
- b0.n0 resolves the exported service through the same discovery action;
  k0 connects with MediaBrowserCompat. b0.l0/p0 read support_event and RATING;
  b0.L sends a heart rating through the controller's setRating path.
  n7.k1.s0 derives the favorite capability from (supportEvent & 64) == 64.
- Qishui 21.4.0 declares this action on its exported PlayerService. Baka's
  existing AudioService declared only the standard browser/session actions.

The application manifest now declares the discovery action on that same
exported AudioService. No new service, favorite alias, registration token,
system permission or business-state implementation is introduced. Existing
Media3 browser, capability metadata and rating dispatch remain the adapter.

The System UI sample contains an empty VivoMusicWidgetManager class and
throw-null bodies in its event-listener methods in DEX itself. Its presence
confirms the event interface, but those bodies cannot establish the island's
complete UI logic. The discovery/controller findings above come from the
readable Origin Player sample. Static evidence explains the disabled-button
symptom; actual island favorite/unfavorite still requires tester verification.

Validation: 27 Android service/receiver/diagnostic tests passed (Gradle
testDebugUnitTest up-to-date); processReleaseMainManifest and the release APK
build passed. Both the merged manifest and the final APK's decoded manifest
were checked for the discovery action on the single exported AudioService
alongside the standard browser/session actions. No affected-device result is
claimed. After upgrading, restart the phone to refresh Origin Player's service
discovery, then verify island favorite/unfavorite and notification transport.

Device follow-up (2026-11-02): the user reports that island favorites work
after restarting the affected phone with the discovery-action fix installed.
This closes the reported disabled favorite-button issue. Evidence is the
user's device report, not an on-device test performed in this workspace;
individual transport and unfavorite checks were not separately reported.
The intermediate failure before restarting does not establish an additional
vendor whitelist requirement. Retain the restart instruction for upgrades so
Origin Player refreshes service discovery before evaluating this fix.

## Restore notification control order (2026-11-02)

After the user confirmed the Origin Player fix, restore media button
preferences to the application-supplied order: desktop lyrics first and
favorite last. The earlier favorite-first workaround changed the order on
system-rendered notifications. Preserve the semantic heart icons, Origin
Player service discovery, support_event metadata and rating handler; the
island owns its own fixed favorite position. The regression now checks both
favorite states retain lyrics/favorite preference order and heart semantics.

## Origin Player modes, queue and lyrics (2026-11-02)

Continued targeted analysis of Origin Player 17.0.9.1 and Qishui 21.4.0,
cross-checking the mode-request and lyric-extras paths in DEX disassembly:

- CooperateController.N sends vivomusicmix.media.action.PLAY_MODE with an
  integer vivomusicmix.media.metadata.LOOP_MODE: 1=list, 2=single, 3=shuffle.
  The adapter validates this command and forwards one target to Rust's
  originMode queue command. Rust updates repeat/shuffle together; repeated
  targets do not reshuffle or change the current selection. Media3 metadata
  publishes the authoritative loop mode so the OEM button follows app changes.
- Current-list browsing uses vivomusicmix_current_list with the OEM's
  vivomusicmix_key_media_page, not just Android's standard paging fields.
  Return bounded 50-item pages from the full installed queue, attaching
  vivomusicmix_key_has_more and the next page number to item extras. The same
  fields survive Media3's actual legacy-browser conversion in the host test.
  Dart now publishes Rust queue snapshots and selected index to audio_service,
  with stable platform/track IDs instead of source URLs. Queue selection maps
  back to the existing playAt operation without installing a second queue.
  Browser labels retain song titles even when Bluetooth lyrics replace the
  live title. Unknown/stale IDs and video-owned sessions cannot select music.
- Lyrics use session extras, matching Qishui.sendLyric and b0$b.c:
  vivomusicmix.meida.extra.key.action=vivomusicmix.extra.lrc_change,
  vivomusicmix.extra.key.meidia_id and vivomusicmix.extra.key.lyric.
  Both misspellings are part of the observed wire protocol. Rust serializes
  repaired/decrypted native original lines as systemLrc for online and local
  lyrics. It emits hundredths: the OEM parser multiplies fractional integers
  <=99 by ten, misreading three-digit values such as .013. No word tags or
  duplicate translation/romanization rows are sent to the OEM line display.
  The shared lyric loader publishes whole lyrics independently of the
  Bluetooth title preference, checks source/generation, clears on song changes
  and leaves MV metadata alone. Oversize lyrics (>64000 UTF-16 code units)
  are cleared rather than partially sent over Binder. A bounded delayed extras
  replay handles an OEM controller connecting after lyrics are already loaded.

Music advertises the implemented time/play, lyrics (8), seek (16), mode (128),
current-list (256) and favorite (64) capabilities, mask 479. Favorite/local
library list tabs, cast, and secondary lyric languages are not advertised as
implemented. Notification custom-button order remains lyrics first/favorite
last. Source LRC offsets already applied by native parsing are preserved;
separate user lyric-adjustment offsets are not yet exported to this OEM view.

Host protocol and bridge tests cover targets, page boundaries, legacy item
extras, queue selection, MV isolation and stale lyric completion. Device
verification is pending: cycle all three modes from both surfaces, browse a
queue longer than one page and select a song, check online/local lyric display,
seek and rapid track changes with Bluetooth-title lyrics enabled and disabled.

Validation: 30 Android service tests and 32 targeted Flutter tests passed;
targeted Dart analysis found no issues. Rust queue tests (19), lyric boundary
tests (5 passed/1 ignored), the hundredths serializer test and local sidecar
test passed. An over-broad host test invocation exhausted linker memory;
rerunning the relevant lib/integration targets separately succeeded. Both
Android native ABIs and the release APK built successfully; the APK signature
and both packaged native-library identities were verified against the stripped
build output; the arm64 library also contains the systemLrc marker. Automated
Java quality/security scans passed (two existing file-length warnings). These
are host/build results, not OriginOS device verification.

## Origin Player first-track title initialization (2026-11-05)

Keep the original music title in `_bakaOriginalTitle` through Dart lyric-title
updates. Before accepting a verified Origin Player system controller, normalize
the Media3 player's music title for its first snapshot and subsequent metadata.
17.0.9.5 caches the first title per media ID, so a controller connecting after
title lyrics begin otherwise retains a lyric as the song name until track change.
This initially selected the shared native session's presentation for the service
lifetime, so Bluetooth clients also read the real title. That permanent policy
is superseded by the bounded snapshot fix below. Xiaomi/generic sessions keep
title lyrics without a Bluetooth
connection requirement. Video metadata is unaffected.

Android lyric preference changes now control title publication only, preserving
cached/in-flight OEM full lyrics instead of clearing and reloading the second
line. Source changes retain generation checks. Other platforms retain their
existing on-demand loader. Regressions cover late connection, actual Media3
legacy metadata conversion, title updates, next track, video isolation and
preference changes during a lyric refresh. OriginOS device verification is pending.

Validation: 31 Android service tests and 28 targeted Flutter tests passed;
targeted Dart analysis reported no issues. The release APK built and passed
apksigner verification. The initial host run could not write temporary files
because C: was full; rerunning with task-local temporary storage on D: passed.

## Origin Player legacy-browser lyric replay (2026-11-05)

Media3 1.11.1's MediaSessionServiceLegacyStub.onGetRoot accepts a legacy browser
without invoking onPostConnect. The previous replay hook therefore missed a
late browser-only connection when the first song's full lyrics were published
before Origin Player registered its callback. The OEM callback does not read
initial session extras; its DEX consumes subsequent onExtrasChanged events.

Schedule the bounded one-second replay from the verified system controller's
accepted connection instead. Coalesce reconnects and read the current extras
when executing, so neither a next song nor a video transition resurrects
captured music lyrics. Ignore a service that has been destroyed or replaced.
Retain the real-title fix and independent full-lyric lifecycle. English event
diagnostics record scheduling, replay and payload length without lyric content.

Regression tests observe actual Media3-to-framework setExtras writes. This
avoids the former gap of asserting only Media3's in-memory extras; Robolectric
still does not prove remote OEM callbacks or on-device lyric display.

Validation: all 33 Android service tests passed. The added browser-only replay
test fails against the previous callback implementation (expected one framework
extras write, observed zero), then passes with this fix. Device verification
of cold-start first-song lyrics remains pending.

The release test APK built with `--target-platform android-arm64 --split-per-abi`
and passed signature verification; ZIP inspection confirms arm64-v8a is its
only packaged native ABI. Plain target-platform selection alone left other
ABIs' dependency libraries in the universal package, so that output is not
the manual-test deliverable.

## Local lyric adapter preserves system LRC (2026-11-05)

LocalMediaResolver reconstructed LyricText without the systemLrc field already
returned by Rust. App lyrics used parsedLines successfully, but every local
track's OEM full-lyric payload was empty. Preserve systemLrc through this thin
adapter. The regression reads an actual sidecar through the native local
library and RustBridge, rather than mocking a prepopulated LyricText result.

Validation: 5 local playback, shared lyric startup and Origin handler tests
passed after refreshing the stale October host FFI DLL from current Rust;
the old DLL did not expose the newer local systemLrc field. No Rust source
change was needed. OriginOS device display remains awaiting verification.

## Restore Bluetooth titles after the Origin connection snapshot (2026-11-05)

The permanent original-title override introduced for first-song initialization
also suppressed lyrics on Bluetooth car displays sharing the same Android
session. Limit that override to the accepted OEM connection's one-second initial
snapshot window. The existing bounded replay task ends the snapshot, rebuilds
the current metadata using its retained dynamic title and then replays full LRC.
No Bluetooth connection check or extra media session is introduced. Lyrics-off
metadata still contains the real song name; videos remain independent.

The OEM sample ignores subsequent same-ID island title changes, allowing its
initial song name to remain while AVRCP receives dynamic titles again. This
window is a timing guard, not an OEM read acknowledgement. Device verification
must cover slow cold starts, car display lyrics and local-track island lyrics.
The regression verifies both initial real-title conversion and post-window
dynamic TITLE conversion through Media3's actual legacy conversion, with full
LRC retained and subsequent tracks/videos still working. All 33 Android service
tests passed. The updated test fails under the previous permanent override:
it expects the current lyric after initialization but still reads the original
song title.
