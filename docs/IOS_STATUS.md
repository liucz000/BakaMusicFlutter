# iOS 开发状态（持续更新）

## Direct Release handoff (2026-10-30; implemented locally, remote verification pending)

- Reran failed jobs in mobile run 41013267313, attempt 3, for source 2486eb0.
  Android ARM32/ARM64 APK compilation and iOS unsigned device Release build,
  IPA audit and packaging passed again. Both package uploads and iOS diagnostics
  failed because GitHub still reported Artifact storage quota exhaustion.
  The run completed with failure at 14:56 UTC; no 0.4.5+8 download is claimed.
- Replacing mandatory Actions Artifact package storage with an isolated draft
  GitHub Release for each workflow run. Package checksums, source/run identity,
  retry isolation and the combined-publication gate have host regression coverage.
  Failed-job retries may reuse the same run's already successful platform output;
  a final Release is still published only after both platforms succeed.
  Private symbols/diagnostics remain optional Actions artifacts; quota failure
  must not block installer delivery or publish diagnostics as Release assets.
- Local validation: mobile CI Python tests 27 passed; all iOS script/package
  tests 82 passed; actionlint 1.7.7 passes. The new handoff round-trip and rejection
  paths are simulated; no remote upload recovery is claimed. See docs/CI.md for
  handoff identity, checksum and private-diagnostics boundaries in this commit.
- Commit 34a5941 was pushed after user authorization. Dispatched the combined
  workflow with platform=all and Intel simulator disabled. Run
  [41080458991](https://github.com/Zencok/BakaMusicFlutter/actions/runs/41080458991)
  targets exact source 34a594174cc474cf77dd9d5597f900b172208020 and failed before
  the version job started (no runner steps). GitHub's check annotation says:
  "The job was not started because recent account payments have failed or your
  spending limit needs to be increased. Please check the 'Billing & plans'
  section in your settings". All build/publish jobs were skipped. This is an
  account billing/startup block, separate from the earlier artifact upload quota;
  the direct Release handoff still lacks remote execution evidence. Next: resolve
  the account billing/spending block, then rerun this combined workflow.
  Existing native XCTest/provider/device parity gates and free-account signing/
  renewal limitations remain open. This change provides no device proof.

## 0.4.5+8 mobile build (2026-10-30; Apple build passed, artifact quota blocks upload)

- Version commit 2486eb0 is pushed to origin/main as 0.4.5+8.
  [Mobile release run 41013267313](https://github.com/Zencok/BakaMusicFlutter/actions/runs/41013267313)
  was triggered for that exact commit. iOS host checks, Rust slices, unsigned
  device Release build, IPA audit and packaging passed. Uploading the IPA and
  diagnostics failed with "Artifact storage quota has been hit"; the runner
  reports usage is recalculated every 6-12 hours. Android was still building
  when inspected. No downloadable 0.4.5 artifact or published release is claimed.
  Next: free artifact storage or increase the account quota, then rerun failed
  jobs after GitHub refreshes usage. Existing device/signing gates remain open.
- Includes the music-folder management redesign, 25 compatible pub upgrades,
  Library overview scroll restoration and repaired playback regression fixtures.
  Host validation and remaining dependency constraints are recorded in
  DEPENDENCY_UPGRADE.md. Existing iOS provider/device acceptance and free-account
  signing/renewal limitations remain open.
- Release preparation: mobile CI host tests 21 passed; version gate reports
  build=true/version=0.4.5+8; flutter analyze --no-pub lib test found no issues.

- Artifact recovery: after explicit user authorization, deleted all 42 old
  repository Actions artifacts (1,769,222,993 bytes); API confirmed zero remaining.
  Existing GitHub Releases remain present. Android also failed at artifact upload
  with the same quota error. Reran failed jobs in run 41013267313, attempt 2;
  queued successfully. Upload recovery awaits GitHub quota refresh and CI results.

## Pulled revision regression repair (2026-10-30; host and Apple build verified; device gates pending)

- Commit 43fe93b repairs the host validation harness for pulled revisions bb26cd0,
  661f7d7, 499a62b, a650d03, b680853 and 01df016. LocalStartupHome accepts an
  application-owned listening session, so its production home/queue return
  journey runs against a real Rust library on Windows without invoking mobile
  authorization. Default mobile runtime selection is unchanged.
- Queue tests scroll back to the draft selector after automatic current-row
  positioning; teardown restores language/surface state on failure. Shell
  tests await SQLite query completion rather than relying only on fixed delays.
  Added first-visible-frame coverage for a distant current row in portrait/light
  and landscape/dark, preserving user browsing after reorder, and disposal while
  initial positioning is pending. This verifies bb26cd0 and 661f7d7 on the host.
- Copy-import adapter coverage now checks cancellation, container relocation,
  platform/scan errors, malformed paths, restoration without external grants
  and source removal without a native delete request. These tests exercise the
  Dart/native protocol; they do not prove native filesystem copy rollback.
- Windows / D:/flutter 3.47.7, Dart 3.13.5, Rust 1.99.0:
  flutter test --no-pub over 17 affected regression files: 165 passed, including
  playback loading, queue, cached header geometry and all three mandatory
  navigation suites. The expanded run initially exposed a SQLite wait race;
  after the harness repair the complete 17-file run passed. Logs are ignored:
  build/pull-repaired-regressions.log. flutter analyze --no-pub lib test passes
  with no issues; changed Dart files pass format checks. Whole-repository
  analysis still reports eight info-level hints in unchanged third_party/just_audio.
- cargo test -p baka-local-library --lib: 87 passed, 1 manual benchmark ignored;
  cargo test -p baka-ffi --lib: 329 passed, 5 ignored. The two unchanged
  video_download test-helper dead-code warnings remain. Python iOS host checks:
  82 passed. git diff --check passes. These results supersede the failed host
  verification recorded below; the newly added copied-music relocation test passes.
- [iOS build 41006286555](https://github.com/Zencok/BakaMusicFlutter/actions/runs/41006286555)
  succeeded for exact upstream revision 01df016fc463983dbdda91c0615523bda7347088.
  Xcode 26.3 (17C529), iPhoneOS/simulator SDK 26.2, Rust 1.99.0 and Flutter
  3.47.7 compiled ARM64 device/simulator Rust release slices, linked the device
  application, audited/packaged and uploaded unsigned IPA 0.4.4+7. The runner's
  host contracts, locked dependencies and Dart checks also passed. This is Apple
  build/link evidence for the imported commits, not execution of local repair
  commit 43fe93b's harness changes. No push or Release publication was performed.
- Downloaded artifact 12956405358 and independently checked ZIP integrity,
  SHA256SUMS/manifest agreement, exact clean source revision, version 0.4.4+7,
  ARM64 executable, compiled copy-import error marker and packaged Info.plist:
  LSSupportsOpeningDocumentsInPlace=true; UIFileSharingEnabled absent/false.
  Manifest confirms rendererEnabled=false, requiresUserSigning=true and
  deviceTested=false. IPA SHA-256:
  b8de7861fd80b0e84bf18c664601e4a763d24188146efcd66638273a5c9e9a7d.
  Ignored local audit: build/pull-ios-ipa-audit.json.
- Native XCTest and signed-device copy
  import, cancel, storage-full rollback, scanning/playback, lock-screen and
  relaunch still require Apple/device execution. Provider parity and free-account
  signing/renewal limitations remain open; host success is not device completion.


## Pulled revision host verification (2026-10-30; Apple/device gates pending)

- Verified pulled revision 01df016 on Windows with shared D:/flutter, Flutter
  3.47.7 / Dart 3.13.5. No iOS implementation change in this commit.
- cargo test -p baka-local-library --lib: 87 passed, 1 manual benchmark ignored;
  cargo build -p baka-ffi succeeded; cargo test -p baka-ffi --lib local_library:
  58 passed, with two existing video_download test-helper dead-code warnings.
  Flutter tests used the freshly rebuilt Windows DLL.
- Python iOS host checks: 82 passed. Targeted Flutter analysis of the eight
  changed Dart source/test files passed. Full flutter analyze returned eight
  info-level findings in unchanged third_party/just_audio/lib/just_audio.dart.
- Thirteen Flutter regression files, including the three required navigation
  suites: 125 passed, 3 failed. queue_panel_test local-home case raises
  local_music_mobile_only; workspace_queue_panel_test narrow large-text selector
  misses hit testing, and its saved-online-queue case cannot find the tap target.
  Whether these failures predate 01df016 has not been established. This is not
  an all-green verification. Host log: build/pull-verification-tests.log (ignored).
- Native Swift/Xcode build, XCTest, signed-device copy import, cancellation,
  storage-full rollback, scanning/playback, lock-screen and relaunch remain
  unverified here. Existing provider parity and free-account signing/renewal
  limitations remain open. Next: resolve the three host regressions and execute
  the pending Apple/device acceptance gates.


## Optional copy import (2026-10-30; implemented, Apple/device verification pending)

- Added iOS-only Copy music into app in Music > More and Manage music directories.
  Directory authorization remains available. The UI explains additional storage.
  The native picker selects multiple audio files with asCopy=true. Coordinated
  copies run on the existing utility queue, stage outside the scan root and
  publish each batch by rename. Copy failures remove the staged batch; originals
  are never modified. Same-name files use separate subdirectories, without overwrite.
- Application Support/ImportedMusic stores persistent copies with file protection
  allowing access after first unlock. The existing Rust scanner/index/player is
  reused; a distinct source reference restores bindings without external grants.
  Rust directory relocation now accepts this exact reference, retaining identities
  when the app container path changes. Added a relocation regression test.
- Cancel changes nothing. Repeated selections currently create additional copies
  (no content-hash deduplication). Removing a source removes library records only,
  not copied bytes. Scan failure after a successful copy preserves files for rescan.
  Audio-only selection does not import external lyric sidecars or album folders.
- Validation: 82 Python iOS host checks passed; git diff --check passed. No Flutter,
  Dart, Cargo, Swift or Xcode tools are installed here; new Rust test, Flutter
  analysis and native build were not run. Requires signed-device file multi-select,
  cancel, storage-full rollback, scan/play, lock-screen and relaunch validation.
  Force termination during copying can leave an unindexed staging directory;
  progress/cancel during the copy and interrupted-staging cleanup remain follow-ups.



## Directory authorization review (2026-10-30; diagnosis still pending)

- Rechecked DocumentsPlugin's folder picker (`asCopy=false`), selection delegate,
  MusicDirectoryGrants security-scoped access, and current remote Info.plist.
  The open-in-place declaration is present in source; the user's installed IPA
  has not been inspected in this review.
- Apple's directory-access contract supports recursive original-file access and
  persisted bookmarks. Choosing the directory grants access; absence of a
  separate permission dialog does not establish failure. Copy import is an
  optional product path, not an iOS requirement or a demonstrated fix here.
- The existing diagnostic summary records presentation followed by cancellation,
  with no accepted selection. No new device logs were supplied in this turn.
  Distinguish a local downloaded subfolder from iCloud/third-party providers,
  and pair Open interaction with selected/grant/scan events in the same build.
- Source/documentation review only; no picker behavior change, Apple build,
  device verification, or confirmed root cause. Official reference:
  https://developer.apple.com/documentation/uikit/providing-access-to-directories

## iOS open-in-place declaration (2026-10-29, implemented; device result pending)

- User clarifies that no permission prompt appeared and interaction continued in file browsing. That does not establish the final cancellation gesture. Folder authorization normally accompanies the selected security-scoped URL; a separate permission sheet is not required for a successful selection. The supplied log still has no accepted selection callback, so dc22c89 has not been shown to resolve this incident.
- This commit sets LSSupportsOpeningDocumentsInPlace=true to declare the original-document access that the asCopy=false music-folder picker already uses. Apple defines the key as whether an app may open originals from a file provider (https://developer.apple.com/documentation/bundleresources/information-property-list/lssupportsopeningdocumentsinplace). This corrects a missing manifest declaration, not a proven diagnosis that the missing key caused this device's Open failure. It introduces no music copy, iCloud entitlement, file-sharing exposure or alternative presentation style; those changes would confound the next comparison.
- Validation: all 82 iOS host script/package checks pass and git diff --check passes. The existing shell contract continues to reject UIFileSharingEnabled. No extra implementation-mirroring test was added for a single Boolean declaration. The next test IPA must be inspected for the declaration and tried with a fully downloaded local subfolder; success requires selected -> grant_ready -> scan_started followed by actual browsing/playback. Apple build and device results for this declaration remain pending, along with native XCTest, provider parity and free-account signing/renewal gates.

## Instrumented picker device log (2026-10-29, selection callback absent; incident unresolved)

- Inspected all 29/29 entries in the newly supplied diagnostics export. Header reports BakaMusic 0.4.4+7, release, iOS Version 26.7.2 (23H128). New native/Dart picker diagnostics are present, but the header has no source commit or signing-tool identity, so the exact installed IPA is not independently identified. No raw logs, user paths or device identifiers are stored in the repository.
- Both attempts contain exactly picker_requested -> native presented -> native cancelled -> picker_cancelled. First cancellation occurs 4.922 seconds after request (Dart completes at 4.932s); second occurs at 123.035s (Dart completes at 123.038s), with background/foreground lifecycle events while pending. There are no selected/duplicate_selection/invalid_selection, grant_started/grant_step/grant_ready/grant_failed, bind_scan or LocalImport events, and no ERROR entries. This establishes that the instrumented delegate accepted cancellation and no selected directory entered admission/scanning in this export; it does not establish which user gesture or provider condition caused that result.
- The selected-then-dismissed completion race guarded in dc22c89 is NOT observed in this evidence. Do not describe that change as resolving the reported device failure. The failure is currently narrowed to selection before grant processing; native bookmark persistence, Rust scanning and playback have no execution evidence in these two attempts. No signing error is present; that alone does not prove all re-signing configurations are valid.
- Rechecked Apple's folder picker contract and opening initializer: folder + asCopy=false remains the documented directory-access approach (https://developer.apple.com/documentation/uikit/providing-access-to-directories and https://developer.apple.com/documentation/uikit/uidocumentpickerviewcontroller/init(foropeningcontenttypes:ascopy:)). Apple documents a selection callback for confirmation and a cancellation callback for Cancel. A maintainer-reproduced iOS 26 folder-picker hang exists in a-shell issue 960 (https://github.com/holzschu/a-shell/issues/960), still open when inspected; its conditions/provider differ and it supplies neither a verified fix nor this app's root cause. No speculative presentation/entitlement/copy-mode change is made from that report.
- Asked whether the user manually cancelled after Open failed, or whether Open itself automatically exited. That distinction remains pending. Next evidence should pair the instrumented build with the exact failing interaction and Files location/provider; independently try a fully downloaded local subfolder and iCloud folder to distinguish provider-specific behavior. Do not reset/reinstall/delete the library as a diagnostic step. Copy-import remains a separate proposed delivery path and would still depend on file selection. Validation: full log/source/API review, timestamp/event reconstruction and git diff --check. This commit records investigation only; native XCTest, successful signed-device authorize -> browse -> play, provider parity and free-account signing/renewal gates remain open.

## iOS-only test IPA build (2026-10-29, Apple build/package verified; device verification pending)

- User requested push and an iOS test package only. Source dc22c89 was pushed to origin/main. Standalone workflow_dispatch run [40861813796](https://github.com/Zencok/BakaMusicFlutter/actions/runs/40861813796) succeeded in 7m34s for exact source dc22c8946726fa0212eacd7f4e373dc55ae26038, with include_intel_simulator=false. Version remains 0.4.4+7. No Android build, version tag or GitHub Release was triggered.
- [IPA artifact ios-unsigned-0.4.4+7-5-1](https://github.com/Zencok/BakaMusicFlutter/actions/runs/40861813796/artifacts/12891718963) contains BakaMusic-0.4.4+7-unsigned.ipa and SHA256SUMS (14-day retention). IPA is 18,766,874 bytes; SHA-256 is 360180087363bd6104ddb7707ea8ba1440f1f1b747d6931679cf774eab458726. Downloaded locally under ignored build/ios-test-40861813796/ and verified hash against SHA256SUMS and manifest. IPA Info.plist confirms cc.baka.music, version 0.4.4/build 7; manifest confirms sourceDirty=false and requiresUserSigning=true.
- macOS ARM64 runner: Xcode 26.3 (17C529), iPhoneOS/iPhoneSimulator SDK 26.2, Flutter 3.47.7/Dart 3.13.5, Rust 1.99.0, CocoaPods 1.17.0, Python 3.13.15. CI passed host contracts, locked dependencies, full lib/test analysis, path tests, Rust device/ARM64 simulator slices, production Swift/Flutter Release build, ABI audit and unsigned IPA packaging. Archived build manifest confirms native renderer disabled and all 45 active ABI symbols. [Diagnostics artifact](https://github.com/Zencok/BakaMusicFlutter/actions/runs/40861813796/artifacts/12892875208) retains build logs, manifest and resolved lockfiles.
- This supplies actual Apple compilation/linking evidence for the picker fix dc22c89, superseding its earlier host-only build status. The workflow does NOT execute Runner XCTest or simulator/device interaction. The five new native XCTest cases, valid user signing, recorded folder Open -> added source -> browse/play, provider folders, cancel/retry and relaunch remain unverified. Existing iOS parity and free-account expiry/renewal limitations remain open. This commit records the result only; the downloadable IPA source remains dc22c89.

## iOS picker completion fix (2026-10-29, implemented; Apple/device verification pending)

- This commit addresses the existing P0 authorize-folder -> browse -> play failure journey. A request-owned Swift completion retains controller identity, accepts selection only once and keeps its result pending through asynchronous grant work. Dismissal/cancellation after selection cannot erase that result; old controllers and duplicate callbacks cannot complete a replacement request. Grant errors still reach the existing visible error/retry UI. Empty/multiple URL music selections now fail explicitly instead of appearing cancelled. Genuine cancellation preserves the library. No music copying, source retargeting or signing capability change is introduced.
- Added exportable IosMusicDirectory diagnostics for requested/presented/selected, dismissal/cancellation, scope/directory/bookmark/persistence/publication stages, response validation and bind/scan start. LocalImport records phase transitions and counts through later completion/error. Request counters correlate native and Dart events; finished-request events are ignored. Native errors expose only the grant stage, allowlisted domain and numeric code. Paths, filenames, bookmarks, provider descriptions, raw errors and signed URLs are excluded at the producer/adapter boundary.
- Added five native XCTest cases for accepted selection surviving dismissal/cancellation, old/duplicate callbacks, exactly-once error completion, reentrant completion and grant-stage reporting. These have NOT executed on this Windows host; no Swift/UIKit compilation, Apple linking, simulator or self-signed device success is claimed. The callback ordering in the supplied recording remains unproven, so this fixes the identified code-level completion vulnerability without claiming the user's incident is closed.
- Windows validation: D:/flutter/bin/flutter.bat test --no-pub across ios_music_directory, ios_music_directory_removal, local_import_controller, local_music_session, local_music_view, local_source_management_page, backup_file_service and external_document_inbox passes (63). Includes three new diagnostic privacy/error/retry tests and existing UI cancellation/failure/retry checks. Required navigation regressions app_page_transitions_test.dart, secondary_navigation_test.dart and adaptive_detail_workspace_transition_test.dart pass (24). Targeted Dart analysis reports no issues; python -m unittest discover -s scripts -p 'test_ios*.py' passes (82); git diff --check passes.
- verify-change / verify-security scripts ran using unmodified copies under a temporary CommonJS package because the installed skill's parent package forces ESM. The generic scanners do not classify the changed Swift/Dart code adequately (security scan covered two other files), so their pass is not code-security evidence. Manual review covered callback ownership, balanced grant access, data preservation, event field allowlists and absence of private values in exported diagnostics; existing directory authorization/Rust admission policies remain intact.
- Next required evidence: Apple build and native XCTest, then install the matching self-signed IPA and repeat local-folder Open -> directory appears -> songs browse/play, followed by cancel/retry, provider folders and relaunch. Export IosMusicDirectory/LocalImport logs if it still fails: presented without selected identifies the picker boundary; grant_failed or bind_scan_failed identifies later stages. Existing iOS parity, provider/device acceptance and free-account expiry/renewal limits remain open. Source design and implementation plan are synchronized in this commit.

## iOS picker recording review (2026-10-29, failure journey observed; root cause pending)

- Reviewed the user-supplied 47.16-second recording (588x1280), including half-second frames around picker exits. The in-app add-directory entry presents the system Files picker. On My iPhone, the local music folder and its two audio entries are visible; audio entries are dimmed, consistent with folder-only selection. The user reports tapping Open without a source being added. The recording shows repeated returns to the empty local-audio page, transient processing text, a disabled current-directory menu item and an empty source-management page. It does not prove a selected URL reached the native delegate, nor establish signing as the cause. Do not retain the private recording path, frames, filenames or unrelated personal Files entries in the repository.
- This narrows the earlier missing-listing report: directory browsing is available in this recorded journey. Confirmed failure is lack of a usable added source after the attempted selection. No visible settled failure message was identified in the sampled returns. Current UI shows a generic error for thrown add failures, while a null picker result returns false from chooseAndScan and its caller discards that boolean; cancellation therefore completes silently. This is consistent with the observed UI but does not prove which callback ran on the reported build.
- Source review identifies a separate candidate race: didPickDocumentsAt dispatches asynchronous grant work, while documentPickerWasCancelled and presentationControllerDidDismiss unconditionally finish(nil), clearing musicSelection and dropping any later worker completion. The code permits that ordering; whether UIKit emitted it in this recording is unverified. Do not describe this candidate as the reproduced root cause or claim a fix from a guard alone. Underlying scope/bookmark/publication errors are still collapsed into music_directory_access.
- Next bounded fix/diagnostic work should distinguish picker presented / selected URL count / cancellation / dismissal / native grant stage / Dart bind and scan outcomes, with an operation identity and no user paths, filenames, bookmark bytes or signed URLs. Cover selected-then-dismissed versus actual cancellation and late callbacks in a native state-machine test, then validate the exact self-signed build on a downloaded local folder. This blocks the existing P0 authorize-folder -> browse -> play journey; it is not a new P0 expansion. Copy import remains a product recommendation, not a demonstrated remedy for a lost picker result.
- Review only: no runtime behavior changed, no Apple build or device reproduction performed. Source/video review and staged diff whitespace validation completed. Existing iOS parity, provider/device acceptance and free-account signing/renewal limitations remain open.

## iOS directory access / managed-import assessment (2026-10-29, assessment complete; device root cause pending)

- Reviewed DocumentsPlugin.swift, MusicDirectoryGrants.swift, ios_music_directory.dart, Info.plist and the current Files design/plan. The music picker requests only UTType.folder with asCopy=false. Selection requires a security scope and a readable directory, persists a bookmark, then binds/scans through the shared local session. No directory-picker configuration defect or signing root cause is established by this source review.
- Apple documents folder selection, recursive access, security scopes, file coordination and bookmarks as standard UIKit behavior (https://developer.apple.com/documentation/uikit/providing-access-to-directories and https://developer.apple.com/videos/play/wwdc2019/719/). Assessment: unsigned packaging followed by valid user signing does not by itself explain inability to select a folder. Do not equate Files picker access with the app owning an iCloud/CloudKit container. A particular signing tool's modifications and changes of Team/Bundle ID still require comparison on the actual signed IPA; saved authorization must be rechecked after identity changes.
- Distinguish failure before picker confirmation (location/provider or folder-selection support, UI/build identity), after confirmation (scope/admission/bookmark/scan), and after relaunch (restored authorization). musicWork currently collapses underlying errors into music_directory_access; existing user diagnostics cannot isolate these stages. No actual signed IPA, Apple build, XCTest or device reproduction was examined in this assessment.
- Product recommendation, NOT implemented or an approved policy migration: make explicit iOS managed audio import the default (multiple files copied into durable app storage), retain external-directory linking as an optional path, and preserve existing grants, track identities and collections. Folder copying alone still needs folder selection and access; multi-file import is the useful alternative when a provider cannot grant a folder. Cloud files still need provider materialization during import. Keep the Android original-file/no-copy policy unchanged.
- A future managed-import change must include durable storage rather than temporary picker copies, capacity/progress/cancellation and partial-failure handling, duplicate policy, relative sandbox paths, adjacent lyrics/artwork and original retention. Prefer Rust for import/index/deduplication policy, Swift for UIKit/security-scoped IO and Flutter for shared UI. Explicitly disclose storage use, independent copies, uninstall data loss and backup/export. Current Info.plist does not expose Documents with UIFileSharingEnabled/LSSupportsOpeningDocumentsInPlace; this is a separate future Files-transfer feature, not proof of the external-picker bug.
- Immediate acceptance evidence: compare a downloaded local folder in On My iPhone with iCloud/third-party locations on the same build/signature; capture the in-app action through picker confirmation and scan; record OS, app/build, provider and signing-tool version without credentials or user paths. Then test relaunch and same-identity renewal separately. Existing Apple/device, iOS parity and free-account expiry/renewal gates remain open. Validation for this documentation-only assessment: source/API review and git diff --check; no runtime fix or device success claimed.

## 0.4.4+7 mobile build (2026-10-26, pushed; CI queued)

- Version commit e97e53a is pushed to origin/main. [Mobile release run 40302158666](https://github.com/Zencok/BakaMusicFlutter/actions/runs/40302158666) is queued for that exact commit. Version gate reports build=true/version=0.4.4+7; local mobile CI tests pass (19) and iOS script tests pass (82). No successful Apple build, packages or published release is claimed yet.
- Version advanced from 0.4.3+6 to 0.4.4+7. The main-branch version change triggers the shared Android/iOS release workflow, including unsigned iOS IPA packaging and GitHub Release publication after both jobs succeed. No duplicate tag/manual dispatch is needed.
- Includes the committed iOS Files coordination, provider wait cancellation, directory relocation and consumer-owned security scopes, plus prior playback fixes. Apple build/native/device acceptance remains pending until actual CI/device results exist; existing provider and free-account signing/renewal limitations remain.


## iOS directory relocation and scope ownership (2026-10-26, implemented; awaiting Apple verification)

- This commit adds local-library schema v12 and durable authorized directory roots. OS-resolved bookmark relocation rebases asset locators and parent paths in one Rust transaction, reindexes directory-dependent albums and invalidates old scan generations/replays. Track/asset IDs, favorites, playlists/order and metadata remain intact. Repeated binding is idempotent; multi-page/overlapping paths and SQL/schema failures are covered. No original file is moved, copied or deleted by the app. Existing v11 roots bootstrap from the native bookmark's original path.
- Swift publishes its resolved security-scoped NSURL directly to Rust through two native C calls; pointers/bookmark bytes never enter Dart. Rust checks native grant ID/path before iOS binding. Temporary native probe scopes balance before returning. Rust consumers share scopes around scans, metadata, prepared/installed playback and individual encoded/AC-4 Range workers. The final consumer closes access immediately. Failed starts release their slot; refreshed URL capabilities apply to later opens. Up to 256 saved registrations and 32 simultaneously active scopes are supported without evicting live readers.
- Persistent removal revokes future scope starts, while already-installed playback/read owners may finish. Source replacement/abandoned preparation immediately removes its original/fallback tokens and releases its scope pin; in-flight workers retain independent pins. Player disposal releases the installed pin after native player teardown and rejects late loads. Proxy TTL entries retain capability tickets, not open scopes. Pause/stop intentionally retain the installed source. Native bookmark-owner destruction revokes its publications.
- Windows / Rust 1.99.0: local-library tests pass (86, one manual timing test ignored), coordinator/scope tests pass (9), proxy regressions pass (19), FFI local-library tests pass (58) and native-scope ABI test passes (1). Native DLL builds. Flutter regressions pass (54 across 11 files), plus the new player-disposal case passes with the four existing iOS AC-4 cases (5). Actual C ABI tests move a real directory, reopen the DB, resolve the new original URI, retain favorites/playlist and reject the old scan; fake-player results are not AVPlayer proof.
- Targeted Dart analysis has no issues. iOS build/script contracts pass (82); the production ABI inventory now audits native Swift calls as well as Dart and checks 45 symbols. Strict library Clippy passes for original-io/local-library; original-io host tests and production iOS ARM64 Clippy pass. A broader local-library test Clippy run still encounters an unchanged cloned-ref warning in tests.rs; FFI test builds emit two unchanged video_download test-helper warnings. Generic security scanners recognize zero Swift/Rust files; manual review covered path components, native-pointer lifetime, grant matching, transactional rollback and scope release/revocation.
- Added Apple XCTest for bookmark move/reselection, more than 32 saved grants, temporary scope balance and cleanup persistence ordering. These have NOT run here. Full Apple application/XCFramework linking, native XCTest, sandbox start/stop behavior and real local/iCloud/third-party provider acceptance remain pending. Bookmark moves the OS cannot resolve are not guessed; folder route keys remain path-derived, and physically moving an active original may require reloading playback. Cloud residual-marker/provider limits and free-account signing/renewal remain visible. This closes the two requested implementation gaps, not the Apple/device release gates.


## iOS coordinated provider roots (2026-10-26, implemented; awaiting Apple verification)

- This commit removes the blanket rejection of readable ubiquitous/iCloud directories. The selected security scope is still required; Rust now owns coordinated directory/media reads and may ask the provider to materialize logical URLs. Native readable-directory checks remain. No application music copy or cloud synchronization engine is added.
- A provider error, 30-second coordination timeout, remaining SF_DATALESS or legacy .icloud marker still fails the scan before missing-file reconciliation. Indexed membership/favorites/playlists are preserved. Legacy marker filenames are not guessed/renamed into original URLs; providers must expose readable logical entries, or the user must make originals available in Files before retrying. This is a bounded provider attempt, not universal cloud-provider compatibility.
- Windows: existing iOS adapter/removal/materialized-directory regressions pass (21); iOS script/build-contract regressions pass (81). Native source review confirms the ubiquitous flag alone no longer rejects a folder. Swift/UIKit compilation, native XCTest, iCloud/third-party provider download/cancellation and real background/relaunch playback have NOT run on this host.
- Remaining release gate: full Apple application/XCFramework build and native/device acceptance of the accumulated local commits. Root relocation with preserved indexed identity and active-scope eviction remain explicit implementation limits (moved roots fail safely; 32 saved/active scopes remain retained until the owner closes). Free-account signing/renewal limits remain unchanged. Do not advertise universal Files or release readiness from host checks.


## iOS provider wait cancellation (2026-10-26, implemented; awaiting Apple verification)

- This commit adds a single idle-sleeping Rust watchdog for pending Foundation coordination (30 seconds, 64 waiting operations). Encoded original and local AC-4 Range workers signal abandonment when their HTTP receiver closes. Entry refuses expired/cancelled accessors; executing reads retain their existing cooperative cancellation. Arbitrary blocking filesystem I/O cannot be forcibly interrupted.
- Foundation coordination stays on its reader thread. A private retained cancel-only handle shares only the cancel() method explicitly documented by Apple as callable from any thread. State serialization prevents cancellation from revoking an entered accessor; repeated cancellation covers suspension between registration and the actual Foundation call. No general Send/Sync coordinator API is exposed.
- Rust 1.99.0 / Windows: coordinator tests pass (2), proxy regressions pass (19). Coordinator strict Clippy passes on the host (including tests) and aarch64-apple-ios; production Apple Rust code type-checks. These do not verify Foundation cancellation timing, File Provider behavior, framework linking or device playback.
- Next: cloud placeholder admission, explicit root relocation and safe security-scope lifecycle. Existing ubiquitous-root rejection, residual placeholder guard, native scope cap and signing/renewal limitations remain. Historical sections below describe earlier commits, not current capability.


## iOS Files coordinated original reads (2026-10-26, implemented; awaiting Apple verification)

- This commit adds an internal Rust Foundation coordinator. Original directory steps, metadata/tags, lyrics/artwork, local AC-4 probes/PCM and encoded original playback read within synchronous accessors. No music/PCM copy is created. Same-file nested reads reuse coordination; redirected paths fail rather than silently moving indexed identity.
- iOS local system playback receives unchanged encoded bytes over bounded loopback Range responses, with registered size/mtime checks and cancellation after the accessor starts. The system decoder is still first; Rust AC-4 remains lazy. Prepared/installed source leases retain both candidates across the proxy TTL and release abandoned preparations or replaced sources. Pause/stop retain the installed source; engine teardown releases final ownership. Host cancellation tests verify worker slots return.
- Windows / Rust 1.99.0: local-library tests pass (81, one manual test ignored), FFI local-library tests pass (58), proxy tests pass (19), coordinator test passes (1), native DLL builds; targeted Flutter tests pass (12), including an actual C ABI original-file Range and source replacement. Targeted Dart analysis has no issues. The production coordinator crate and Objective-C bindings type-check for aarch64-apple-ios. This is not full Apple linking, XCTest, simulator or real provider/device proof.
- Module structure validation passes; its generic scanner misses inline Rust tests and English documentation headings, manually reviewed. Strict proxy Clippy remains blocked by an unchanged relay.rs collapsible-if warning (and dependency warnings without --no-deps); no new original-reader warning was emitted. Apple application/device verification remains pending.
- Next: provider-wait cancellation/cloud hydration, explicit directory relocation and proven safe scope eviction. Existing ubiquitous-root rejection, residual placeholder failure, 32 active/saved-grant cap and free-account signing/renewal limits remain visible. File length/mtime checks do not claim atomic content identity.


## iOS Files materialization boundary (2026-10-26, implemented; awaiting Apple verification)

- This commit keeps materialization/admission policy in Rust. iOS directory grants reject known .icloud entries before hidden/non-audio filtering, including placeholder subdirectories; Apple metadata flags reject SF_DATALESS before descent/admission. Original asset/ancestor resolution and iOS lyric path checks use the guard too. Ubiquitous roots remain rejected; provider coordination/hydration is not implemented.
- Native directory admission now distinguishes invalid audio from I/O failure. Permission/read/seek errors or changed iOS observations fail the scan instead of silently skipping files and completing missing-file reconciliation. Existing tracks/favorites/playlists remain intact; prior partial batches may have added observations. Recovery uses a fresh rescan and preserves source/path identity. Existing non-iOS directory exclusion/admission behavior remains covered by regressions.
- Windows / Rust 1.99.0: local-library tests pass (81; one manual timing test ignored), local-library FFI tests pass (58), and the native DLL builds. With that rebuilt DLL, Flutter original-directory/iOS grant/removal regressions pass (22), including real C ABI placeholder failure, retained favorite/playlist and recovery. Targeted Dart analysis has no issues; unchanged iOS C ABI inventory checks 43 symbols. Local-library Clippy is clean; FFI Clippy reports 55 warnings, none on added diff lines (not a claim that the whole crate is warning-free).
- Installed the Rust 1.99.0 iOS ARM64 standard library and type-checked the exact production metadata helper for aarch64-apple-ios. This isolated Rust metadata compilation is NOT a full Apple app/XCFramework build, simulator run, or device/File Provider proof. Temporary artifacts and the backed-up/rebuilt Windows DLL are excluded from this commit.
- Next: Xcode/Apple native tests and actual local/cloud-provider behavior, coordinated reads/downloads and safe scan/playback scope eviction; directory relocation and existing free-account signing/renewal limits remain open. Point-in-time checks do not close stat/open races or cover all provider placeholder schemes. The detailed boundary is in docs/design/local-music/IOS_FILES_DESIGN.md.


## iOS Files grant cleanup (2026-10-26, implemented; awaiting Apple verification)

- This commit adds persistent bookmark cleanup after committed native source deletion and full startup reconciliation. Offline/permission-required sources are retained; all database pages must succeed before pruning. Removed/abandoned references cannot be recreated by the bookmark store. No original media, queue or installed audio source is deleted or replaced.
- Cleanup checks for re-registered references, in-flight picker/import operations and changes during the source snapshot. A concurrent/new selection defers cleanup instead of losing its grant. Native cleanup failures and post-delete DB errors defer cleanup to the next open; actual DB deletion failures cannot invoke grant removal. Existing Android adapters retain their original behavior.
- Persistent bookmark deletion does not stop already-open security scopes. AVPlayer/AC-4 reads and scans may outlive source removal; scopes stay with the native owner until a proven safe consumer boundary exists. The 32-active-scope cap also applies to newly restored offline grants. This commit closes bookmark pruning, not playback-aware scope-slot eviction.
- Windows / shared Flutter SDK: 20 iOS adapter/removal tests pass, including actual Rust C ABI deletion/tombstone ordering and failed/repeated cleanup. Android document/session regressions pass (12), and shared local-library C ABI regressions pass (5): 37 distinct Flutter tests. Targeted analysis has no issues; iOS build/shell script tests pass (35 + 16); 43 unchanged C ABI symbols check. Three new Apple XCTest cases cover persistent cleanup, scope retention, idempotence and write-failure rollback but have NOT run here. Manual diff/authorization review passes; the generic scanner recognizes zero Swift files and provides no Swift security evidence.
- Next: Xcode/XCTest and actual removal/relaunch/background playback evidence; finer scope eviction with player/decoder quiescence, File Provider coordination/hydration and root relocation. Existing iOS/AC-4 parity and free-account signing/renewal limits remain open. Implementation is not Apple/device verification.


## iOS Files original-source library (2026-10-26, implemented; awaiting Apple verification)

- This commit adds a shared local runtime and iOS Library entry using the existing music/collection UI, Rust original-file scanner, metadata/lyrics/artwork resolver and player. Android retains its runtime; normal iOS startup stays online. Explicit local startup is now accepted on iOS without duplicating the local UI.
- Files folder selection uses asCopy=false. Native minimal bookmarks are protected and excluded from backup; only opaque grant references enter Dart/Rust storage. One serial worker owns bookmark I/O and application-lifetime security scopes. Duplicate picks balance extra scopes; cancellation/stale picker completion cannot publish a new selection. No music or complete PCM copies are created.
- Restore only verifies/rebinds saved sources; it never prompts, scans or autoplays. Reads recheck authorization; permission loss/offline roots preserve indexed records and generation checks, while recovery rebinds before reading. Existing removed sources cannot be resurrected from saved bookmarks. The current path adapter rejects ubiquitous iCloud roots; it is not complete File Provider support.
- Windows / shared Flutter SDK: 10 iOS grant-adapter tests and 19 Android/session regressions pass; three required navigation suites plus local music/workspace UI pass (64). Targeted Flutter analysis has no issues. iOS build-script/shell tests pass (35 + 16), and 43 unchanged C ABI symbols check successfully. Three Apple-native grant XCTest cases are added but have NOT run here. Manual authorization/privacy/diff review passes; the generic security scanner recognizes no Swift files and supplies no Swift security evidence.
- Scope and remaining work are in docs/design/local-music/IOS_FILES_DESIGN.md. Pending: Xcode compilation and XCTest, actual Files/local playback, provider coordination/hydration, source relocation, bookmark pruning and playback-aware scope eviction (current limit: 32 saved/active grants), reboot/background/locked access. Other iOS parity, AC-4 device evidence and free-account signing/renewal limits remain open. Implementation is not device-verified completion.


## AC-4 MP4 timeline (2026-10-26, implemented; awaiting Apple verification)

- This commit extends the native Rust fallback to version-0/1 edit lists with one rate-1 media segment and an optional leading empty edit. Movie and media scales stay separate; integer sample boundaries drive WAV duration, fact/data sizes and Range output. Initial-iframe pre-roll preserves decoder history across trimmed samples.
- Leading silence is generated in bounded chunks and silence-only ranges do not read/decode media. Original local files remain untouched; authenticated HTTP headers and system-first/lazy-fallback selection are preserved. Repeated/multiple media segments, non-unit rates, variable frame timing and fragmented MP4 remain unsupported; long seeks still replay from the initial iframe.
- Windows / Rust 1.99.0: all 15 proxy library tests pass, including eight AC-4 tests; the eight AC-4 tests also pass in Release. Coverage includes actual cropped PCM, fractional movie-scale boundaries, header/gap/audio/EOF reads, backwards/concurrent Range, authenticated remote edits, bounded silence and invalid/overflowing edits. FLAC/Vorbis/workspace integration regressions pass (26; two external-fixture tests ignored). `cargo check -p baka-ffi --locked` passes. Staged diff/document review passes. Clippy has no new warning; the pre-existing relay.rs collapsible-if warning remains.
- The earlier identity-only MP4 limit below is superseded by this commit. Apple compilation, AVPlayer WAV acceptance and real playback/seek remain unverified on this Windows host. Next: Apple build/XCTest/device playback, long-seek cost and iOS Files original-source runtime. Other iOS parity work and free-account signing/renewal limitations remain open.


## Native playback parity (2026-10-26, implemented; awaiting Apple verification)

- This commit adds native Darwin playback observations and an up-to-date gap matrix in `docs/IOS_ANDROID_PARITY.md`. Enabled item-track format descriptions load asynchronously; source changes/reset/disposal reject stale metadata. Ambiguous sample formats remain unknown.
- The shared details sheet distinguishes encoded source facts, Rust intermediate PCM, and iOS audio-session output. AVPlayer is identified as a backend, not a verified decoder name. Session rate/channels/port categories do not claim bit-perfect output or actual spatialization. AC-4 float32 PCM no longer fills encoded source bit depth.
- Playback failures can record native player/item state, file/remote/loopback source kind and bounded NSError domain/code chains. Native observations exclude URLs, paths, headers, NSError descriptions, device names and IDs. Logging is generation-checked and cannot replace playback errors/retries or poll continuously.
- Windows host checks: playback-details/quality/compatibility/AC-4 regressions pass (32); localization/details/iOS-route/late-AC-4 checks pass (33); targeted Flutter analysis has no issues. iOS ABI inventory checks 43 unchanged symbols; Apple build-script tests pass (35). Two Apple-native XCTest cases cover format facts and error privacy/reset but have NOT run on this Windows host.
- Next: Xcode build and XCTest, actual route/output and failure logs on Apple hardware. Then AC-4 timeline/container/long-seek expansion and iOS Files original-source library integration. URLSession background download recovery and real background/interruption journeys still need Apple evidence. Existing iOS parity and free-account signing/renewal limitations remain open.


## AC-4 native playback (2026-10-26, implemented; awaiting Apple verification)

- This commit adds iOS system-first AC-4 fallback through the existing Rust loopback PCM transport. Original HTTP(S)/decrypted MP4 and local file sources try AVPlayer first; Rust decoding is initialized only when an identified AC-4 format/decoder failure selects the fallback.
- Rust owns bounded raw/MP4 indexing, float32 decoding, speaker-mask WAV headers, HTTP Range/HEAD, seek pre-roll and cancellation. Original local files remain in place; no complete PCM file or Dart PCM copies are introduced. Native headers and workspace permits remain bound across the decoder chain.
- Load-time and late first-frame failures retry once, retaining position and current playback intent. Pausing/interruption during replacement and stale track changes cannot autoplay or publish the old source. Darwin errors preserve network/protected/interruption causes; a failed AVQueuePlayer is recreated before loading again.
- Windows / Rust 1.99.0 host validation: AC-4 proxy tests pass in debug and Release (5), including actual PCM equivalence, local/raw/MP4/authenticated HTTP, seek/concurrency/cancellation, lazy decoding, malformed input and workspace revocation. FLAC/Vorbis/workspace regressions pass (26; two external-fixture tests ignored). Flutter compatibility/late-fallback/iOS audio-event tests pass (11); targeted analysis has no issues. Apple build-script/CI contracts pass (55), and the unchanged C ABI inventory checks 43 symbols. Clippy reports no new AC-4 warning; the existing relay.rs collapsible-if warning remains.
- Implemented is not device-verified: this Windows host cannot compile/link the Apple XCFramework or run AVPlayer. Next: Apple Release build, simulator/device acceptance of float PCM WAV, local/remote/CENC playback, long seek cost, lock-screen/background controls, wired/Bluetooth route changes and interruption recovery.
- Transport limits: non-fragmented MP4 with constant timing and identity/no edits, raw sync-framed AC-4 with an initial iframe, fixed layouts up to eight channels and RIFF size limits. Seeks replay from the initial iframe to preserve exact overlap/QMF history, so long seeks cost extra CPU/network I/O. Object-coded/A-JOC and ACPL real-stream evidence remain incomplete. Existing iOS parity and free-account signing/renewal limitations remain open.


## 0.4.0+3 发布（2026-10-20，已推送；CI 排队中）

- 版本提交 `daa0143` 已推送 origin/main；[mobile-release 39450970084](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39450970084) 已进入队列。版本门禁识别 `0.4.0+3`，`test_mobile_ci.py` 14 项与 `test_ios_ci.py` 4 项通过；尚未确认 Apple 构建与 Release 产物完成。

- 用户授权推送 GitHub 并发布新版本；应用版本从 `0.3.5+2` 更新为 `0.4.0+3`，构建号递增以保持升级顺序。随 main 版本变更触发既有 mobile-release 流程，由 CI 构建 Android/iOS 并生成 Release；构建成功前不视为包已发布。
- 包含本轮网络读取、LX 探测、入口 I/O 取消、元数据字段保护与歌词消费者生命周期修复。已完成的本机回归见下节；Apple CI 构建结果与真机弱网验证仍待确认，原有 iOS parity 欠账及免费账户签名/续签限制保留。

## 验证失败项修复（2026-10-20，本机回归通过；待 Apple/真机验证）

- 本提交修复 QuickJS 调用唤醒竞态：从获取 context 锁之前就登记调用并使用多消费者唤醒器；执行 pending job 等待锁期间可能已消耗唤醒，进入等待前复查结果和唤醒序号，避免有进展却继续休眠。没有提高现有超时或改变请求取消边界。新增 32 轮并发入口/查询/取消交错回归，切歌测试超时提供具体 resolver 序号诊断。
- 两项 document_tree 失败源于旧 Cargo 构建产物：`cargo clean -p baka-local-library` 后重编译，10 项全部通过，无业务代码修改。随后遇到系统 TEMP 空间不足导致 FLAC 标签测试和 Dart 编译失败，仅为本轮进程设置 `artifacts/test-temp` 后通过；未删除用户临时文件或修改系统环境。
- Windows / Rust 1.99.0、共享 `D:\flutter`：重建并复制根目录 DLL；`cargo test -p baka-ffi --lib -- --test-threads=4` 322 通过、0 失败、5 忽略；`cargo test -p baka-plugin-host --test concurrent_entries --test entry_cancellation` 共 7 项通过。Flutter 生命周期/切歌三文件组合连续 5 轮共 15 项通过，随后原 10 文件完整串行组合 13 项全部通过。以上关闭本轮已列出的本机失败项，仍有原有 dead_code 警告。Apple 编译、真机弱网验证、既有 parity 欠账及免费账户签名/续签限制仍待执行，不能据此声称 iOS 真机性能改善已验证。

下方为修复前记录；本节结果取代之前的未关闭测试状态。

## 元数据字段保留及歌词取消修复（2026-10-20，已实现；验证仍有未关闭项，待 Apple/真机验证）

- 元数据字段保护已提交 `5f0503c`；本提交完成歌词生命周期修复和临时诊断日志清理。Windows / Rust 1.99.0：`cargo test -p baka-ffi lyric_request --lib` 7 项通过，metadata_request 6 项、playback 17 项通过；新歌词 socket 关闭/重试与元数据生命周期两文件串行 2 项通过；桌面歌词、蓝牙启动、下载歌词、切歌四文件共 5 项通过。8 个改动 Dart 文件 analyze 无问题，43 个公开 C ABI 检查通过。
- 显式网络诊断结果为原始字段全部保留、切歌后旧歌词入口取消且 socket 不再保留。成功缓存调整为每个不可变插件实例最多 32 条（原 Dart 为全局 32），按原始 permit 和完整参数隔离，空结果/错误不缓存；切歌只释放该消费者，最后消费者离开才取消底层入口。下载专用上下文与原始插件入口合同不变。
- 未关闭验证项：较大 Flutter 组合中，原有 metadata lifetime 测试仍间歇性在插件入口开始前等待超时（observed 0），单独/两文件运行通过，尚未定位，不能把组合验证标记为通过。本次组合有 7 项通过、1 项失败，桌面服务文件加载停滞后中止；其余四文件随后独立运行 5 项全部通过。全量 Rust 为 320 通过、2 失败、5 忽略，两项 document_tree 失败已用修复前二进制复现，不包含在本修复范围。
- 人工复核消费者引用、缓存隔离、失效 token 和发布检查；没有新增公开 C ABI、设备日志或凭据。质量扫描与 Clippy 的既有警告保留；安全脚本未识别 Rust 文件，不能作为 Rust 安全验证证据。下一步定位组合运行的入口调度间歇问题，并执行 Apple 编译及 iPhone/iPad 弱网切歌/歌词验证。本机测试不是 iOS 性能改善幅度或真机完成证据；原有 parity 欠账与免费账户签名/续签限制保持待办。

Implementation history below; the final status and validation results are recorded above.

- 开始修复 `c42174a` 记录的两处缺口。先将展示元数据合并放回 Rust，覆盖普通及播放 token 入口；随后为播放歌词提供独立消费者的选择 token/截止时间与共享请求生命周期。保留非播放消费者，Apple/真机验证仍待执行。
- 元数据部分本次提交已实现：bridge 用 `__musicInfo` / `__playbackMusicInfo` 获取 Rust 合并后的 Track，复用 `quality_request::merge_metadata`，保留 id/platform、非空 token 和每音质 hash/URL；通用插件 `getMusicInfo` 仍返回插件原始响应。Windows / Rust 1.99.0：metadata_request 6 项通过；Flutter metadata_enrichment / playback_metadata_lifetime / lx_plugin_routing 串行共 5 项通过，analyze 无问题，43 个生产 C ABI 检查通过。首次 Flutter 并行出现 lifetime 等待超时，单项及串行复查通过。歌词部分仍在进行，不能视作两处均已关闭。
- 歌词生产接线已实现，正在验证：预加载、播放页、桌面和蓝牙歌词通过当前原生 token 进入 `__playbackLyric`，30 秒整体预算含初始化/歌词补全重试；普通 bridge 消费者用 `__lyric`。Rust 按插件实例、完整参数和原始许可共享请求，每插件最多保留 32 个成功解析结果；空/错误不缓存，过期 token 即使命中缓存也拒绝。Dart 不再用 Future 缓存持有无消费者的请求，独立详情/下载消费者仍可保留共享工作。本地歌词继续直接读取；原始插件/下载专用入口合同不变。元数据和歌词复用弱引用共享请求工具，保持原有元数据 3 秒预算。

## 后续网络位点排查（2026-10-20，已复现两处，待修复）

- 本次提交只交付离线诊断与定位记录，生产行为未改动。诊断文件为 `test/diagnostics/network_followup_diagnosis_test.dart`，默认跳过，以 `--dart-define=BAKA_DIAGNOSE_NETWORK=true` 显式运行。它输出观察值，不把当前错误行为写成必须保持的回归断言，也不保存用户日志、真实 URL 或设备标识。
- 确认 Flutter 元数据浅合并仍会破坏原始取源字段：`RustBridge.getMusicInfo` 使用 `{...track.toPluginJson(), ...info}`，整项替换 `qualities` / `source`，并允许顶层 null 覆盖 token。此前修复的是 Rust 补全重试路径；本次诊断通过真实 bridge / FFI / 插件入口观察到 `originalPlayable=true`、`enrichedPlayable=false`，补全后的 qualityHash/sourceUrl/token 三项 retained 均为 false。补全 Track 被后续消费者复用时可导致取源失败或额外补全/回退；播放器当前首轮取源仍使用原始 track，不能据此认定每次首播都受到影响。
- 确认歌词预加载没有播放选择生命周期：`PlayerService` 独立发起 `getLyric(track)`，bridge 通过 worker isolate 调普通 `getLyric`，没有播放 token 或整体截止时间；插件单次 HTTP 仍有各自超时，并非 HTTP 完全无限等待。诊断令本地歌词响应体暂停，随后 `beginPlaybackRequest` 切换 selection，在 350 ms 观察窗口内得到 `socketRetainedAfterSelection=true`；补齐响应后旧歌词仍正常解析完成。窗口仅用来观察连接状态，不是实测额外耗时或 iPhone 提速数据。连续切歌时旧歌词请求可能继续占用网络，token 校验 UI 结果不能释放请求。
- 歌词请求由缓存、多处 UI、桌面/蓝牙歌词及下载等消费者使用，修复不能直接关闭 host 或全局取消同曲请求；应引入按消费者的取消/截止时间，并保留仍有使用者的工作。元数据合并应复用 Rust 的保留 identity/null/每音质字段合同，避免在 Flutter 再维护一套重型业务规则。
- Windows / Rust 1.99.0、共享 `D:\flutter`：显式运行诊断连续两次通过，两次均得到上述观察值；服务端使用 loopback 原始 TCP，释放响应后检查 Rust 歌词解析结果，清理连接和 listener。未执行新的 Apple 编译或 iPhone/iPad 网络测试；既有 iOS parity 欠账和免费账户签名/续签限制保持可见。
- 诊断文件 `flutter analyze --no-pub`、Dart 格式与 diff 检查通过；未携带 opt-in define 时确认仅跳过该手动诊断，不让常规测试依赖缺陷继续存在。既有全量本地扫描测试失败记录沿用上节，本次无生产变更，未重复全量构建。

## 播放元数据请求修复（2026-10-20，已实现，主机验证通过，待 Apple/真机验证）

- 本次提交修复定位提交 `34c4e60` 中的两处缺口。展示补全携带原生播放 token，通过已有 `baka_call` 的 `__playbackMusicInfo` 命令执行；Rust 在加载插件前拒绝旧 token，3 秒预算包含初始化等待，切歌或截止时间到达时丢弃此消费者。Flutter 保留原曲信息，不再用只结束 Dart 等待的 `.timeout` 代替原生取消。43 个生产 C ABI 不变。
- 每个不可变 `RegisteredPlugin` 实例持有元数据并发请求表，使用工作区原始 session/epoch 和完整参数区分请求；同 epoch 内已分别准入的 Stream 取源补全和 Plugin 展示调用可共享固定的 `getMusicInfo` 操作，仍逐消费者检查原始 guard、逐插件检查 lease 后发布。不同引擎、插件实例、参数或 epoch 不复用。表中仅保留 WeakShared；最后一个消费者离开时销毁入口 future、关闭其 HTTP/timer；详情页仍在等待时不取消共享工作。仅合并重叠请求，不缓存已完成结果或错误；歌词/评论/导入内部的专用补全仍遵守原合同，未宣称全局去重。
- 离线真实 FFI 诊断对比：同曲并发 `metadataCallsForOneTrack` 从 2 变为 1，取源保持成功；切歌后 `metadataSocketRetainedAfterSelection` 从 true 变为 false，旧展示入口返回 `Playback request superseded`。新增原生回归覆盖最后消费者在切歌/原生截止时间后关闭真实 HTTP body 连接、共享详情消费者继续成功、快速可播放 URL 不等待元数据、完整输入隔离、错误重试、旧 token 拒绝、managed 工作区跨能力共享与撤销/重新进入后的旧许可拒绝。socket 关闭窗口从原生调用返回后开始观察，避免把测试 runner 调度选曲命令的等待误计入关闭窗口；撤销/host shutdown 允许合法的错误竞态，但都不得发布结果。
- Windows / Rust 1.99.0：新增 metadata_request 6 项专项通过；原有 playback_tests 17 项通过。全量 `cargo test -p baka-ffi --lib -- --test-threads=1` 为 316 通过、2 失败、5 ignored；两项失败均在未改动的 document_tree 删除/扫描断言（tests.rs:278、523），修复前已构建的 `baka_ffi-2e5281a3d0ecd379.exe` 独立运行该组也复现相同失败（8 通过、2 失败），本提交未改动该功能。默认高并发全量首次另有原有 200 ms 调度断言及新增 socket 观察窗口失败；串行复查上述网络项通过，随后明确了新测试的关闭窗口和取消错误断言，不能声称默认全量零失败。
- `D:\flutter`：playback_metadata_lifetime、playback_switch_diagnosis、lx_plugin_routing、imported_lyrics、quality_resolver 共 8 项通过；修改的 Dart 文件 analyze 无问题。首次运行加载了仓库根目录的旧 ignored DLL，使用本次 `cargo build -p baka-ffi --lib` 产物刷新后通过。`python scripts/ios_ffi.py check` 检查 43 个生产符号通过。FFI clippy 完成，55 条既有库警告，新增 metadata_request 无诊断；测试编译保留两条既有 video_download dead_code 警告。
- verify-quality 扫描 69 个源文件通过（18 条既有 warning；新增测试一条长行 info），verify-security 对此 Rust 目录扫描 0 文件，未把这个空扫描作为安全证据；人工核对 admission/epoch/lease、锁顺序、弱引用与最后消费者释放，生产变更没有新增 unsafe/URL 日志。设计见 `docs/PLUGIN_ROUTING_PARITY.md`，变更与格式检查在提交前执行。没有 Apple 编译或新增 iPhone/iPad 网络证据，不能量化真实取源提速；既有 iOS parity 欠账及免费账户签名/续签限制保持可见。
- 最终测试夹具调整后，`cargo test -p baka-ffi --lib -- --test-threads=4` 同为 316 通过、2 项上述既有扫描失败、5 ignored，新增网络项全部通过。暂存区 verify-change 与 diff/格式检查通过；verify-change 仍错误显示行数为 0 和不存在的 rust/DESIGN.md，已人工审阅真实暂存 diff 与本次更新的路由设计文档，不使用该统计作为证据。

## 播放附属请求排查（2026-10-20，历史定位提交 34c4e60）

- 定位提交新增离线诊断 `rust/crates/baka-ffi/examples/diagnose_playback_metadata.rs`，经真实 `baka_call` / BakaEngine / QuickJS 入口验证；该提交未修改生产行为。以下保留修复前证据，当前修复状态见上节。
- 同曲重复补全：`PlayerService._playCurrent` 为展示调用 `RustBridge.getMusicInfo`，同时 `playback::Request::try_track` 独立启动同一首歌的 `getMusicInfo`，没有跨入口合并。可控场景记录 `metadataCallsForOneTrack=2`，且取源成功。实际是否产生两次 HTTP 取决于插件实现及完成顺序；歌词缺失后的补全还可能另起请求，未把它计入本次实测数量。
- 切歌未覆盖附属入口：播放器的展示请求是独立 worker isolate / FFI 调用，没有携带播放 token；Dart 的 3 秒 `.timeout` 只结束等待，没有取消对应 `baka_call`。诊断先令展示元数据的本地 HTTP 响应体暂停，再调用 `__playbackBegin` 切换 generation，观察到 `selectionChanged=true`、`metadataSocketRetainedAfterSelection=true`；释放响应体后旧入口才正常完成。350 ms 是诊断观察窗口，不是生产请求额外耗时。前一轮 per-entry scope 修复仍然有效，但此处没有结束或丢弃入口 future，因而没有触发它。
- 网络影响：弱网/连续切歌时，重复及过时的元数据请求会增加请求量，可能竞争带宽或触发接口限流。尚不能从旧用户日志量化这两处对原来 11–20 秒取源的贡献，也没有 iPhone/iPad 设备证据。
- 定位时建议优先设计可取消的播放附属请求，并保留共享调用中仍有消费者的请求；再在 Rust 统一元数据补全，按引擎/插件版本/工作区许可/完整歌曲输入区分请求。不能直接关闭整个 host，也不能把详情页、歌词共享消费者或后台任务随切歌全部取消。
- Windows / Rust 1.99.0：`cargo run -p baka-ffi --example diagnose_playback_metadata` 连续两次通过，输出上述离线诊断结果；`cargo clippy -p baka-ffi --example diagnose_playback_metadata --no-deps` 完成（FFI 库 55 条既有警告，新增示例无警告），示例 rustfmt 与 diff 检查通过。示例会在所有 FFI worker 返回后释放 engine，不保存 URL、用户日志或设备标识。Apple 编译、真机网络与切歌测试仍待执行；既有 iOS parity 欠账及免费账户签名/续签限制保持可见。

## 单次插件调用取消 HTTP（2026-10-20，已实现，主机验证通过，待 Apple/真机验证）

- 本次提交修复 `1db1f9b` 记录的孤立 HTTP：每次 `call_entry` 建立 Rust scope；入口成功/失败结束、超时或切歌丢弃 future 时，注销 scope 并 abort 该 scope 所属的 Axios/LX HTTP 和 timer 原生任务。原生任务独立运行于已有 Tokio runtime，即使 QuickJS 不再轮询该 Promise 也能释放网络工作。失效 scope 的后续回调不能降为后台任务，也不能再发请求。终止 host 时同时停止后台和入口任务。
- 为跨 `await` / `then` / timer 回调继承调用归属，vendored QuickJS 的 job / promise reaction 增加不含数据的 u64 context；promise 在订阅时记录归属，而非在第三方调用兑现共享 Promise 时改用兑现方的归属。进入/退出 job 恢复嵌套 context；Rust 只在锁内同步访问 runtime，Tokio 任务不保存 JS 值或 runtime 指针。初始化/独立后台任务使用 scope 0，不受其他入口的取消影响。与入口关联的未 await 工作也在入口结束时清理。
- 原始离线诊断修复前曾在 Axios/LX 两路观察到保留连接和取消后第二个请求；本次提交两路均显示 `connectionRetainedAfterDeadline=false`、`followupDispatchedAfterDeadline=false`、`activeCallTimeouts=0`。这只是 loopback 生命周期证据，不是 iPhone 提速百分比或真实 CDN 数据。
- 新回归覆盖 Axios/LX 等待响应头及 body 时关闭连接、`await` 后发起的请求、取消 timer 后不再请求、取消/存活订阅者共享同一 Promise、另一个 HTTP 调用继续成功、独立后台 timer/HTTP 与 terminal shutdown；Rust 单元回归专门验证“不再轮询 JS waiter”时原生工作仍被销毁。真实 BakaEngine/FFI 回归验证开始下一首会关闭上一首插件的 HTTP，旧调用返回 superseded、下一首正常取源。
- Windows / Rust 1.99.0：`cargo test -p baka-plugin-host --lib --test entry_cancellation --test concurrent_entries --test lx_background --test lx_http --test lx_lifecycle --test lx_network` 96 项通过、2 项手工性能测试 ignored；另运行 axios_compat / host_shutdown / lx_compat / lx_desktop_parity，14 项通过、1 项需本地授权脚本 ignored（entry_cancellation 重复验证不重复计数）。`cargo test -p baka-ffi playback_tests --lib` 17 项通过；`cargo test -p baka-proxy -- --test-threads=1` 39 项通过、3 项外部样本 ignored。`python scripts/ios_ffi.py check` 检查 43 个生产 ABI 符号通过。
- `cargo clippy -p baka-plugin-host --lib --no-deps` 完成，保留 41 条既有警告，新 call_scope 无诊断；FFI 编译保留原有 video_download 测试辅助函数 dead_code 警告。verify-quality 扫描 34 个源码文件通过（7 条既有 warning，call_scope 无问题）；verify-security 的扩展名范围仅扫描到 10 个文件，通过且有一条既有 medium，不将此扫描当作 Rust/C 安全证明，已人工检查 context 锁、生命周期、并发锁序、指针边界及不变的工作区/TLS/重定向策略。改动 Rust 库/测试 rustfmt、完整 diff 检查通过；verify-change 使用既有临时 CommonJS loader 校验，不修改技能文件。
- 修复过程中将 Axios 二进制请求的本地测试服务器改为完成响应后有界等待客户端关闭，避免 Windows 上缓冲响应被过早关闭重置；字节校验保持不变。QuickJS build.rs 新增源文件/头文件依赖追踪，确保热缓存也重编译新增 engine helper；具体设计见 `docs/PLUGIN_ROUTING_PARITY.md` 与 vendor `BAKA_PATCHES.md`。生产 Baka C/Flutter ABI 无变化。
- Apple 编译、iPhone/iPad 新包、弱网连续切歌和实际插件后台行为仍待设备验证；当前仅关闭已复现的 host 生命周期缺口，不能宣称全部“请求慢”反馈已解决。私有 engine helper 必须与 Rust host 一起构建；既有 iOS parity 与免费账户签名/续签限制不变。

## 插件调用取消后 HTTP 仍存活（2026-10-20，历史定位提交 1db1f9b；修复见上方）

- 新确认的生命周期缺口：`call_entry_inner` 的 Rust waiter 取消后，`CallRegistration` 只移除 waker、唤醒其余调用，没有把取消信号传播给该调用创建的 JS Promise / Axios / LX HTTP。播放取源的 3 秒尝试超时、30 秒总预算及切歌 generation 都会丢弃外层 future；不能据此断言插件内部 HTTP 已取消。已有 LX 显式取消函数与工作区撤权测试不覆盖这个入口生命周期。
- 已新增独立离线复现 `rust/crates/baka-plugin-host/examples/diagnose_cancelled_entry.rs`。在 `rust/` 执行 `cargo run -p baka-plugin-host --example diagnose_cancelled_entry`：本地服务器立即返回 HTTP 200 响应头、暂停 body，确认请求已发出后使外层 waiter 在 50 ms 超时并实际 drop；保留共享 host/driver，继续执行无网络的另一入口。Axios 与 LX 均观测到 `outerTimedOut=true`、`connectionRetainedAfterDeadline=true`（服务器在约 700 ms 仍未收到断连），Axios 也观测到 `followupDispatchedAfterDeadline=true`。此前延迟响应头的变体中，Axios/LX 都曾观测到取消后第二个请求；后续请求是否在有限窗口内出现受调度影响，false 不是已确认取消的证据。
- 诊断每轮只在 loopback 发两个固定请求，不使用用户 URL、凭据或真实音源。额外记录 `activeCallTimeouts` 和 JS 阶段；观察窗口有限，每轮总截止 8 秒，不将这段模拟耗时当作用户真机提速或网络压力数据。本机 Windows / Rust 1.99.0 已编译并运行，最终响应体暂停场景中两路的活动入口超时计数均为 0；格式及 diff 检查通过。定位提交 1db1f9b 只交付问题定位和复现程序，没有修改生产取消策略，也没有把诊断命令退出成功写作缺陷修复通过。
- 修复必须给每次插件入口建立独立原生 I/O 生命周期，并跨 JS await/回调继承：超时/切歌后关闭所属 socket、禁止旧调用后续请求，同时保留同 host 的歌词、详情、其他入口与独立 LX 后台任务。全局取消或关闭整个 host 会误伤并发工作，尚未采用；仅取消第一次 HTTP 也不能覆盖 await 后的重试。验收需覆盖 Axios/LX、等待响应头/响应体、跨 await 重试、另一个并发调用完成、后台任务，以及工作区撤权。
- Apple 编译与真机连续切歌/弱网证据尚缺；原用户日志不足以将该缺口和某次超时一一对应。该历史定位时尚未关闭，当前修复范围见上方；既有 iOS parity 与免费账户签名/续签限制不变。

## 播放/歌词重试覆盖音质凭据（2026-10-20，已修复，主机验证通过，待真机验证）

- 确认首次取源失败、等待 `getMusicInfo` 后重试的路径对歌曲详情执行浅合并。详情仅返回音质大小或空字段时，原有 `qualities[quality].hash` / `source[quality].url` 会被整块覆盖，使已补齐 token 的第二次取源仍失败，可能继续降级/跨源回退。歌词元数据补全重试存在同类覆盖问题；歌词原路径还允许详情覆盖 platform。
- 本次提交复用音质菜单已有的 Rust 元数据合并规则：按音质合并 `qualities` / `source` 子字段，跳过空值，保留原 ID 的标量类型及 platform；保持首次直接取源、补充详情后重试的顺序，不改变超时、音质选择或跨源策略。音质菜单也调用同一函数。
- 真实引擎/FFI 回归构造“首次缺 token，详情补 token 但只返回 size/null hash/null URL”：修复前第二次取源明确失败（`metadata refresh erased playback source fields`），本次提交通过，断言保留 hash、原地址、ID/platform，并且仅调用两次取源入口。歌词重试回归同样验证保留这些字段及原 token。此测试使用合成插件，无外部 CDN 或 iPhone 网络耗时结论。
- Windows / Rust 1.99.0：在 `rust/` 运行 `cargo test -p baka-ffi playback_tests --lib` 16 项通过；`cargo test -p baka-ffi quality_request::tests --lib` 3 项通过；`cargo test -p baka-ffi lyric_request::tests --lib` 3 项通过。改动文件 rustfmt 与 diff 检查通过；既有 video_download 测试辅助函数 dead_code 警告保留。暂存 diff 人工审阅，verify-change 继续采用此前说明的临时 CommonJS loader 检查（不依赖其新增/删除行数统计）。
- Apple 构建、安装包、iPhone/iPad 真机取源/歌词重试尚待验证；用户原日志没有这次元数据合并的字段证据，不能认定其中某次超时由本问题造成。既有 iOS parity 与免费账户签名/续签限制保持待验。

## CENC 文件结构探测额外缓冲（2026-10-20，已修复，主机验证通过，待真机验证）

- 确认 CENC 加密媒体在 `discover` 阶段固定等满 256 KiB 初始 Range，即便 ftyp/moov/mdat 结构已到达，仍会等待后续无关音频或填充数据。此路径不同于先前修复的 FLAC/Vorbis `RemoteReader`。现在收到首个响应块即解析，沿用既有 box walker 按需补读缺失头部/布局；保留媒体大小、Range、MP4 box、密钥、工作区取消与解密检查。
- 本地 HTTP 回归：提供完整布局所在的前 8 KiB 后永久暂停，旧代码超过 2 秒测试期限；本次提交通过，且实际解密输出与固定向量逐字节一致。覆盖 moov 在文件头/尾、首响应仅 3 字节后暂停再通过独立 Range 补读、HEAD、普通/跨边界/尾部 Range。另有既有忽略 Range 与 CENC subsample/常量 IV 用例继续通过。收益仅针对模拟条件，不是 iPhone 网络提速实测；首块碎片过小时可能增加补读请求。
- Windows / Rust 1.99.0：`cargo test -p baka-proxy -- --test-threads=1` 39 项通过、3 项外部授权样本 ignored；`cargo test -p baka-ffi playback_tests --lib` 15 项通过（既有 video_download 测试辅助函数 dead_code 警告）。改动文件 rustfmt 与 diff 检查通过。已人工审阅源码/测试 diff；verify-change 使用此前说明的临时 CommonJS loader 执行暂存检查，不依赖其新增/删除行数统计。
- 未进行 Apple 编译、iPhone/iPad 安装、真实 CENC CDN 弱网/切歌/拖动复测。用户原日志缺少格式/布局及分段耗时证据，不能断言其中某次慢请求由此造成。既有 iOS parity 和免费账户签名/续签限制保持待验。

## LX 探测丢失音源请求头（2026-10-20，已修复，主机验证通过，待真机验证）

- 确认 LX 返回的 `headers` / `userAgent` 仅供实际播放使用，探测只拿 URL 并写死 User-Agent。要求 Authorization / Referer / 专用 UA 的有效音源因此可能被探测成 403，再刷新 URL、降级或跨源回退。本次提交统一 Rust 探测和媒体代理的请求头解析，保留媒体头优先于 `userAgent` 的规则；原生仍控制 Host / Range / 压缩及连接分帧，探测固定 `bytes=0-1`，不记录请求头或凭据。
- 本地 LX 真实 HTTP 回归要求三项请求头及两字节 Range：修复前失败（HTTP 403），修复后一次通过，原始音源字段保持一致。共享解析器回归覆盖非法头名/值/类型、UA 优先级及原生控制头的过滤。
- Windows / Rust 1.99.0：`cargo test -p baka-plugin-host --lib lx_network::workspace_tests` 2 项通过；LX 网络 6 项通过；`cargo test -p baka-proxy -- --test-threads=1` 38 项通过、3 项需要授权外部样本的测试 ignored；`cargo test -p baka-ffi playback_tests --lib` 15 项通过（既有 video_download 测试辅助函数 dead_code 警告）。改动文件 rustfmt 与 diff 检查通过。真实 iOS 构建、鉴权 CDN/Wi-Fi/蜂窝验证待进行；不能由模拟请求头测试认定用户现场的全部延迟已解决。既有 iOS parity 与免费账户签名/续签限制保持可见。

## LX 取源与 CDN 探测超时冲突（2026-10-20，修复已实现，主机验证通过，待 Apple/真机验证）

- 用户提供的 iOS 26.7 / BakaMusic 0.3.5+2 日志：7 次成功取源耗时 11.543–20.470 秒，5 次原生取源超过 30 秒；334 条 HTTP 响应头耗时 38–558 ms，中位数 111 ms。响应头计时不包含完整响应体、脚本后续工作及音频地址探测，不能据此判断网络整体正常；原日志缺少探测分段证据，不能断言全部慢请求属于同一原因。
- 确认并修复一个可复现的预算冲突：Rust 播放层用 3 秒包住 LX 脚本取 URL 和后续 CDN Range 探测，但探测自身允许 8 秒。已快速返回的有效地址也会因探测略慢被废弃，随后重复尝试音质、补充元数据或跨源回退。现在分别限制脚本取 URL 和探测，保留探测至多两次的 HTTP 失败刷新规则、工作区策略、切歌取消与总计 30 秒上限；普通插件保留原来的单次预算。此次不改变 LX 音质能力规则，插件可能提供原站元数据之外的音质。
- 增加不含 URL/请求头/响应体的 `network/LXProbe` 探测耗时与成功标记。已有 `Resolver` / `PlayerTiming` 日志继续定位完整取源和播放器加载阶段。之前的流式输入与截断响应修复保持独立。
- 本地真实引擎/FFI/LX 回归：插件立即返回地址，HTTP 服务器延迟 3.3 秒返回探测响应。旧播放代码在 6.04 秒后失败（`getMediaSource timed out`）；修复后约 3.35 秒成功，保留 flac、仅一次探测。该耗时仅属于 Windows 模拟条件，不是 iPhone 提速数据。另有卡住的 LX handler 在独立 50 ms 测试预算下正常失败，防止无限等待。
- Windows / Rust 1.99.0：在 `rust/` 运行 `cargo test -p baka-ffi playback_tests --lib` 15 项通过；`cargo test -p baka-plugin-host --test lx_network --test lx_background --test lx_http` 13 项通过，包括 HTTP 失败刷新 URL、最多两次探测、丢弃响应体、并发唤醒及 HTTP 取消；刷新回归改为调用独立脚本预算入口后，LX 网络 5 项再次通过。改动文件 `rustfmt --edition 2024 --check` 与 `git diff --check` 通过；编译仍有原有 video_download 测试辅助函数 dead_code 警告。verify-change 原入口受用户目录上级 ESM 设置影响（`require is not defined`），改用临时 CommonJS loader 校验，未修改技能脚本。
- verify-change 暂存区检查通过；脚本将新增/删除行数显示为 0，因此另行人工审阅完整暂存 diff，未将其行数统计作为覆盖证据。本次提交不包含用户原始日志、本地配置或已有未跟踪文档。
- Apple 编译、安装包与真机 Wi-Fi/蜂窝复测尚未执行；仍需新包配合探测/取源/播放器分段日志验证用户现场。此次只关闭可复现的超时预算冲突，不能宣称全部网络慢反馈已解决。既有 iOS parity 待办及免费账户签名/续签限制继续保留。

## 截断响应及时失败（2026-10-20，已实现，主机验证通过，待 Apple/真机验证）

- 本次提交关闭 `6506cd4` 留下的截断响应等待问题。Windows 主机上，FLAC 解码器已将错误交给 HTTP 响应流，但仅丢弃带有缓冲写入的连接，客户端仍可能等待缺失的 Content-Length，直到自己超时；独立的有界通道响应也能复现，不依赖 FLAC 解码器。
- Rust 代理增加连接级失败标记：仅在响应流实际返回错误时标记该连接，并在关闭时设置零 linger，明确中止损坏的响应，让客户端及时收到连接错误。标记由 HTTP body 观察器传给所属 socket，不改变正常连接的 linger、keep-alive 或解码数据；观察器保留帧、结束状态和长度提示，已缓冲的固定响应保留原路径。覆盖远程 PCM、加密流及工作区保护后的响应流，不降低上游安全校验，也不补零或伪造完整音频。
- FLAC 截断回归增加 3 秒客户端截止，明确拒绝把 timeout 当作成功，并接受错误发生在响应头到达前或读取 body 时。修复前稳定触发 timeout；修复后单项约 0.1 秒结束。另增加 8 次独立连接的“先收到响应头、再输出部分音频、再报错”传输回归，以及正常固定/流式响应完整数据与连续请求回归。此耗时仅是 Windows 本地测试，不是真机点播到出声数据。
- `cargo test -p baka-proxy -- --test-threads=1`：38 项通过、3 项需要授权外部样本而 ignored、0 项过滤，包含此前跳过的截断测试、首包、逐字节 PCM、Range、取消、撤销、Vorbis、原始文件 ALAC/FLAC 和代理流回归。`cargo test -p baka-ffi playback_tests --lib` 14 项通过（保留原有 video_download 测试辅助函数的 dead_code 警告）。`rustfmt --edition 2024 --check`（本次 Rust 文件）和 `git diff --check` 通过。 verify-change 暂存区检查通过（仅本次调用以 CommonJS loader 执行技能原脚本，绕过技能目录上级 ESM 配置；未修改技能文件），其新增文件/配置变更的信息提示已人工核对并同步于此。
- `cargo clippy -p baka-proxy --all-targets -- -D warnings` 未通过：被依赖 `baka-crypto` 中既有 36 项 lint（如 cenc/qmc2 的 unnecessary_cast、needless_range_loop）阻断；这些文件不在本次修改范围。补充探索中，显式 `Connection: close` 的大块裸 TCP 读取在原始 Axum 路径也出现 reset，未将该观察扩展为正常 keep-alive 播放失败；本次正常 HTTP 消费与音频完整性测试通过。
- 工具为 Windows / Rust 1.99.0；无本轮 Apple 构建、iOS 系统版本或设备证据。iPhone/iPad 正式版的损坏源错误反馈、重试/切歌和 Wi-Fi/蜂窝网络仍待验证，既有 iOS parity 与免费账户签名/续签限制保持可见。

## iOS 点击播放后的网络等待（2026-10-20，修复已实现，有限主机验证通过，待 Apple/真机验证）

- 本次提交修复 Rust FLAC / iOS Vorbis 共用 `RemoteReader` 的额外等待：此前每次先收满最多 256 KiB 的 Range 窗口才交给解码器；现在收到非空 HTTP 数据块即返回，复用未读完的响应，保留窗口缓存上限、Range 跳转、撤销和取消检查。受益范围是经过 Rust PCM 解码的远程歌曲，不能据此声称所有音源请求均已提速。
- 新增本地暂停传输回归：源站发送足够完整帧后，在 224 KiB 暂停，消费者必须在释放剩余数据前取得真实 PCM；旧实现 2 秒截止失败，新实现通过。完整音频逐字节一致，同时检查请求次数，避免短读变成额外请求。这是确定性的弱网等待模拟，不是真机出声测速。
- 正式版日志增加 Rust `Resolver` 的音源调用与 `prepareSource` 阶段耗时，以及 Flutter `PlayerTiming` 的 `resolveSource` / `resolveFreshSource`、`waitForPreviousLoad`、`loadSource`。通过原生 request 编号关联，记录成功与否；新增阶段日志不写 URL、请求头、插件返回内容或错误正文。加载完成记录包含解析耗时和实际播放器解码器；`loadSource` 是播放器加载/确认与发起播放耗时，不等于硬件首次出声。
- 已通过：Rust `cargo test -p baka-ffi playback_tests --lib` 14 项；`D:/flutter/bin/flutter.bat test test/playback_loading_test.dart test/quality_resolver_test.dart test/app_log_test.dart` 14 项；`flutter analyze --no-pub lib/services/player_service.dart` 无问题。工具：Windows、共享 Flutter 3.47.7 / Dart 3.13.5、Rust 1.99.0。`cargo test -p baka-proxy --lib --test flac_pcm --test vorbis_pcm -- --skip truncated_frames --test-threads=1` 18 项通过、2 项外部样本 ignored、1 项显式过滤；覆盖完整 PCM、Range 跳转、取消、工作区撤销和 Vorbis。
- 历史主机问题（已由上方本次截断响应修复关闭）：`truncated_frames_fail_instead_of_emitting_short_successful_pcm` 在截断 FLAC 时已报告解码错误，但 HTTP 客户端可能迟迟收不到连接结束；临时增加 5 / 15 秒客户端截止且拒绝把 timeout 当成功后可复现。切回 HEAD 的原读取器，同样出现 15 秒超时，确认不是本次逐块读取新引入；最终保留原测试，组合验证显式跳过此项，不能宣称截断响应验证通过。另有一次并行组合测试的多声道 EOF，单独重跑与最终顺序组合均通过，仍保留并行运行的偶发失败记录。
- 待验证：Apple 构建、iPhone/iPad 正式版日志落盘、真实 Wi-Fi/蜂窝弱网的点击到出声与取消/跳转，以及 Vorbis 首包提速；当前没有本轮真机/系统版本或设备证据。既有 iOS parity、免费账户签名/续签限制仍按下方记录保留。已人工审阅 diff 与文档同步并通过 `git diff --check`；verify-change 脚本被其上级 `package.json` 的 ESM 设置阻断（`require is not defined`），未宣称该脚本执行通过。

## Mobile Release publication (2026-10-19, implemented; host validation passed)

- Requested delivery: ARM64 APK, x86_64 APK and unsigned IPA only, with SHA256SUMS. AAB is removed from the Android release script. Signing checks remain in place.
- Full mobile builds will publish a GitHub Release after both platforms succeed; independent platform builds retain Actions downloads. Package names use BakaMusic-VERSION-ABI-release.apk and BakaMusic-VERSION-unsigned.ipa; metadata, symbols and diagnostics stay in separate artifacts.
- Validation on Windows: `python -m unittest discover -s scripts -p test_mobile_ci.py -v` (14 passed), `python -m unittest discover -s scripts -p "test_ios_*.py" -q` (81 passed), actionlint with shellcheck disabled, PowerShell parser, Black for the new publisher and `git diff --check` passed. This commit has not been run on GitHub or on a device; the next step is a full mobile workflow run after pushing. Existing iOS parity and free-account signing/renewal limitations remain pending; the IPA still requires user signing.

## 最新修复 IPA 交付（2026-10-19，构建和下载已验证）

- 用户要求构建包含最新修复的 iOS 包并直接下载；[run 39239491453](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39239491453) 成功，源码 `31bbc4de6d3d64217ff38c279e73e699dcaa020b`，包括 `c137f24` 的 Vorbis/播放质量修复、`a29aee3` 的插件导入判别修复、`4654c69` 的插件变量持久化/恢复回归覆盖。构建、43 ABI 审计、IPA 打包及缓存保存通过，不代表已通过设备运行或用户自签验收。
- 已直接下载到 `D:\Downloads\BakaMusic-iOS-20261019-31bbc4d\BakaMusic-0.3.0+1-unsigned.ipa`，18,173,169 字节；SHA256 `d055e70788ed9e385d4848bb6e9a7e5e83cb938461be6dcd07e6d6cb1c8f6367`。下载后重新检查 SHA256SUMS/manifest、ZIP CRC、源码提交、Bundle ID `cc.baka.music`、版本 `0.3.0+1` 及未嵌入签名 profile，通过；同目录保留清单和自签提示。
- 资源范围：按用户要求，当前 Android `39238654285` 已成功结束，不再追加 Android 热缓存测试或双平台全量验证；本次 iOS 交付也不追加重复构建。未来版本推送自动构建机制保持启用。

## 插件配置保存核查（2026-10-19，主机验证通过，iOS 存储待复验）

- 针对用户提出的配置未保存疑问，核对了配置表单、注册表持久化、运行时重建和启动恢复。配置按插件 ID 分别保存；Rust 向普通插件提供 env.getUserVariables() 和 env.userVariables，修改变量会使旧懒加载快照失效。不能仅凭日志的缺 API Key 提示认定用户未填写或存储失败。
- 新增真实 FFI 回归：模拟底层偏好存储，验证 apikey 保存后的持久记录、重新恢复后的运行时读取、插件间隔离，以及写入失败后的缓存/运行时回滚和再次恢复。使用合成配置，不读取或记录用户 Key。该测试及既有 rust_bridge、lazy_plugin_bridge、plugin_batch_persistence 共 4 项通过；iOS Foundation 实际落盘、杀进程重启仍待设备验证。本提交只增加回归证据，没有修改生产配置逻辑。

## 音源导入的非脚本响应（2026-10-19，主机验证通过，待设备复验）

- 接续 `c137f24` 的播放修复：用户日志中的订阅地址曾依次进入普通/LX 运行时，最终显示语法错误及切换类型建议；日志未保留响应体，不能确认当时返回 JSON 还是错误页。本提交在 Rust 类型探测前识别纯 JSON 对象/数组及网页，提示获取直接返回 JavaScript 的 .js 音源链接，不回显响应中的 Key/地址。普通插件缺 API Key 与 LX 未声明 sources 仍需正确配置；不擅自修改用户插件或凭据。
- `cargo test -p baka-ffi non_script_imports --lib` 1 项通过（覆盖 auto/native/lx × BOM 订阅对象、JSON 数组、接口错误对象及 HTML），`cargo test -p baka-ffi auto_kind --lib` 3 项通过；后者仍保留正常脚本类型探测及手动选择流程。没有新增 C ABI。该验证不等于 iOS 上重新导入及播放通过。

## iOS 在线播放与音质故障（2026-10-19，已实现修复，待设备复验）

- 用户反馈已安装运行；两份脱敏日志分别来自 iOS 16.5.1、26.7.1。第一份有 LX HTTP 200 后播放器 -11828/-1100，以及汽水请求 flac、实际 192k；第二份有订阅 JSON 当 JS 导入后的语法错误、LX 未提供 musicUrl sources、普通插件缺 API Key 和 QQ 取地址失败。HTTP 200 不证明返回了有效音频，播放器错误码也不能单独证明编码类型；不能将全部故障合并归因于解码。日志属于用户证据，不代表本地设备复验。
- 本提交将 iOS 首次解析、失效缓存重试及预取接入既有 Rust 播放准备；iOS 的普通 1–8 声道 Vorbis 增加 Rust 流式 PCM，按 Vorbis I 4.3.9 排列 WAVE 声道，保留采样率，不通过低码率转码兜底。FLAC 保持原有按帧大小选择解码的规则，Android 普通 Vorbis 保持平台解码。解析结果采用插件返回的 `quality`，未声明时才沿用请求档位；这仍是插件声明，不是码流音质实测。日志同时记录请求档位、返回档位、LX/native 路由及解码器，不记录音频 URL、密钥或请求头。
- Windows 主机验证：`cargo test -p baka-ffi playback_tests --lib` 14 项通过；`cargo test -p baka-proxy --lib --test vorbis_pcm` 9 项通过、1 项外部样本测试跳过；Flutter 播放加载/音质作用域/解析/LX 路由 4 文件 15 项通过，定向 analyze 无问题；`python scripts/ios_ffi.py check` 43 个活动 ABI 通过。更新 LX 测试中过时的 Future 对象同一性断言，改验共享结果和底层调用仅一次。
- 扩展 FLAC 回归发现原有 `truncated_frames_fail_instead_of_emitting_short_successful_pcm` 长时间不退出，已终止并单独保留待修复；不能将整套 FLAC 回归标为通过。合成立体声 Vorbis 验证 WAV MIME、HEAD 长度、声道分离和任意字节 Range 一致性，不等于 AVPlayer/真机输出验证。
- 下一步：重新构建 IPA，在上述系统分别复验 QQ/网易/酷狗/酷我/咪咕的 LX 与普通插件、切换音质、拖动及预取；核对新日志的路由/返回音质和真实音频。插件缺 Key、无有效 LX 声明、过期或错误地址，以及 Opus/DASH 等未覆盖格式不因本次修复自动恢复；不宣称所有歌曲或无损音质已恢复。
- 免费账户签名/续签限制及既有 iOS parity 待办继续保留；本任务不改变签名策略。

## Android / iOS CI 与缓存（2026-10-19，已实现，构建通过）

- Android [run 39238654285](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39238654285) 完整成功，源码 `31bbc4d`。清理后可用空间 25.7 GiB，双 ABI Rust、Dart 检查、AAB（163.1 MB）、arm64 APK（20.7 MB）和 x86_64 APK（21.3 MB）构建及包/符号上传通过；未配置签名 Secrets，本次明确为 unsigned。Cargo、Gradle、Pub、Flutter 缓存保存完成，无磁盘耗尽错误。Android 热缓存恢复未复验，按用户要求不再追加全量运行；Android 设备/签名验证也不在本次结果中。

- Android 首轮 `39235804053` 已完成双 ABI Rust 编译，但 Gradle mergeReleaseNativeLibs 因 runner 磁盘耗尽失败，后续 Cargo 缓存压缩也因无空间未保存。已停止旧配置的 Android 重跑，增加仅针对 GitHub 托管 runner 的闲置 SDK/镜像清理及 25 GiB 空间门槛，再执行构建；此问题不影响已成功的两轮 iOS。

- iOS 冷/热构建已验证：[首轮 iOS job](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39235428960/job/118003318051) 和 [第二轮 iOS job](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39236887631/job/118008087102) 均成功。第二轮日志确认 Flutter、Pub、Cargo、CocoaPods/SwiftPM 四层恢复命中，构建步骤从 8 分 32 秒降为 5 分 52 秒；仍执行 Rust、Swift/Flutter Release、43 ABI/平台审计及 IPA 打包。首轮 IPA 下载后的 SHA256、ZIP CRC、来源提交检查通过，副本在 `D:\Builds\Mobile-CI-20261019\ios-cold`。Android 的独立结果见本节开头，不将缓存命中扩展为设备验证。

- 首轮双平台运行 `39235428960` 的 Android 工具链步骤发现 Google SDK 包名已为 `platforms;android-37.0`，原 `android-37` 不存在；已核对官方 repository2-3.xml 及本机 SDK source.properties 并修正安装参数。iOS 继续独立构建，不降低 app 的 API 版本。

- 本次提交新增双平台版本入口、Android 构建和共享 Flutter/Pub 缓存；iOS 支持 workflow_call，增加 Apple 下载缓存及按实际 Rust/Xcode/SDK 隔离的 Cargo 快照。Android 根据 Flutter NDK 准备工具链，明确双 ABI Rust linker，强制 Pub lock；可选 Secrets 全有或全无，临时密钥清理。main 仅版本变化构建，版本标签必须匹配 pubspec，不发布 Release。
- 本机验证：81 项 iOS Python 回归、13 项 CI/版本/签名/缓存回归通过，actionlint 三份工作流及 PowerShell 语法检查通过。实际 iOS 冷/热缓存、Android 构建及缓存保存通过；Android 热缓存恢复未追加复验，Apple 设备/自签验收仍未完成。使用方式见 [CI.md](CI.md)。

- 用户要求补全双平台 CI、缓存及版本推送自动构建。已实现版本标签/主分支版本变更触发、平台隔离的依赖与编译缓存，以及 Android Release 与未签名 iOS 流水线；iOS 签名仍由用户完成，设备和续签等未验收项不变。不会缓存签名材料或将旧 IPA/原生库直接当作新构建结果。

## 首次真实 BakaMusic 未签名 IPA（2026-10-19，构建交付已验证）

- 已验证构建交付：[run 39230145750](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39230145750) 全部步骤通过，源码 `df512e94e2828a584685cd8dfbf34e8dc4ef5293`；私有主仓库为 [Zencok/BakaMusicFlutter](https://github.com/Zencok/BakaMusicFlutter)，本地 origin 已关联。真实 macOS 15.7.9 / ARM64、Xcode 26.3 / SDK 26.2、Rust 1.99.0、Flutter 3.47.7、Python 3.13.15、CocoaPods 1.17.0 完成设备/模拟器 Rust Release 库、XCFramework、自定义 Swift 桥接及 Flutter 设备 Release 编译。Rust 归档逐架构、最终 Runner 的 43 项活动 ABI 与 dyld export trie，以及 IPA 中各 Mach-O 的设备架构/平台/部署版本审计均通过；未启用归档 renderer。
- 本机交付：`build/ios-unsigned/BakaMusic-0.3.0+1-unsigned.ipa`（18,171,896 字节），Bundle ID `cc.baka.music`，版本 `0.3.0+1`，最低系统声明 `15.0`。SHA256 为 `ee7f9bc6df5395fd4280402f07cb76413047cf801b3c246c41c492b575aee715`。同目录含 SHA256SUMS、manifest.json、README.txt 和 local-verification.json；从 GitHub 下载后、复制至交付目录后分别校验 SHA256、ZIP CRC、源码提交、Bundle ID、主程序/Flutter engine/AOT 的 arm64 架构通过，无 embedded.mobileprovision 或私钥材料。
- 真实依赖记录：已审查并保存本次产生的 `ios/Podfile.lock`（BakaFfi 0.1.0、Flutter 1.0.0 本地 pod，CocoaPods 1.17.0），Podfile SHA1 与锁文件匹配；其余插件由 Flutter SwiftPM 集成。诊断 artifact 本次未包含 Package.resolved，未伪造该文件。完整日志、Rust 构建清单及 App 收据位于 `D:\Builds\BakaMusic-iOS-20261019\run-39230145750`；IPA 原始下载副本位于该目录同级 output。构建曾提示混合 Podfile 与 Profile 配置警告，Release 实际编译/链接已通过，不将该结果扩展为 Profile/模拟器运行验证。
- 验证边界：这是实际 BakaMusic AOT Release IPA，可由用户自行签名安装；尚未签名、安装或在 iPhone/iPad 上运行。最低系统声明不等于该系统上的设备验收；Swift XCTest、Flutter 主/worker isolate 运行、后台播放/下载、Files/Keychain、iPad、免费账户签名/续签及既有 parity 门禁仍保持待验证。排障历史见下文，以本节为最新构建状态。

## Flutter registrar Swift API 编译修复（2026-10-19）

以下为第三次构建前的排障记录；最终结果以上一节为准。

- 第二次构建 [run 39225708367](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39225708367) 已成功编译设备/模拟器 Rust 库、通过匹配 LLVM 的符号审计并生成 XCFramework；Flutter Release 在三处自定义桥接报 Swift 编译错误：`registrar.viewController()` 把 Swift 导入的可选属性当成函数调用。
- `df512e9` 将 AppIconPlugin、DocumentsPlugin、SharePlugin 改为读取 `registrar.viewController`，保留原有窗口附着、重复展示与场景检查，并同步图标导出的静态契约测试。`python -m unittest discover -s scripts -p 'test_ios_*.py' -q` 81 项、43 项 FFI 源清单及 diff 检查通过。随后第三次实际 Apple 构建 [run 39230145750](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39230145750) 成功，完整交付及验证边界见顶部。第二次失败构建日志已下载至 `D:\Builds\BakaMusic-iOS-20261019\run-39225708367`。

## BakaMusic 未签名 IPA 构建准备与排障（2026-10-19，历史记录）

- 用户要求编译本项目 IPA，由用户自行签名安装。已核对现有 Flutter/CocoaPods/Rust 构建入口及 xcross v2.0.6 源码：其 Flutter Runner 使用生成的 Objective-C shim，不能直接保留本项目 AppDelegate/SceneDelegate、自定义 Swift 桥接与 BakaFfi pod 接线；本轮保留完整工程，准备使用既有 macOS unsigned workflow。工具链示例不作为本次交付。
- 已修复远程构建前置问题：Flutter 3.47.7 固定 revision 改为 `abaf9c523780a608bd46686fd5e53740a07077f8`（与本机 SDK、官方 tag 一致）；分析范围收敛到严格检查 `lib test`，避免未修改的第三方仓库 info 阻断；源清单测试同步到当前 43 个活动 ABI。仍使用明确安装有 Xcode 26.3 的 macos-15 镜像，Rust 读取仓库 1.99.0 pin；本提交不证明 Apple 编译成功。
- 已完成主机预检：`python scripts/ios_ffi.py check` 43 项通过；`python -m unittest discover -s scripts -p 'test_ios_*.py' -q` 80 项通过；`D:\flutter\bin\flutter.bat analyze --no-pub lib test` 无问题；两项 download_directory 测试文件共 17 项通过；actionlint 1.7.12 检查 workflow 无错误。构建快照中再次执行 80 项 Python 测试通过。
- 已准备本机构建快照 `D:\Builds\BakaMusic-iOS-20261019`，含构建所需 1,068 个文件、约 18.5 MB，记录源提交及逐文件 SHA256；该快照用于预检，未上传。用户随后明确授权直接建立私有主仓库，已创建并验证 [Zencok/BakaMusicFlutter](https://github.com/Zencok/BakaMusicFlutter) 为 private，关联本地 origin 并推送 main；不使用临时构建仓库。推送前对当前跟踪文件及 main 历史 4,480 个 blob 的常见凭据模式检查无发现。工作区未提交的日志页面等改动保留在本机，未跟踪的对话文档、凭据、签名材料与生成目录未纳入推送。
- 首次 macOS 构建 [run 39224234520](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39224234520)（源码 `77b8a5a`）的工具链、锁定依赖、分析和路径测试通过；Rust arm64 设备库编译成功，但符号审计失败：Xcode 26.3 nm 无法读取 Rust 1.99 compiler_builtins 的 LLVM 23 bitcode（Unknown attribute kind）。诊断已下载至 `D:\Builds\BakaMusic-iOS-20261019\run-39224234520`；实际 runner 为 macOS 15.7.9 / ARM64、Xcode 26.3 / SDK 26.2、Rust 1.99.0、Flutter 3.47.7、Python 3.13.15、CocoaPods 1.17.0。
- 已修复（`67538f4`，远程待验证）：Rust 原始库及 XCFramework 切片使用固定 Rust 工具链的 llvm-tools-preview / llvm-nm 进行逐架构完整符号检查，并记录其版本；最终 App 仍使用 Xcode nm 与 dyld export trie 审计。不存在忽略 nm 错误或跳过 ABI 检查的分支；新增缺少匹配工具时停止构建的回归，81 项 Python 测试通过。第二次构建 [run 39225708367](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39225708367) 已启动，源码 `67538f4`，包含已提交的日志页面更新；云端前置检查通过，正在原生编译。目标 BakaMusic IPA 尚未生成，签名、设备验证和待补 parity 仍未完成。

## 本地 Xcode DMG 接入（2026-10-19，SDK 与示例构建已验证）

- 已实现（本提交）：使用用户提供的 `D:\Downloads\Xcode_27.1\Xcode_27.1.dmg`（3,110,340,012 字节），安装 xtool 精简 Darwin SDK 至 `/home/zako/.swiftpm/swift-sdks/darwin.artifactbundle`，占约 3.4 GB。`xtool sdk status` 显示 slim / `epoch=3,darwinTools=1.1.0,oam=1.3.0`，`swift sdk list` 列出 darwin。实际归档为 Xcode 27.1（27A9275），包含 iPhoneOS / iPhoneSimulator 27.1 和 MacOSX 27.0 SDK；安装与未签名构建无需 Apple 登录。
- 完整性边界：DMG SHA256 `5458d22b559b8c2e0e05658b842bc03267b60ff43e3946ceef1527a3f5d8f79a` 与随附第三方清单一致，不作为 Apple 官方来源证明。Ubuntu 7zip 26.00 在独立 ext4 暂存区提取；459 个含上级路径的内部符号链接经目标范围检查后恢复，未发现链接逃出 Xcode.app。镜像中 5,569 个 macOS 手册文件名被改成下划线，已按 CodeResources 记录、确认文件哈希后在源与安装 SDK 中恢复冒号；另恢复一处等价符号链接的原始拼写。复核 59,856 个 SDK/工具链文件 SHA256、8,589 个链接记录全部匹配。此为资源一致性检查，rcodesign 0.29.0 自述验签不完整且签名信息命令报 DER 解析错误，因此不宣称完整 Apple 签名/信任链已验证。
- 编译验证：Swift 6.4.1 / xtool 1.22.2 执行 `xtool dev build --ipa` 成功，产出 `/home/zako/Developer/xtool/XtoolSmoke/xtool/XtoolSmoke.ipa`，并复制到 `D:\Tools\Xcode\XtoolSmoke.ipa`。ZIP 校验通过，内含 arm64 Mach-O、SwiftUI 链接及 `com.example.XtoolSmoke` 标识，无 embedded.mobileprovision；这是未完成设备签名的工具链示例，不是 BakaMusic 产物或设备证据。
- 独立性验证：卸载 D 盘提取镜像后执行 `swift package clean` 和 `xtool dev build --ipa`，重新编译打包成功（8.33 秒），再次通过 IPA 内容检查；SDK 不依赖暂存挂载。已删除本次创建的 16 GB 临时 ext4 镜像并停止临时保活进程，保留原始 DMG、日志、校验报告与示例 IPA；日志位于 `D:\Tools\Xcode`。Apple 账户仍为 Logged out；当前 Flutter + CocoaPods + Rust 工程的 Apple 构建、签名、真机验证及待补 parity 仍未完成，原有 macOS 构建流程保持有效。免费账户签名/续签限制不变，不记录账户凭据或设备标识。

## Apple SDK 替代下载调查（2026-10-19，SDK 待取得）

以下为安装前调查快照；最新 SDK 安装与构建结果以上一节为准。

- 用户反馈无法登录 Apple，已调查免 Apple 登录渠道。SYSIN 发布页提供 Xcode 27.1 DMG（页面标注 2.85 GB）的百度网盘链接；本机 HTTP 请求返回 200 并到达提取码页面，尚未下载文件、核验内容/Apple 签名或验证 SDK 导入。具体链接、提取码与边界见 [IOS_XTOOL_WINDOWS.md](IOS_XTOOL_WINDOWS.md)。第三方发布页的版本与大小不能作为文件完整性证据。
- xtool 源码支持 XIP、完整 Xcode.app 和 darwin.xtoolsdk，不直接支持 DMG；单独 iPhoneOS SDK 仓库也不足以满足其 iPhoneSimulator、MacOSX SDK 和 Swift 库需求。Xcode Releases 仍链接 Apple 下载；xcross 的官方说明同样需要完整 Xcode XIP，不能解决本次下载阻碍。
- 另一条免 Apple 登录的构建路径是 GitHub 预装 Xcode 的 macOS runner；仓库已有手动 unsigned IPA workflow。本机 GitHub CLI 已登录，但当前仓库没有配置 remote，因此本轮未上传源码或触发远程构建。云端构建不是本机 SDK 已安装的证据。
- xtool 1.22.2、Swift 6.4.1 的既有工具链验证保持有效；Darwin SDK 尚未安装，未生成 IPA。下一步取得完整可验证的 Xcode 输入后安装 SDK，或配置远端执行现有 macOS 构建；Apple 签名、免费账户续签限制、设备验证及待补 parity 仍未关闭。C 盘约 10 GB、D 盘约 61 GB 可用，提取前须重新确认空间；不在聊天或文档记录账号凭据。

## xtool 本机工具链与 WSL 升级（2026-10-19）

- 已实现（本提交，Apple 构建及设备待验证）：本机 WSL Ubuntu 通过官方 do-release-upgrade 从 25.04 升级到 26.04.1 LTS；安装 Microsoft 官方数字签名的 WSL 2.7.13.0 MSI（退出码 0），重启后实际内核为 6.18.33.2-microsoft-standard-WSL2。按用户明确指示取消备份；保留现有用户与 xtool 环境。
- 已安装：官方 xtool 1.22.2 AppImage、Ubuntu 26.04 专用 Swift 6.4.1（swiftly 下载并验证签名，设为全局默认）、usbmuxd、libimobiledevice-utils、binutils-gold，以及 Windows usbipd-win 5.3.0。系统升级后旧 Swift 6.4.0 的 Ubuntu 24.04 二进制缺少 libxml2.so.2，已用官方 26.04 工具链替换并移除本次安装的旧版本，没有混用 libxml2 ABI。
- 本机验证：APT full-upgrade 为 0 待升级，dpkg --audit 和 apt-get check 通过，apt list --upgradable 无包，Snap 无更新，systemctl --failed 为 0；新内核下 Swift Linux HostSmoke clean/run 编译成功并输出 Hello, world!，xtool CLI、SwiftPM manifest 解析、默认 zsh 的 Swift/xtool 路径与运行检查通过。xtool devices 成功退出但无 iOS 设备；这些结果不作为 Apple 构建或设备证据。
- Apple 官方 Xcode XIP 下载实测跳转 unauthorized，尚无 Darwin SDK 或 Apple 登录；xtool 示例 iOS 编译停在 SDK 初始化，未生成 IPA。当前 Flutter + CocoaPods + Rust Runner 不能直接由 xtool SwiftPM 构建替代，仍沿用 macOS 构建流程；xtool 的 IPA 签名/安装待真实产物与设备验证，个人免费账户签名/续签和其余 parity 均待验收。安装位置、命令与边界见 [IOS_XTOOL_WINDOWS.md](IOS_XTOOL_WINDOWS.md)。

## 依赖升级（2026-10-19）

- 已实现（本提交，Apple 构建及设备待验证）：使用 `D:\flutter`（Flutter 3.47.7 / Dart 3.13.5）升级 15 个兼容的 Pub 依赖，更新锁文件，并提高 `sqflite` / `sqflite_common_ffi` 的最低依赖版本。iOS 插件升级为 `file_selector_ios 0.5.3+7`、`image_picker_ios 0.8.13+12`、`shared_preferences_foundation 2.6.0`、`sqflite_darwin 2.4.4+1`；文件和照片选择插件要求 iOS 15，与现有 Podfile / Xcode 最低部署版本一致。Foundation 偏好插件改用 Pigeon FFI，须在 Apple 环境验证持久化和升级恢复。
- `flutter pub get` 成功；`flutter pub outdated` 确认可解析版本已全部更新。保留固定的 flutter_miuix revision 与 SDK：flutter_miuix 约束 `cupertino_icons ^1.0.8` / `dynamic_color ^1.9.0`，文件选择插件约束 `cross_file 0.3.x`，Flutter SDK 固定 `material_color_utilities 0.13.0` / `test_api 0.7.12`，未添加 dependency_overrides。
- 主机回归：`flutter test --no-pub test/system_theme_colors_test.dart test/appearance_photo_picker_test.dart test/appearance_test.dart test/backup_v3_test.dart test/backup_file_service_test.dart test/playlist_import_storage_test.dart test/workspace_preferences_test.dart test/workspace_cloud_backup_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/background_playback_preferences_test.dart --reporter expanded` 共 76 项通过，覆盖主题、照片选择、偏好、SQLite 导入/备份与导航回归。
- Android：`android/gradlew.bat :app:compileDebugKotlin -x :app:compileFlutterBuildDebug` 成功（155 个任务），含新版 shared_preferences_android 2.5.0 的 Pigeon JNI 编译；第三方协程 opt-in 和现有弃用提示未阻断编译。此结果不是完整 APK 或设备验证。
- 静态分析：`flutter analyze --no-pub lib test` 无问题；全项目 `flutter analyze --no-pub` 仅报告未修改的 `third_party/just_audio` 中 7 条 `use_super_parameters` info，退出码 1；`git diff --check` 通过。Windows 未执行 Apple 构建、模拟器或真机验证；现有 iOS parity、免费账户签名/续签限制及设备验收项保持待完成。

## 播放设置开关排布（2026-10-18）

- 已实现（本提交）：将保持亮屏、隐藏状态栏从播放卡片上方移到现有播放开关之后，两项屏幕开关相邻并位于卡片底部；本地与在线保持相同顺序，不修改默认值、持久化或平台行为。
- 主机验证：`playback_settings_test.dart`、`background_playback_preferences_test.dart`、`player_screen_awake_test.dart`、`player_status_bar_test.dart` 共 46 项通过；断言本地/在线同卡片且屏幕开关紧接混音开关，覆盖 Android/iOS、窄屏/横屏、深浅色和双倍字号。4 个 Dart 文件定向分析、格式及 diff 检查通过。本轮仅调整设置顺序，未修改导航、主题或原生代码；未执行 Apple 编译及真机视觉验证，既有 parity/免费账户签名续签限制不变。

## 播放页隐藏状态栏（2026-10-18）

- 已实现（本提交，设备待验证）：在本地/在线播放卡片的保持亮屏开关后新增「播放页隐藏状态栏」，默认关闭、独立持久化；仅隐藏顶部状态栏，保留底部系统导航和安全区。离开播放页、路由覆盖和后台释放，返回时按设置恢复。
- Android 使用 WindowInsets 的状态栏类型，避免新目标 SDK 下 Flutter 手动系统栏模式失效；iOS 使用 Flutter 手动覆盖层并保留底部。全局 edge-to-edge 恢复后重新协调播放页偏好，避免前后台/MV 清理覆盖状态；键盘等窗口尺寸变化后延迟重应用，离开页面取消任务。
- 主机验证：新增 `player_status_bar_test.dart` 17 项覆盖默认关闭、独立持久化、Android/iOS 路由/弹窗/前后台、堆叠归属、延迟重应用、异步销毁、平台异常和三语言/深浅色/窄屏大字。与系统栏、常亮、播放路由、三个必跑转场、工作区、设置键盘、MV、歌名和横屏回归共 183 项通过（沿用三个 `local listen` 旧首页文案断言排除项，未修改无关失败）。随后增强真实 `WorkspaceShell` 本地/在线播放页的两项用例，开启设置验证收起/拖拽、预测返回取消/完成、弹窗及下一次系统返回，2 项再次通过；主机像素/平台通道结果不是设备证明。
- 9 个 Dart 文件定向分析、格式、双语 JSON 解析和 diff 检查通过。`android/gradlew.bat :app:compileDebugKotlin -x :app:compileFlutterBuildDebug` 成功（155 项任务），不是完整 APK 构建。Apple 编译及 Android/iOS 真机状态栏、刘海/底部导航、键盘和前后台体验待验证；既有 parity、免费账户签名/续签和常亮设备验证限制不变。

## 歌名首尾连续滚动（2026-10-18）

- 已实现（本提交，设备待验证）：共享播放页歌名从左右往返改为双副本单向首尾衔接；首次停留 0.8 秒，以 0.5 秒平滑加速到每秒 32 逻辑像素，后续循环不暂停、不倒退。间隔为两倍字体大小，速度和间隔随辅助字号同比缩放，两侧渐隐且首轮开头不裁字；缓存文字子树，每帧只更新平移和渐隐，不重排文字。保留短标题静止、减少动态效果、RTL 和切歌/旋转重置；不修改 Rust 或原生 ABI。
- 主机验证：`D:\flutter\bin\flutter.bat test --no-pub test/scrolling_song_title_test.dart test/player_landscape_test.dart test/player_screen_awake_test.dart --name '^(?!local listen ).*$'` 共 76 项通过，其中标题组件 14 项，包含连续交接位置/匀速、LTR/RTL、双倍字号、两方向循环前后像素对比、近临界宽度、零宽/无界布局和减少动态效果；真实播放器覆盖经典/沉浸封面、本地/在线完整循环及旋转。沿用前次已确认的三个旧首页文案断言排除项，未修改无关失败。
- 3 个 Dart 文件定向分析、格式和 diff 检查通过；Apple 编译及 Android/iOS 真机帧率/视觉验证未执行，主机像素结果不作为设备证明。既有 parity、免费账户签名/续签与上一轮常亮设备验证仍待完成，下一步检查真实设备的长歌名衔接与耗电体验。

## 播放页保持亮屏（2026-10-18）

- 已实现（本提交，等待设备验证）：共享播放路由接入可选常亮，设置位于本地/在线的播放卡片，名称为「播放页保持亮屏」；默认关闭，全局保存，不依赖歌曲是否正在播放。离开播放页、其他路由覆盖、应用非前台时释放，回到播放页按设置恢复；多个播放路由不会互相错误释放。
- iOS 通过现有隐式引擎注册入口桥接 `UIApplication.isIdleTimerDisabled`；Android 使用窗口亮屏标志，不添加电源锁权限。不引入 Rust 渲染或新的依赖。
- 主机验证：`D:\flutter` 下新增 `player_screen_awake_test.dart` 17 项通过，覆盖持久化、默认关闭、前后台、页面覆盖/返回、弹窗、路由叠加、销毁期间原生请求、平台异常重试、保存失败、三语言/深浅色/窄屏大字。与 `player_page_route_test.dart`、`app_page_transitions_test.dart`、`secondary_navigation_test.dart`、`adaptive_detail_workspace_transition_test.dart`、`workspace_shell_test.dart`、`settings_keyboard_layout_test.dart`、`background_playback_preferences_test.dart` 合计 99 项通过；`flutter test --no-pub test/player_landscape_test.dart --name '^(?!local listen ).*$'` 另 45 项通过，共 144 项。6 个 Dart 文件定向分析、格式检查、双语 JSON 解析和 diff 检查通过。
- Android 原生验证：`android/gradlew.bat :app:compileDebugKotlin -x :app:compileFlutterBuildDebug` 成功（155 项任务），不是完整 APK 构建或设备证明。扩展回归的三个 `local listen` 旧首页文案断言仍失败；临时禁用本提交新增的路由常亮包裹后仍复现，且旧用例清理挂起，终止对应测试子进程后恢复常亮包裹，未修改无关测试或首页。
- Windows 无法验证 Apple 编译/模拟器/真机，本轮 Android/iOS 真机常亮与视觉验证均待执行，主机结果不作为设备证据。既有 parity 和免费账户签名/续签限制不变，下一步在设备验证自动息屏、手动锁屏及前后台往返。

## 播放页返回后底页圆角残留修复（2026-10-18）

- 已实现（本提交）：Android 共享转场仅为当前可见路由选择预测返回，并监听 Navigator 手势状态完成后的重建。之前底页误用 Navigator 全局手势标志进入预测转场，真实 `MediaQuery.displayCornerRadii` 会使根路由保持圆角裁剪；冷启动仅清除现场，不是缓存问题。不改变播放器移动时固定系统圆角、全屏直角的合同，也不改原生逻辑及 ABI。
- 主机验证：新增横竖屏/深浅色四个底页四角像素用例，修复前全部失败，修复后通过；真实 `WorkspaceShell` 本地/在线入口补充屏幕圆角及退出后底页像素检查。相关 115 项通过（74 项路由/导航/工作区守卫 + 41 项播放器布局回归）。完整选择另有三个本地首页旧文案断言失败；恢复修改前的生产转场后仍复现同样三个失败，未扩展本次修改范围。定向分析、格式与 diff 检查见本次提交验证记录。
- Android 设备证据：2512BPNDAC、Android 17/API 37、1200×2608，旧包系统侧滑返回后四角变暗并持续保留；覆盖安装修复版（保留数据）后，多次侧滑/下拉退出、切换设置、后台恢复截图四角正常。短距离侧滑后播放页仍完整，再次提交返回正常；该设备证据不等于 Apple 验证。诊断截图存于忽略目录，临时常亮设置已恢复。Apple 编译/真机验证、既有 parity 和免费账户签名/续签限制不变。

## 播放页移动期间固定系统圆角（2026-10-17）

- 已实现（本提交）：按用户复验反馈去掉上一修复引入的圆角半径插值；仅全屏使用直角，任何非零位移直接采用完整系统圆角，iOS/无原生数据使用固定备用转场圆角。不改原生逻辑及 ABI。
- 主机验证：修改后的 8 个原生圆角用例在修复前全部失败；修复后 `D:\flutter` 下 `flutter test --no-pub test/player_page_route_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/workspace_shell_test.dart` 114 项全部通过。覆盖深浅色/横竖屏/减少动态效果、仅下移 1 像素时的完整四角半径、展开/收起中间帧及全屏四角像素；两个 Dart 文件定向分析、格式及 diff 检查通过。
- 用户反馈上一版全屏已正常，但下滑时逐渐裁剪不符合预期；本轮固定圆角的真机复验仍待执行，主机结果不作为设备证明。Apple 验证、既有 parity 和免费账户签名/续签限制不变。

## 播放页全屏圆角裁剪修复（2026-10-17）

- 已实现（本提交）：修复共享播放页在 Android 获取系统圆角后，全屏仍裁剪四角并露出底页的问题；保留下滑和转场圆角，在前 8% 高度位移内连续插值，全屏恢复完整矩形绘制。iOS 备用转场圆角同步采用位移插值；不改原生逻辑及 ABI。
- 主机验证：修复前新增 8 个深浅色/横竖屏/减少动态效果用例全部复现全屏裁剪；修复后 `D:\flutter` 下 `flutter test --no-pub test/player_page_route_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/workspace_shell_test.dart` 114 项通过，含全屏四角像素、原生四角参数、转场中间帧和下滑回弹。两个修改的 Dart 文件定向分析无问题，格式及 diff 检查通过。
- Apple 编译和 Android/iOS 真机截图、手势复验未执行，主机验证不作为设备证明；下一步检查修复版截图四角及下滑/返回体验，既有 parity 与免费账户签名/续签限制不变。

## 播放页侧滑半屏停留修复（2026-10-17）

- 已实现（本提交）：根据用户提供的 Android 截图复现了歌词自动滚动结束通知误结束预测返回的问题；旧逻辑共享拖动标志，后续返回进度打断了回弹，导致侧滑取消/完成时留在半屏。改为独立标识下拉、列表边缘交接及预测返回的事件来源，列表事件只能结束同一列表发起的交接；弹窗覆盖拖动后也会恢复播放页位置，退出状态统一清理。
- 主机验证：修复前 4 个深浅色/横竖屏预测返回并发用例稳定失败、残留在 45% 位移；修复后 `D:\flutter` 下 `flutter test test/player_page_route_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/workspace_shell_test.dart` 106 项通过。真实 `PlayerPage` + `WorkspaceShell` 的本地/在线入口已覆盖歌词滚动期间侧滑取消、弹窗返回、再次侧滑完成及后续返回；3 个修改的 Dart 文件定向分析无问题。
- 本轮只修改 Flutter 手势/UI，不改原生逻辑及 ABI；用户截图是问题证据，不作为修复后的设备证明。Apple 编译及修复版设备侧滑/下拉复验仍待执行，既有 parity 和免费账户签名/续签限制不变。

## 播放页整页下拉（2026-10-17）

- 已实现（本提交）：本地/在线播放器统一底部展开及整页跟手下拉收起；按用户最新要求，保留竖屏和横屏左上角收起按钮。保留歌词滚动、封面/歌词横向切页及底层页面绘制；取消/短拖回弹、减少动态效果及系统返回共用收起边界，不改变播放和队列。
- 圆角：Android 12+ 读取窗口四角半径；iOS 与未提供圆角信息的平台仅在转场使用备用圆角，不声称匹配 iOS 物理屏幕参数。
- 主机验证：`D:\flutter` 下 `flutter test test/player_page_route_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart test/workspace_shell_test.dart` 97 项通过，含两种平台、深浅色/横竖屏的转场帧/底页像素、Android 预测返回取消/提交及真实 `WorkspaceShell` 下本地/在线播放器、弹窗和连续返回；5 个修改的 Dart 源码/测试文件定向分析无问题，Android `:app:compileDebugKotlin` 通过（既有弃用警告保留）。
- Apple 编译、实际圆角、下拉及系统返回真机体验仍待验证；主机回归和 Android 编译不作为设备证明。下一步在设备检查屏幕贴合、边缘触摸及手势流畅度；既有 parity 和免费账户签名/续签限制不变。

## 定时停止页面与入口调整（2026-10-17）

- 已实现（本提交）：定时停止改为共享独立页面，设置中移至播放设置后的「睡眠定时」独立卡片；播放器不再显示独立月亮图标，经典/沉浸及横屏入口统一移入更多菜单额外项。选择时长后明确开始或重新计时，返回页面不改变计时或播放。保留 iOS 仅停止播放、不退出应用的行为；未改动原生逻辑及 ABI。
- 主机验证：123 项 Flutter 定向回归通过，含预设/自定义上下限、取消、设置卡片隔离、四种播放器入口及三个规定导航守卫；8 个修改的 Dart 源码/测试文件定向分析无问题。深浅色、横竖屏与 320 宽两倍字体的 6 张主机截图已检查，不作为 Apple 或设备证明。
- Apple 编译/链接、后台锁屏和设备证据仍待验证，既有 parity 与免费账户签名/续签限制不变；下一步按 IOS_WORK_PLAN.md 在 Apple 环境完成运行验收。

## 定时停止（2026-10-17）

- 已实现（1498990）：共享 Rust 倒计时及 Flutter 睡前入口，支持预设、自定义、重新计时与取消；iOS 仅停止播放，不主动退出应用。到时取消在途选曲、阻止停止期间再次起播，并保留音乐队列和进度。Apple 头文件、Swift 符号清单及库存断言同步为 42 个生产 ABI。
- 主机已验证：Flutter 3.47.7 / Dart 3.13.5 下 119 项定向回归通过（含新增 13 项定时服务/UI/播放集成测试及三组导航守卫）；Rust 1.99.0 下 2 项定时边界测试通过；`python scripts/ios_ffi.py check` 42 个符号及 `python -m unittest discover -s scripts -p test_ios_build.py -q` 34 项通过。Android 双 ABI release 原生库与 Kotlin debug 编译通过，不作为 Apple 证明。
- 待验证：Apple 实际编译/链接、iOS 后台与锁屏到时行为；未获得模拟器或设备证明。既有 parity 与免费账户签名/续签限制不变。实现和验证边界见 `docs/sleep-timer.md`。

## 底层依赖迁移（2026-10-12）

- 实现及主机/Android 构建验证完成：reqwest 0.13.5、QuickJS-NG 0.16.2 / rquickjs 0.14.0、Symphonia 0.6.1 与 Android JNI 0.22.4 已迁移；保留公共根、证书/主机名校验、Apple 目标 SDK bindgen 与原文件解码边界，不改变生产 FFI 接口。Apple 实际编译、链接及设备运行仍待验证。
- Apple 构建/链接、XCFramework、模拟器和设备验证待执行；Windows/Android 回归不能替代 Apple 证明，既有 parity 与免费账户签名/续签限制不变。
- reqwest 主机阶段（aa93099）：TLS/HTTP 客户端 3 项、FFI 290 项、代理 33 项通过，4 个外部样本用例 ignored；41 个生产 FFI 符号检查通过。后续继续保留 Apple 与设备网络验证门槛。
- QuickJS 阶段（b0a2e98）：0.14.0 C 源码与绑定升级，移植 Apple cc SDK flags/bindgen 修复与 host guard；115 项主机插件回归、Android 双 ABI 编译检查及 2 项绑定契约通过。Apple 脚本测试 33/34，既有库存断言 40/41 失败保留；这些不代表 Apple 实际编译、链接或运行。
- Symphonia 阶段（9fd5eed）：0.6.1 解码/格式 API 与 FLAC vendor 同步，保留大帧 seek 修复、原文件边界和整数 PCM；主机代理 33 项与原报告 FLAC 全曲独立 FFmpeg 哈希通过。Apple 解码、XCFramework 链接与设备运行仍待验证。
- JNI 阶段（this commit）：EnvUnowned/with_env 与新版字符串/数组接口完成，完整 FFI Android 双 ABI 编译通过；修正 94ce7b8 的 HTTP fixture 关闭竞态后，Rust 工作区单元测试 490 项通过（1 ignored），Flutter 定向 12 项、41 个生产符号与 Apple bindgen 策略检查通过。Windows/Android 双 ABI release 原生库及双 ABI APK 构建完成，两个 ELF 保留四个 Java native 导出、APK 原生库与 strip 产物哈希一致；未启用归档 renderer、未安装 APK。Android JNI 运行和 Apple 实际编译、链接、设备证据仍待验收，既有 parity 与免费账户签名/续签限制不变。

## 共享构建工具链修复（2026-10-11）

- 已实现（this commit）：三处 Rust 原子 API 改为 try_update，将最低 Rust 声明对齐固定 1.99 工具链；不更改 FFI ABI。Android 构建入口统一选择已配置的 Flutter SDK，并提前校验 Dart/Flutter 版本。
- 已验证（Windows host）：Rust core/local-library/FFI 420 项、Flutter SDK/音频依赖 8 项通过；定向静态分析、Rust 格式和 41 个生产 FFI 符号检查通过。原 ARM64 批处理 release 打包成功，相关原子 API 弃用警告消失；已有全量 HTTP/Flutter 失败仍见 DEPENDENCY_UPGRADE.md。
- 待 Apple 验证：未执行 Apple 构建、XCFramework 重建或设备测试；不将主机/Android 打包当作 Apple 证明。既有 parity 与免费账户签名/续签限制不变。

## 全项目依赖复核（2026-10-11）

- 已实现（本提交）：Flutter/Dart 最低开发环境 3.47.7/3.13.5，Apple unsigned CI 固定 Flutter 3.47.7，Rust 工具链固定 1.99.0；更新兼容 pub/Cargo 依赖并适配随机数、摘要和 HLS AES/CBC API。保留 Apple QuickJS bindgen 修复、音频插件补丁和原有 FFI ABI；未删除 patch 或强制覆盖尚不兼容的大版本。
- 主机/Android 验证：Flutter 全量 1551 通过、7 项既有失败，静态分析无错误/警告；Rust 全量 574 通过、10 项 HTTP/网络相关失败，独立旧锁基线也有 6 失败，不能宣称 Rust 全绿或零回归，须继续稳定环境复验。Windows FFI 库、ARM64/x86_64 原生库与 Android release 构建通过；iOS FFI 41 个生产符号门禁通过。完整依赖快照、网络重试结果、Android 设备证据和兼容边界见 DEPENDENCY_UPGRADE.md。
- 待 Apple 验证：共享依赖与新工具链下 XCFramework 重建、CI 实际链接、模拟器/设备音频会话、图片/备份、主题及导航仍未执行。Windows/Android 证据不能替代 Apple 验证；既有 parity 与免费账户签名/续签限制不变。下一步在 Apple 环境按 IOS_WORK_PLAN.md 门禁验证，而非标记 iOS 升级完成。

## 简繁搜索共享 ABI（2026-10-10）

- 已实现（本提交）：Rust 统一简繁搜索键，本地索引、集合筛选及在线插件输入接入；补充 baka_search_text 到 Apple 头文件和符号门禁。保留显示原文，不改语言设置或数据标识。
- 主机验证：Rust 简繁/库/插件/ABI 共 71 项、Flutter 搜索与集合回归 108 项通过；Windows DLL 构建成功；python scripts/ios_ffi.py check 的 41 个生产符号通过。修改 Dart 分析、格式及差异检查通过。
- Apple XCFramework 重建、链接及设备运行尚未执行；Windows 主机验证不能替代 Apple 证据。现有 parity 与免费账户签名/续签限制不变。

## Flutter 依赖升级（2026-10-09）

- 已实现（本提交）：在现有 Flutter 3.47.2 / Dart 3.13.2 上升级 pub 依赖，检查跨大版本 API 与本地播放器插件约束；保留本地 just_audio/audio_service 修改，不升级 Flutter SDK 或混入其他 Rust/音频任务。主机/Android 构建检查完成，Apple 与 Android 17 设备体验待验证。
- UI 上游核对：D:/Github/Android/flutter_miuix 的已跟踪文件无修改，本地 HEAD 与远程 HEAD 均为 3c6f64d7f49753ce58d16ea6f9149459962fe916（1.3.0）；应用更新完整 Git SHA，不改成本机路径，不自动启用新增 OS4 玻璃组件。
- 兼容性检查：audio_session 0.2 默认关闭 iOS 麦克风能力，应用只需播放；permission_handler 新版 Android 永久拒绝状态改为从 request 结果判断，现有调用未依赖 status 的永久拒绝判断。Apple 编译、模拟器与真机验证仍待执行，免费账户签名/续签限制不变。
- Android 构建适配：permission_handler_android 14.1.0 要求 compileSdk 37；按用户要求同步提高 targetSdk 至 37，minSdk 仍跟随 Flutter。Android 17 的目标 SDK 行为变化待设备验证，未声明运行时权限/后台播放体验已验证。
- 主机验证：新 UI SHA/锁文件下 23 个 Flutter 专项文件共 164 项通过，覆盖音频混音/中断、iOS 路由事件、图片/相册、权限相关路径、主题、菜单、键盘与横屏布局，以及 app_page_transitions_test.dart、secondary_navigation_test.dart、adaptive_detail_workspace_transition_test.dart。flutter analyze --no-pub --no-fatal-infos 退出 0，无错误或警告；保留本地 just_audio 的 7 条既有 use_super_parameters 提示，未做无关清理。flutter pub get --enforce-lockfile 成功。
- Android 构建验证：flutter build apk --release --no-pub --target-platform android-arm64,android-x64 成功（Gradle 309.6 秒，APK 36.1 MB）。aapt dump badging/xmltree 确认产物 compileSdk/targetSdk 均为 37、minSdk 为 24，包含 ARM64/x86_64。构建使用当前工作区既有未提交音频/Rust改动，不将这些改动纳入本提交；未安装 APK，不作为设备运行证据。
- 待办边界：仍有 5 项无法在当前约束下升级：cupertino_icons/dynamic_color 受固定 Miuix 约束，cross_file 受文件选择器约束，material_color_utilities/test_api 受 Flutter SDK 固定版本约束；未用强制覆盖。下一步在 Android 17 验证权限、本地原文件播放/来源恢复、通知与后台音频，并在 Apple 环境验证音频会话、图片选择、主题及路由；免费账户签名/续签与既有 iOS parity 待办保持可见。

## 原文、翻译与罗马音亮度层级（2026-10-09）

- 已实现（本提交）：保持原有字号 1/.8/.7、字重、顺序与位置；翻译/罗马音分别按原文亮层当前透明度的 .7/.6 展示，共享原文实时缩放 mask 的进入与退场，不再使用独立的 .618/.3 延迟副行动画。Rust 归一化底色透明度，Flutter 保留固定字形颜色与无独立 ticker 的副行绘制；普通高斯边缘模糊、点击定位与手动浏览时自然跟随均未改动。
- 主机验证：Rust lyric_render 单测 20 项；副行/实时 mask/呈现/兼容副行动画/生产 ABI 定向 Flutter 测试 16 项，完整歌词与 Karaoke 回归加 ABI 测试 172 项；真实 PlayerPage 的主控、安全区/大字号/旋转与浏览旋转选定用例 5 项，均通过。7 个 Dart 文件 analyze 无问题，Flutter bundle 构建通过；iOS 构建脚本单测 80 项、生产 FFI 清单检查通过（40 个符号），头文件与 Swift 冒烟清单同步。
- 原生构建：Windows 调试 DLL 和 Android arm64-v8a/x86_64 release 库构建通过，两种 Android ABI 均确认导出 baka_lyric_secondary_alpha；原有未使用视频辅助函数警告仍存在。相关 Dart/Rust 格式与提交范围 diff 检查通过。
- 待设备验证：没有安装 APK、执行 Apple 构建/模拟器或真机视觉验证；快速换句的实际观感、壁纸对比度与 GPU 性能仍待确认。既有 PlayerPage 全文件两项基线失败不在本提交修复，详见下文；逐字/内联罗马音等剩余对齐项及免费账号签名续期限制继续保留。

## 普通高斯边缘模糊与视窗坐标修正（2026-10-09）

- 已实现（this commit）：移除歌词自定义像素采样 shader 及资源注册，改用 Flutter 普通 ImageFilter.blur，模糊类型与 PC 72864ab CSS blur 一致。每行依据 getTransformTo(真实视窗) 得到的绘制中心计算 Rust edgeBlur，包含滚动、spring、背景排布与行缩放；不再使用过滤纹理尺寸或 DPR 换算作为边界。中部 sigma=0，当前 buffered 行保持清晰，上下小边界带按实际位置连续改变强度，不固定三行。
- 已实现：手机行级 sliver RepaintBoundary 关闭，滚动/位移动画绘制时重新计算位置；内部字形缓存保留，不复制歌词树、不新增轮询 ticker。高对比度和浏览开关跨已有视窗缓存显式失效，图层偏移只应用一次。宽屏 PC 距离模糊、视窗透明度渐隐、点击 seek 与手动浏览自然跟随保持。
- 已验证（Windows host）：39 个 Dart 歌词/服务与生产 ABI 文件共 169 项 Flutter 通过，新增真正普通高斯像素对比（上下边界软化、中部清晰）、首句位于视窗中部不模糊、真实 scroll/非零视窗原点、DPR 3 坐标、旋转/开关/高对比度更新、位移逐帧连续强度及点击/状态/ticker 回归。另有 5 项真实 PlayerPage 横竖屏控件、大字体/旋转及浏览 reflow 回归通过；4 个 Dart 文件 analyze、格式检查、flutter build bundle --no-pub 通过；39 个生产 ABI 清单检查通过。Rust 数值/ABI 未改，无需原生库重建。
- 待验证：未安装 APK，Apple 构建/模拟器/真机、手机/PC 同曲运行画面与 GPU 帧耗时仍未验证；host 像素测试不是设备证明。此前记录的两项整页既有断言失败未在本轮修改。精确锚点、逐字符强调、inline roman-word 排版及免费账户签名/续签限制保持待办。

## 实时缩放与主行亮度联动（2026-10-09）

- 已实现（this commit）：对照 PC 72864ab，主行 bright/dark mask 使用当前绘制的行缩放值；Rust 计算 .97..1 映射、默认 .2 非活动亮度、梯度/纯色目标及 exp(-50*dt) 提亮、exp(-7*dt) 淡出。Flutter 行缩放和 mask 共用一个 ticker，快速换句保留缩放速度与当前亮度，结算后停止；不再将旧的颜色淡出叠乘到 mask。逐词运动尾部冻结保持，纯文档歌词与副行透明度不改。
- 已验证（Windows host）：39 个 Dart 歌词/服务与生产 ABI 文件共 168 项 Flutter 通过，新增主行/BG 实时缩放与实际 KaraokeText 亮度一致性、快速反向 retarget、暂停、resume revision、减少/关闭动效与结算 ticker 回收测试。19 项 Rust lyric_render 测试、80 项 iOS 脚本测试及 39 个生产符号检查通过；5 个 Dart 文件 analyze、Dart/Rust 格式检查、flutter build bundle --no-pub 通过。Windows DLL 已重建。
- 已验证（Android 构建）：scripts/build-plugin-android.ps1 完成 ARM64/x86_64 release 原生库构建/复制；NDK 29.0.14206865 llvm-nm 确认 baka_lyric_mask_alpha 在两个库中导出。未安装 APK。iOS 头文件和 Swift 符号清单同步，不代表 Apple 编译/链接已经完成。
- 已有回归待处理：额外运行 player_landscape_test.dart 得到 9 通过、2 失败：本地首页“浏览曲库”文本断言与隐藏恢复期间手动浏览绝对偏移断言。暂时还原本轮两个 UI 文件到 HEAD 后，两项仍以完全相同的错误失败（6220/6860 偏移）；已恢复本轮代码，不在此亮度修复中修改无关页面或先前浏览策略。
- 待验证：手机/PC 同曲逐帧视觉、Android GPU 帧耗时及 Apple 构建/模拟器/真机未验证。精确锚点、逐字符强调与 inline roman-word 排版仍待对齐；手机边界连续渐变模糊、手动浏览自然跟随、免费账户签名/续签限制不变。

最后更新：2026-10-09（Asia/Singapore）。

## 浏览歌词仍自然跟随（2026-10-09）

- 已实现（this commit）：手动浏览不再停止自然跟随弹簧或跳过换句/测量后的跟随调度。自然跟随基准与用户查看偏移分开，播放位移以增量推动真实 ScrollPosition，不使用 jumpTo 抢占手势；惯性模拟持续叠加该位移，活动切换时重置模拟修正量。
- 已实现：BG/副行继续随播放变化，不再因为 manualMode 冻结或瞬间改变背景几何。手动时不使用会抵消用户拖动的附加行级跟随平移，共用 Rust spring 继续推进视窗。拖动/惯性真正结束后才开始 5 秒回归计时；新拖动取消计时，点击歌词仍立即 seek，旋转/reflow 保留查看锚点并重置自然几何基准。
- 已验证（Windows host）：24 个歌词/服务文件 107 项 Flutter 通过，新测试涵盖 Clamping/Bouncing 实际 DragScrollActivity 与 BallisticScrollActivity 保持、连续惯性 tick、换句 spring retarget 保留查看偏移、减少动效直接结算/边界裁剪及生产接线；5 个实现/测试 Dart 文件 analyze 无问题，flutter build bundle --no-pub 完成。无需新 Rust ABI 或原生库重建，原生数值弹簧未改动。
- 待验证：未安装 APK、未做 Apple 构建/模拟器或真机滚动/视觉/GPU 帧耗时证明。完整 PlayerPage 的真实播放+浏览+旋转/隐藏恢复旅程仍需设备验收；host 控制器活动测试不是设备证明。既有渐变模糊的 Impeller 后端边界、逐字 mask/锚点待对齐与免费账户签名/续签限制不变。

## 手机歌词边界渐变模糊（2026-10-09）

- 已实现（this commit）：撤回未提交的固定三行方案，手机/窄栏使用按视窗坐标的连续边界渐变。上下各约 8% 高度、最多 48 logical px；最大 sigma 1.4 logical px，smoothstep 连续回落至中间 0。范围不依赖歌词索引，长句/副行/对唱随真实画面穿过边界，中央不叠加旧行级滤镜。宽屏保留既有 PC 算法。
- 已实现：Rust 提供边界宽度/强度曲线，Flutter 的单子树 ImageFilter fragment shader 完成逐像素合成；双线性采样消除采样台阶，GLES 输入 y 轴反转已处理。无需复制歌词树、截图回读或额外 ticker，滚动弹簧与文本动效仍在原子树。手动浏览/高对比度关闭边界滤镜，原有透明渐隐保留。
- 后端边界：ImageFilter.shader 依赖 Impeller；不支持的后端及资源加载失败时安全保留清晰文本与既有边缘淡出，不冒充已实现 Skia 边界模糊，也不回退到大范围浓模糊。Apple/Android 真实 Impeller 合成、Vulkan/GLES 方向、GPU 帧耗时仍待设备验证。
- 已验证（host/build）：23 个歌词/服务文件 101 项 Flutter（含实际着色器像素、中间清晰、渐变单调性、保留内容/点击及旧行滤镜禁用）通过；18 项 Rust lyric_render、34 项 iOS 脚本和 38 项生产 FFI 清单通过。6 个实现/测试 Dart 文件 analyze 无问题，另有组效果测试单独 analyze 检查；flutter build bundle --no-pub 完成且资源内含编译后的 lyric_edge_blur.frag。
- 已验证（Android 构建）：ARM64/x86_64 release 库重建并复制 JNI，NDK 29.0.14206865 llvm-nm 确认两架构导出 baka_lyric_edge_blur。Windows DLL 已重建；未安装 APK、未做 Apple 构建/模拟器/真机视觉证明。逐字 live-scale mask、精确锚点和 inline roman-word 排版等仍待对齐；免费账户签名/续签限制不变。

## 三点等待行（2026-10-09）

- 已实现（this commit）：对照 PC 72864ab 的 interlude-dots.ts、base/layout.ts 和 CSS，Rust 判定前奏/间奏：20ms 提前量、至少 4 秒空档、下一句前 250ms 截止，不在末句后添加等待行。原生计算三点渐亮、呼吸、2 秒缩放入场、750ms 缩放退出及末 375ms 淡出。
- 已实现：Flutter 三点单独绘制，不受下一句的非活动透明度/模糊影响；占位归现有懒加载行，不增加歌词锚点或改变点击索引。前奏保留下句向下排布、间奏上移已有行，对唱默认右侧，支持设置对齐和窄屏缩小。暂停不重置区间且无独立 ticker；隐藏恢复按播放时间追帧，歌词点击/进度条 seek 重置入口相位。
- 已验证（Windows host）：22 个歌词/服务测试文件共 96 项 Flutter、17 项 Rust lyric_render 测试通过；5 个 Dart 文件 analyze 无问题；34 项 iOS 脚本测试、37 个生产 FFI 清单检查通过。Windows DLL 已重建。
- 已验证（Android 构建）：scripts/build-plugin-android.ps1 重建 ARM64/x86_64 release 库并复制 JNI；NDK 29.0.14206865 llvm-nm 确认两个等待行新符号及 cb8ec06 的两个副行符号均存在。尚未重建/安装 APK；Apple 构建、模拟器、真机视觉/GPU 帧耗时未验证。源码复刻与 host 测试不代表运行过 PC 参考应用。
- 待对齐：动态主行 live-scale mask、精确锚点与 inline roman-word 排版等；不宣称整个歌词页完全对齐。免费账户签名/续签限制仍适用。

## 共享歌词副行与背景透明度（2026-10-09，`cb8ec06`）

- 已实现（this commit，Windows host）：Rust 提供普通副行 0.5、动态副行活动 0.618/非活动 0.3、250ms 延迟 + 200ms CSS ease 插值/速度及背景整行 0.4；Flutter 副行使用满强度 ink，仅在副行/背景/组各自层级乘 alpha，避免重复调暗。逐字罗马音保留计时/动效，但独立罗马音副行统一 ink，不额外叠加旧 palette 调暗。
- 已实现：副行依组活动态而非旧词释放值更新；反向从当前值继续，手动浏览冻结，恢复/减少动态效果停止 ticker，保留直接点击和内容状态。
- 已验证（host）：21 个歌词/服务文件 90 项 Flutter、Rust lyric_render 14 项通过；Windows DLL 重建，8 个 Dart 文件 analyze 无问题，iOS 脚本 34 项及 35 个生产 FFI 清单检查通过。Android 新符号已在本轮三点等待行提交中完成双架构构建/导出检查；尚无 Apple/真机/GPU 证明。
- 当时待实现的三点等待行已在本轮补齐；动态主行 mask/缩放与精确锚点仍待对齐。免费账户签名/续签限制不变。

## 共享歌词组级透明度与普通歌词（2026-10-09，`c497b78`）

- 已实现（this commit，Windows host）：Rust 文档级非逐字判断（背景行也参与）、组透明度目标（缓冲 0.85；普通非活动 0.2；逐字非活动 1.0）；Flutter 组 opacity 与 blur 独立按 400ms CSS ease 过渡，快速反向保持当前值，恢复/减少动态效果停止双 ticker。
- 已实现：普通文档主行满强度、翻译/罗马音半强度，仅在整组乘透明度一次；单词计时不误启用 karaoke，普通行停止旧逐字淡出 ticker。逐字文档保留原有高亮/释放；本轮仅闭合其外层组 opacity，不宣称内部 mask 完全对齐。
- 已验证（host）：20 个歌词/服务文件 87 项 Flutter 回归，含浅/深主题普通主/副行、混合文档和背景计数、独立过渡、快速反向/隐藏恢复/减少动态效果与 idle ticker；Rust lyric_render 13 项通过，Windows DLL 重建。7 个 Dart 文件 analyze 无问题，iOS 脚本 34 项通过、生产 FFI 清单/头文件/Swift smoke 同步为 33 个符号。
- 已验证（Android 构建）：`scripts/build-plugin-android.ps1` 完成 ARM64/x86_64 release 库构建并复制到 JNI 目录；NDK 29.0.14206865 的 `llvm-nm` 确认双架构均导出 `baka_lyric_non_dynamic` 与 `baka_lyric_group_opacity`。未安装 APK，Apple 编译、模拟器、真机/GPU/帧耗时未验证。
- 待对齐：动态 bright/dark mask 与缩放联动、副行 0.618/0.3 及延迟过渡、背景行 alpha、间奏点和精确锚点。免费账户签名/续签及其余 iOS parity 门槛仍开放。

## 共享歌词组级模糊（2026-10-09，`102a28d`）

- 已实现（`102a28d`，Windows host）：Rust 按 PC 分组距离/缓冲区域提供模糊值，窄屏/宽屏采用不同清晰半径和强度、上限 sigma 5；Flutter 整组滤镜按 400ms CSS ease 过渡，拖动浏览恢复清晰，快速反向从当前值续接。减少动态效果与隐藏恢复立即归位并停止 ticker，保留组内状态和直接点击定位。
- 已验证（host）：20 个歌词/蓝牙/悬浮歌词文件 83 项 Flutter 回归，含浅/深主题、中途减少动态效果、同目标隐藏恢复、滤镜禁用和点击测试；Rust lyric_render 12 项通过，Windows DLL 重建。5 个定向 Dart 文件 analyze 无问题，iOS 构建脚本 34 项通过，生产 FFI 清单/头文件/Swift smoke 同步为 31 个符号。
- 已验证（Android 构建）：`scripts/build-plugin-android.ps1` 重建 ARM64/x86_64 release 库并复制到 JNI 目录，NDK 29.0.14206865 的 `llvm-nm` 确认双架构均导出 `baka_lyric_group_blur`。未重建/安装 APK；Apple 编译、模拟器、真机滤镜和 GPU/帧耗时均未验证。
- 当时待对齐（组透明度/普通内行本轮已实现）：逐字歌词亮度合成、间奏点、精确锚点与逐字/副行合成；模糊提交未直接叠加 alpha，避免已有 dim/release 管线重复变暗。既有 iOS parity 和免费账户签名/续签限制不变。

## 共享歌词缩放与背景高度（2026-10-09，`45b9932`）

- 已实现（`45b9932`，Windows host）：Rust 按 PC 参数提供主句 97%/背景内行 75% 的独立缩放弹簧，活动/暂停恢复 100%；Flutter 保留歌词元素、对唱缩放原点与速度连续性。一个背景滑动弹簧同步前置句连续占高，后置句仍只在活动时占高。歌词列表保留可变高度惰性定位，布局前更新几何、合并构建期通知；捕获活动状态避免同帧时钟/动效交接误算高度，测量修正取消额外 16ms 防抖。
- 已验证（host）：`cargo test -p baka-ffi lyric_render --lib` 11 项、`lyric_motion_tests` 3 项通过；Windows DLL 重建成功。19 个歌词/蓝牙/悬浮歌词测试文件共 80 项 Flutter 回归通过，含 8/16ms 模拟帧更新、200 组歌词跳转第 150 组且构建少于 20 行、暂停/宽度与高度重排、快速反向及隐藏恢复；最新定向复跑 15 项通过。10 个相关 Dart 文件 analyze 无问题，`python scripts/test_ios_build.py` 34 项通过，`ios_ffi.py check` 校验 30 个生产符号。
- 已验证（Android 构建）：`scripts/build-plugin-android.ps1` 重建 ARM64/x86_64 release 原生库并复制到 JNI 目录，`llvm-nm` 确认双架构新增 `baka_lyric_line_scale` 导出。未重建/安装 APK；模拟帧测试不等于真机高刷、GPU 或帧耗时证明。
- 当时待对齐（组模糊本轮已实现）：视口透明度、间奏点、精确锚点间距和与缩放耦合的逐字/副行透明度合成。多背景句是保留信息的有意扩展，PC 仅单背景槽位；详见 `docs/native-lyrics-migration.md`。
- Apple 编译/模拟器/真机尚未验证；本轮不闭合其余 PC parity 或免费账户签名/续签限制。

## 共享歌词分组与节奏弹簧（2026-10-09，`3d02b35`）

- 已实现（`3d02b35`，Windows host）：Rust 主句/背景句分组、热组/缓冲组时间线、跳转重置和节奏弹簧；Flutter 保留组内背景句布局、滑入/淡出、主句对唱对齐与直接点击定位。恢复隐藏歌词时不重播旧动画。Apple 头文件和链接 smoke 清单同步新增 5 个共享 FFI，并移除库存中已无生产引用的 WebDAV 符号（当时共 29 项，本轮新增缩放后为 30 项）。
- 已验证（host）：`cargo test -p baka-ffi lyric_render --lib` 10 项、`lyric_motion_tests` 3 项通过，Windows DLL 重建成功；17 个歌词/蓝牙/悬浮歌词测试文件共 73 项 Flutter 回归通过，相关 Dart 文件 analyze 无问题；`python scripts/test_ios_build.py` 34 项及 `python scripts/ios_ffi.py check` 29 项生产符号检查通过。蓝牙和悬浮歌词继续使用旧时间线接口，避免本轮分组改变其间奏/前奏语义。
- 已验证（Android 构建）：`scripts/build-plugin-android.ps1` 成功重建 ARM64/x86_64 release 原生库并复制到 JNI 目录，`llvm-nm` 确认双架构均导出新增 5 个符号。未重建/安装 APK，未验真机。背景句连续 margin/高度插值、整句缩放/模糊、间奏点和逐字/副行合成仍未完全与 PC 对齐，详见 `docs/native-lyrics-migration.md`。
- 尚未验证：Apple 编译、模拟器和真机歌词/后台播放表现；既有 parity 待办及免费账户签名/续签限制不变。

## 共享 package_info_plus 升级（2026-10-08）

- 已实现（this commit，Windows host）：package_info_plus 8.3.1 升级到 10.2.2，用于 Android AGP 9 Built-in Kotlin 兼容；平台接口升级到 4.1.0，传递 win32 升级到 6.4.0。iOS 工程最低版本仍为 15.0，未修改 Apple 签名或原生工程。
- 主机关于页/版本解锁/本地入口回归 22 项通过；Android x64 debug APK4038 构建成功且无 KGP 警告，相关 Dart 分析无问题。升级包含上游 Apple SPM 配置变化，Apple 构建和设备版本读取仍待验证，不能视为 iOS parity 或免费账户签名/续签门槛闭合。

## 系统媒体封面本地发布（2026-10-02）

- 已实现（this commit，Windows host）：受管理音乐/MV 的 MediaItem 不向 OS 发布远程封面 URL；共享 Rust Artwork 请求完成后生成临时本地文件，补入当前媒体元数据，保留时长/蓝牙标题并拒绝迟到结果。音乐与 MV 发布 owner 分离，本地文件直读，生成缓存有条目/字节上限及显式关闭清理。
- 验证：系统发布器/真实 Rust HTTP 与 BakaAudioHandler/通知/音乐加载/MV/本地播放回归共 30 项通过；5 个 Dart 文件 analyze 无问题。
- 未验 Apple 的本地文件 MediaItem/锁屏实际显示、应用终止或后台媒体行为；正式启动、终态清理调用、远程音频流和 URLSession 冷启动/后台策略仍待接线。没有 Apple 编译/模拟器/真机证明，parity 及免费账户签名/续签限制保持开放。

## 共享封面原生传输与工作区缓存（2026-10-02）

- 已实现（`6e90e4c`，Windows host）：版本化 __artworkFetch 使用原 Artwork 许可，Rust 负责可撤销 HTTP、重定向、正文上限和结果发布；Flutter 负责共享缓存/显示与按代次拒绝旧封面、取色、背景结果。本地文件缓存保留，远程/UNC 形式的文件封面拒绝；在线曲库统一使用共享 TrackArtwork。
- 验证：原生封面 2 项、传输策略 9 项 Rust 测试通过；构建并更新 Windows DLL 后，真实 C ABI 封面回环/缓存/布局等 64 项 Flutter 回归通过，最后显示/许可检查改动的 57 项复跑通过；7 个 Dart 文件 analyze 无问题。
- 管理绑定只接现有 Android 本地预览启动，iOS 正式启动、远程流/OS 媒体封面、URLSession 冷启动/后台策略仍待接入。没有 Apple 构建、模拟器、设备网络或出声证明；既有 parity 与免费账户签名/续签限制保持开放。

## 共享工作区可重复切换（2026-10-02）

- 已实现（`241d7ed`，Windows host）：WorkspaceRuntime 串行激活/停止在线服务、逆序清理、部分启动回滚、失败 owner 显式清理重试；停止失败使用现有 Rust fault 命令撤销当前引擎许可。终态关闭保留设备偏好，未确认原生停止时不宣称隔离成功。
- 验证：运行时/策略/启动及在线适配器共 52 项 Flutter host 测试通过；新运行时 12 项使用独立真实 Rust C ABI 策略，涵盖切换竞态、启动/停止/写盘失败与丢失原生故障确认。三个 Dart 文件 analyze 无问题。
- 尚未接 main、iOS 播放/封面网络生产者或原生 URLSession 冷启动/后台恢复策略；没有 Apple 构建、模拟器或设备证明。既有 parity 和免费账户签名/续签限制保持开放。

## 共享音频下载许可与停止（2026-10-02）

- 已实现（`4c0ad16`，Windows host）：下载 owner 绑定 Rust 工作区 Download 许可和原 epoch；来源解析、音频/封面请求及重定向检查同一许可。切换本地后关闭 HTTP、停止队列并等待旧 runner，保留部分文件与已传输完成的后处理检查点；恢复必须获取新许可，旧会话不复活。
- iOS 适配器增加 URLSession 活动任务取消和任务列表二次确认；仍有活动任务时停止报错并保持暂停，后续激活先重试停止。受工作区管理的 iOS 下载暂用应用内传输，不创建新的 URLSession 后台任务；原 legacy 路径保留。
- 验证：workspace_audio_download/download_workspace_boundaries 与下载、后处理、完整性、音质、iOS 提交/后台、在线启动适配器和 MV 回归共 66 项通过；相关 9 个 Dart 文件 analyze 无问题。真实 Windows Rust 许可与回环 HTTP 验证解析/正文/封面中断和续传，iOS 停止契约通过 mock MethodChannel 验证，均不是 Apple 设备证明。
- iOS URLSession 的原生冷启动/后台恢复闸门仍未实现，main 尚未启用新下载工作区步骤，本轮不能作为 iOS 或默认启动零网络证明。Apple 构建、设备、parity 及免费账户签名续签限制保持开放。

## 共享 MV 下载工作区隔离（2026-10-02）

- 已实现（`891b898`，Windows host）：共享 Rust MV 任务在入队时获取 Download 能力/epoch，模式变化中止完整请求链；重定向、备用 URL、HLS 分段/密钥沿用同一许可。完成文件提升与结果发布使用策略同一把锁，旧任务不能在新 epoch 发布结果，已完成文件保留。
- 验证：workspace_transport 9 项 Rust 测试通过；video_download 8 项通过、1 项既有 HLS 回环夹具失败。临时恢复该模块、HLS 和 FFI 入口至 HEAD 后，旧版同样出现 HLS/MV 回环失败，随后已恢复本轮改动。构建并复制最新 Windows DLL 后，workspace_mv_download/workspace_plugin_transport/mv_download 4 项 Flutter 真 C ABI 测试通过，包含受控 HLS 分段取消、零请求拒绝及现有下载回归；定向 analyze 无问题。
- 未修改 iOS URLSession/Swift 授权或后台传输实现；普通音频下载和 iOS 后台下载的工作区隔离仍待接线。没有 Apple 构建、设备或出声证明；既有 parity 与免费账户签名/续签限制保持开放。main 默认入口与跨生产者完整生命周期仍未完成。

## 本地工作区视图组合（2026-09-21）

- 已实现（this commit，Windows host）：LocalMusicView 组合来源操作、导入进度和分页曲目，单一滚动视口，订阅 revision 刷新；定向 analyze 零问题，视图/组件/session 13 项回归通过，补充组合断言后视图 3 项复跑通过。
- 目录选择/来源选择仍为父级回调，未接 iOS 平台授权或生产路由，无设备/出声证明。Apple 构建、security-scoped、免费账户签名续签及 parity 待办不变。

## 本地库会话管理（2026-09-21）

- 已实现（`bbfc739`，Windows host）：LocalMusicSession 组合共享库、导入控制器、解析器和来源选择，统一串行操作/关闭并提供列表 revision；定向 analyze 零问题，真实 Rust 会话/导入/播放 3 项回归通过。
- 未接 iOS 系统选择器、security-scoped 引用、生产页面或 PlayerService owner。Apple 构建/设备、真实出声、免费账户签名续签及 parity 待办保持开放。

## 本地导入关闭竞态（2026-09-21）

- 已修复（`7dc32b9`，Windows host）：共享控制器排队 start、异步 resume 和调度回调增加关闭屏障；恢复校验来源代际，旧会话清理不取消新扫描。定向 analyze 零问题，控制器/组件回归 10 项通过，含真实 Rust 服务与确定性响应闸门。
- 不新增平台权限或后台任务，不中断已进入 native 的单次操作。生产页面 owner 接线、Apple 构建/设备、security-scoped、免费账户签名续签及 parity 待办保持开放。

## 本地曲目分页组件（2026-09-21）

- 已实现（`2ca1aa8`，Windows host）：共享 LocalTrackList 每页 50 条，来源切换旧结果屏障、分页重试、离线/缺失禁播和稳定身份回调；定向 analyze 零问题，列表/导入组件/播放回归 10 项通过，含窄屏 200% 字体。
- 尚未接生产路由或 iOS 来源选择；库/授权 owner 和播放回调仍由上层组合。Apple 构建、security-scoped 生命周期、设备、免费账户签名续签和 parity 待办不变。

## 本地导入进度组件（2026-09-21）

- 已实现（`16a6a65`，Windows host）：共享 Miuix 导入进度卡片，支持进度、暂停/继续/取消/重试，错误隐藏原始路径；定向 analyze 零问题，组件/服务回归 9 项通过，显式系统明暗设置后面板 6 项复跑通过，覆盖 200% 字体和窄/宽布局。
- 未接系统选择器/生产路由，不是用户完整入口或设备证明；Apple 构建、security-scoped、真机、免费账户签名续签及 parity 待办保持开放。

## 本地导入交互控制（2026-09-21）

- 已实现（`e3117a5`，Windows host）：共享 LocalImportController 串行驱动既有 Rust 扫描，提供进度、暂停/继续/取消、显式重试和 shutdown 生命周期；定向 analyze 零问题，Flutter 控制器/导入/播放 3 项通过。
- 尚未接生产页面、iOS 选择器或后台任务，不是移动设备证明；调用方需等待 shutdown 后关闭库。Apple 构建、security-scoped 授权、真机、免费账户签名续签及 parity 待办不变。

## 本地元数据持久化（2026-09-21）

- 已实现（`bb5c0c1`，Windows host）：共享 SQLite v3 标签持久化、generation/资产快照写入屏障和分页查询。Rust 存储 30 项、FFI 专项 10 项、Flutter 回归 11 项、native build/定向 analyze 通过；旧库迁移及故障回滚、重开读取已覆盖。
- 仅保存按需解析结果，未接全库标签扫描/列表 UI；本轮无 Apple 构建或真实出声证明。security-scoped 授权、设备验证、免费账户签名续签及 parity 待办不变。

## 本地音频元数据（2026-09-21）

- 已实现（`2e20e63`，Windows host）：Rust 按需只读标签/音频属性，关闭封面读取并约束读取/返回文本；Dart 映射到本地播放显示和 MediaItem。Rust 专项 10 项、Flutter 播放/库回归 13 项、native build 和定向 analyze 通过。
- 有效生成 WAV 证明解析与接线，音频输出仍为测试替身；无真实出声/锁屏证明。尚未持久化标签索引或接选择器；security-scoped 生命周期、Apple 构建/设备、免费账户签名续签和 parity 待办不变。

## 本地播放接线（2026-09-21）

- 已实现（`9aa3339`，Windows host）：共享播放器接 LocalMediaResolver，保留 trackId/assetId，屏蔽本地曲目的在线解析/歌词请求与在线预取，解绑/文件缺失保留错误。Rust 播放专项 5 项、Flutter 播放批次 11 项与追加本地/启动 3 项通过；native build/定向 analyze 通过。
- 音频输出端为测试替身，不是解码/出声证明；尚无生产 UI 入口。未修改 iOS 平台授权或音频会话；security-scoped 生命周期、Apple 构建/真机、免费账户签名续签及 parity 待办仍开放。

## 本地文件解析（2026-09-21）

- 已实现（`1af8b88`，Windows host）：共享 Rust 按 assetId 解析已绑定目录中的普通文件，检查身份、来源/绑定代际、路径范围和文件状态；Dart 仅接收本地 URI。存储 25 项、FFI 专项 8 项、Flutter 回归 5 项、native build/定向 analyze 通过。
- 尚未接入播放器，不是音频播放证明。iOS security-scoped 生命周期、平台选择器、Apple 构建及设备验证未覆盖；免费账户签名/续签与 parity 待办保持开放。返回 URI 不提供持有文件句柄的竞态保证。

## 本地扫描根绑定（2026-09-21）

- 已实现（`8c1f971`，Windows host）：共享 native owner/Dart 增加来源、grantRef、generation 与 canonical 根目录绑定，Rust 专项 6 项、Flutter 5 项、native build/定向 analyze 通过。
- 此绑定不替代 iOS OS 授权、安全作用域引用解析与生命周期；Apple 链接、真实设备、免费账户签名/续签及 parity 待办不变。无新平台权限/ABI 符号，生产启动不变。

## 扫描进度重试（2026-09-20）

- 已实现（this commit，Windows host）：共享扫描 step 协议新增请求序号和最近成功响应重放，防止同请求重试继续枚举。Rust 专项 5 项、构建、定向 Dart analyze 通过；Flutter 批次 6 项通过、既有 lazy_plugin 30 秒超时，单独原样重跑通过；未放宽超时。iOS 授权根绑定、Apple 构建/设备及免费账户续签限制仍待验证。

## Dart 目录扫描控制（2026-09-20）

- 已实现（`ae364f7`，Windows host）：共享目录扫描协议的 worker-isolate Dart 控制与真实目录集成测试；7 项 Flutter 桥接/启动回归通过，定向 analyze 零问题，Windows native 构建通过。暂不接 iOS 选择器或安全作用域引用，不把路径接口当作平台授权。
- Apple 构建/真机、根目录绑定和免费账户签名/续签及既有 parity 待办不变。

## 目录扫描内部协议（2026-09-20）

- 已实现（`7e04820`，Windows Rust host）：共享 native owner 增加目录扫描启动/逐批推进/释放协议，专项 4 项通过；未新增导出 ABI、依赖或平台权限。
- 此接口仅为路径适配内部接线，iOS 安全作用域授权与根目录绑定、Dart 生命周期、Apple 构建和设备验证仍待完成。未更新 host DLL，不将 Rust 测试视为 iOS 证明；免费账户签名/续签及既有 parity 待办不变。

## 本地来源登记（2026-09-20）

- 已实现（this commit，Windows host）：共享 Rust 存储增加来源描述/不透明授权引用及失效状态，v1→v2 迁移保留资源身份。iOS bookmark 这里只保存引用键，不保存或解析平台凭据；安全作用域授权/续期及 Apple 真机验证仍待接入。
- 主机验证：Rust core/存储 57 项、FFI 140 项通过（1 项既有 ignore），Flutter 服务/启动回归 7 项通过；定向 analyze、core/存储 Clippy 与 Windows native 构建通过。真实 C ABI fixture 不代表 iOS 授权/设备测试，Apple SQLite 链接验证仍待执行；命令见本地音乐实施文档切片 10。
- 本轮不改签名/权限/生产启动，既有免费账户续签和跨平台 parity 待办保持可见。

## 本地音乐共享桥接依赖（2026-09-20）

- 已实现（`208a6ad`，Windows host）：本地 SQLite 存储接入共享 Rust FFI 和 Dart worker-isolate 服务；沿用 `baka_call`，不新增 C ABI 符号或 iOS 权限。
- 共享 native 依赖新增 bundled SQLite / UUID，Apple 静态链接、符号冲突及实际文件行为尚待验证；Windows native 构建及实际 C ABI 测试通过，仍不代表 Apple 链接已验证。
- 主机验证：Rust core/存储 52 项、FFI 串行全量 140 项通过（1 项既有 ignore），Flutter 本地桥接/启动 35 项及转场 23 项通过；定向 Dart analyze 零问题。`python -m unittest discover -s scripts -p test_ios_shell.py -v` 16 项通过，仅为静态工程检查。详细命令见 `docs/design/local-music/IMPLEMENTATION.md` 切片 9。
- 不改生产启动，不自动扫描文件或加载插件。iOS 文件授权、安全作用域引用、Files 导入、后台导入与实际播放尚未接入；既有 parity、免费账户签名/续签限制保持待办。

## 关于页面（2026-09-18）

- 已实现（this commit，Windows host）：设置中的 BakaMusic 入口启用共享关于页；接入作者/群组外链、离线微信/支付宝收款码与文件导出；新增 url_launcher 的 iOS 平台依赖。
- 用户文案统一为「支持开发者」，说明完全自愿、不解锁额外功能、不影响正常使用；简中、繁中、英文同步。文案调整不代表商店审核结论。
- 主机验证：关于页 9 项、多语言 13 项、导航 23 项，共 45 项通过；`flutter analyze --no-pub lib test` 零问题。Android ARM64 debug 构建通过，沿用现有 native 库；最终「支持开发者」文案包已重建通过（保留 package_info_plus KGP 未来兼容警告）。
- OS3 shader/配色、标志尺寸与滚动渐隐已移植；Flutter 模糊替代 Compose 专属纹理混色，差异见 `third_party/miuix_about/NOTICE.md`，尚未宣称跨 GPU 逐像素一致。
- 本轮不修改音频、下载、签名流程；Apple 编译、外链/Files 跳转、真机视觉和收款码识别待执行，既有 parity 和免费账户续签限制保持待办。主机截图不是设备证明。

## 本次 M4 后台下载准入（2026-09-18）

- 已实现（本提交；Windows host 验证，Apple/设备待验证）：Rust 新增 `baka_ios_background_download_policy`，按 URL/请求头
  分类。HTTPS 直连、常规媒体请求头可进入 URLSession；本机代理/局域网地址、非 HTTPS、URL 凭据、Cookie/Authorization、
  未知或特殊请求头走现有应用内下载。支持 IPv4 简写/数值形式、IPv6 映射、localhost/local 等识别；结果与错误不回显请求值。
- Dart 在 worker isolate 调用 Rust，提交前复查取消并使用同一份不可变请求头快照；受限资源及原生通道故障回退复用已解析的
  URL/音质，不重复调用插件。集成测试通过真实 loopback 文件传输验证单次解析、请求头、generation 与完整落盘。
- Swift background session 禁用系统 Cookie/凭据存储，request 禁止自动附加 Cookie。生产 FFI 清单/头文件、符号根及 XCTest
  清单同步为 **25 个活动 ABI**；新增 Swift 契约探针仍待 Apple 执行，没有新增 Cargo 依赖或启用归档 renderer。
- 验证（Windows / Rust 1.93.1 / Flutter 3.47.2 / Dart 3.13.2 / Python 3.13.5）：Rust 准入 **6 项**、扩展下载 **45 项**通过
  （45 项包含准入 6 项）；12 文件 Flutter 下载专项 **86 项**、iOS Python **80 项**通过；应用 `lib/test` 分析零问题。
  全项目分析仍有未修改的 third_party/just_audio **7 条** `use_super_parameters` info。复跑命令见
  [构建说明第 10 节](IOS_BUILD.md#10-后台下载准入2026-09-18)，日志留在忽略目录 `artifacts/ios-download-policy/`。
- Windows DLL/staticlib 构建及 `scripts/build-arm64-v8a.bat debug` 成功；Android 包内 **25 个 ABI**全部导出且无归档 renderer。
  保留 package_info_plus 的 KGP 未来兼容警告。没有执行 Apple 编译、模拟器、真机或自签；当前仍无 IPA。
- 初验记录：根目录旧 DLL 优先于 PATH 导致 11 项新符号查找失败，已备份并更新本地 DLL；集成 fixture 依次修正沙盒根形状、
  widget HTTP 的 400 stub 及 HttpOverrides 恢复 API。Python 首次 79 通过/1 失败是活动 ABI 数量断言未同步，现明确断言 25 个
  并包含新符号。以上均已重跑通过，不通过跳过测试或放宽校验处理。
- 范围仍是**提交前请求形状分类**，不验证 DNS 解析/重定向目的地或推算签名 URL 有效期；非 HTTP 资源转给既有链路不代表新增
  协议支持。现有 `waitingForForeground` 瞬时状态不等于完整挂起等待。下一步接入前后台暂停/恢复与真实等待展示，再验证系统
  传输、短时效/加密后处理和失败恢复；MV 系统后台传输、完整迁移、其他 parity 以及免费账户签名/真实 7 天续签门槛继续待办。
- 本轮 fast-context 工具未提供，使用文件读取与 rg；无关 AC4 计划和对话文件保持本地，未纳入提交。

## 本次 M2 iOS 音频路由与恢复（2026-09-17）

- 已实现（`efcd207`；Windows host 验证，Apple/设备待验证）：新增 `AudioRoutePlugin`，在系统通知中直接读取前后输出快照，
  覆盖启动后首次断连、蓝牙/AirPlay/有线/USB 输出移除及外部输出替换。输入端口和设备标识不进入事件；取消订阅移除 observer。
- 接续草稿时发现 audio_session 0.1.25 首次设备差量缺少历史快照、just_audio 默认中断监听与应用重叠，故采用原生快照，
  并仅在 iOS 关闭播放器内置监听，由应用统一处理音乐事件；Android 保持 noisy/播放器既有路径。无新音频权限或会话配置。
- 路由丢失同步暂停并取消加载/会话激活、中断结束以及 MV 返回的自动播放意图。外部输出仍存在时保持音乐播放；MV 仍有独立
  noisy/中断策略。中断暂停同时关闭解析中歌曲的 autoplay，恢复仅发出播放命令，避免整首播放 Future 堵住下一次系统中断。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2 / Python 3.13.5）：15 文件播放专项 **75 项通过**；iOS Python **79 项通过**；
  FFI 清单 **24 个活动符号**通过；`flutter analyze --no-pub lib test` 零问题；Dart 格式及 diff 检查通过。命令见
  [构建说明第 9 节](IOS_BUILD.md#9-音频路由与中断2026-09-17)，日志留在忽略目录 `artifacts/ios-audio-route/`。
- 扩展初验曾因新增会话测试缺少 foundation 导入出现 **62 通过 / 1 文件加载失败**，已补齐并完整重跑至上述 75 项通过；
  两条新增格式 lint 同时修正。全项目 `flutter analyze --no-pub` 仍报告未修改的 `third_party/just_audio` 中 **7 条**
  `use_super_parameters` info，未标成全项目零问题，未把依赖整理混入此提交。
- Android 回归：`flutter build apk --debug --target-platform android-arm64 --no-pub` 成功，复用已有 native 库；保留
  package_info_plus 的 KGP 未来兼容警告。本轮未改 Rust/ABI/导航/主题；无关 AC4 计划与对话文件保持本地。
- 下一步：macOS runner 编译新桥接并执行 `RunnerTests.testAudioRouteOutputSnapshots`，真机验证首次拔耳机、路由替换、
  来电结束与断连竞态、加载/激活期间断连、MV 返回和锁屏长播。以上主机模拟事件不是 Apple/真机证明；既有 parity、
  后台下载资格、完整迁移以及免费账户签名/真实 7 天续签门槛继续待办。当前仍无 IPA。

## 本次 M2 iOS 音频中断恢复（2026-09-16）

- 已实现（Windows host）：`PlayerService` 订阅 `audio_session` 的系统中断事件；中断开始时暂停当前音乐，
  记录播放意图，结束时仅在系统声明可恢复且中断前确实播放时恢复。事件串行化，重复 begin 幂等。
- 用户在中断期间主动暂停或停止会取消自动恢复；拔耳机的既有暂停行为保持不变。MV 页面继续使用自身的
  中断暂停策略，音乐与视频不会互相恢复对方的播放器。
- 验证（Windows / Flutter 3.47.2 / Python 3.13.5）：中断策略 **4 项通过**，播放/音频会话/媒体通知/恢复/切歌/MV
  专项 **42 项通过**，`flutter analyze --no-pub` 零问题，iOS Python 回归 **14 项通过**。Apple AVAudioSession、
  来电/Siri/耳机/蓝牙路由、锁屏长时播放和真机恢复仍待 macOS runner/设备证据。

## 本次 M4 iOS 后台下载落盘一致性（2026-09-15）

- 已实现（Windows host）：`URLSession` 完成文件先写入同目录隐藏暂存文件，再由 Dart 按响应状态、
  媒体类型、字节数与魔数校验，识别真实扩展名、分配唯一目标并原子改名；Rust generation 状态规则不变。
- 失败/取消/陈旧完成事件会清理当前任务的暂存文件；完成事件要求 taskId、generation 与预期暂存路径一致，
  防止任意路径进入下载账本。Swift 事件补充 HTTP 状态、Content-Type 和字节数元数据。
- 验证（Windows / Flutter 3.47.2 / Python 3.13.5）：后台下载专项 **11 项通过**，下载完整性/服务/目录/后处理
  专项 **53 项通过**，iOS Python 回归 **77 项通过**，`flutter analyze --no-pub` 零问题，FFI 清单 **24 个活动符号**通过；
  Apple 编译、后台恢复、锁屏网络与真机文件系统行为仍等待 macOS runner/设备证据。

## 导航回归定位修正（2026-09-14）

- 已验证（本提交，Windows host）：设置页懒加载列表先滚动构建入口，再执行可见性定位；保持首帧采样、返回状态及共享过渡断言。
- 三项导航测试文件合计 **23 项通过**，修复此前“插件管理”入口为空的测试失败；生产导航实现未改变。主机证据不代表设备验证。
- 导航修复提交：`0d7824f`。
- 本地化补齐已验证（本提交，Windows host）：补充“后台下载失败”英文/繁体词条，使用生成器同步 catalog；新增三语言输出断言。
  `flutter test --no-pub test/localization_test.dart` **13 项通过**，包含全 lib 静态 tr 词条覆盖、占位符及生成目录一致性检查。

## 本次 MV 下载与移动端布局（2026-09-14）

- 已实现（本提交，主机验证）：Rust MV 文件/HLS 下载及 fragmented MP4 音视频合并、独立 MV 任务账本、下载画质选择、进度/重试/导出与 PC 风格移动端工具栏。
- 七个外部插件模拟接口契约通过，插件文件无需修改；这不代表在线接口或设备全场景验证。具体支持范围及限制见 `MV_DOWNLOADS.md`。
- Windows 验证：Rust MV **13 项**、Flutter MV/下载 **76 项**通过，分析零问题；Android `:app:compileDebugKotlin` 成功；iOS FFI **24 个生产符号**通过。
  AVC/AAC 合并 fixture 经主机 ffprobe 双轨检查及 ffmpeg 解码通过。竖屏、横屏和窄屏 widget 渲染通过；未执行 Apple 构建或真机验证。
- 扩展回归：导航 **22 项通过、1 项失败**，`secondary_navigation_test.dart:114` 在设置页“插件管理”入口定位时为空；本次未修改设置页/过渡实现。
  上述两项现已修复，最新验证见本文顶部；此处保留 MV 功能提交时的检查记录。
- MV 任务独立于页面与播放档位；iOS 锁屏/系统挂起后的持续传输尚待单独接入和设备验证，不等同于现有音频 URLSession 后台链路。
- 保持既有 iOS 待补齐项、Apple 构建/真机验证和免费账户签名/续签限制可见。

## 本次共享 MV 媒体会话修复（2026-09-14）

- 已实现（本提交；共享 Dart 层、主机验证通过）：对齐桌面端，以打开的 MV 条目设置独立 `video:` 媒体标识、
  标题、歌手及 artwork/coverImg；同步视频实际时长、进度、倍速和播放状态。系统播放/暂停/定位/停止操作转发给 MV。
- 退出 MV 恢复音乐媒体信息；视频期间隔离迟到的歌曲元数据、时长、封面和蓝牙歌词更新。无歌曲时退出清空 MV 元数据。
- 验证（Windows）：`flutter test --no-pub test/mv_media_session_test.dart test/mv_playback_controller_test.dart
  test/playback_loading_test.dart test/mv_options_test.dart test/mv_player_surface_test.dart` **33 项通过**；
  `flutter analyze --no-pub` 零问题。包含初始加载失败、加载期间暂停、画质切换、通知栏控制及退出恢复回归。
- 关联画质修复 `aa55b5c`：Rust 兼容插件返回显示名称作为 videoQuality，防止重复档位；保留高帧率与臻品/杜比标签。
  `cargo test -p baka-ffi video_request --lib`（rust 目录）**4 项通过**，包括接口同结构的 8 档匿名 fixture。
- 扩展检查 `test/localization_test.dart` 发现现有 `lib/download/download_service.dart` 中“后台下载失败”缺失词条，
  当时未混入 MV 修复；现已独立补齐，验证见本文顶部。
- 待验证：iOS Now Playing、Android 通知栏、锁屏和后台播放需平台/真机证据；未执行 Apple 构建或真机验证。
  后续安装包含 Rust 更新的新构建，验证 MV 进入/退出、切档和系统按键。既有 iOS 待补齐项和免费账户签名/续签限制仍按本文及实施计划跟踪。

## 本次 M4 下载状态 FFI 契约（2026-09-14）

- 已实现（本提交；Rust/Flutter 主机验证通过，Apple/设备待接入）：新增
  `baka_download_state_transition` JSON C ABI。输入包含 `phase`、`generation`、`event`，可选
  `eventGeneration` 与失败 `error`；输出包含新 phase、generation、error、`accepted` 和拒绝 reason。
  旧 generation 回调保持无副作用，未知事件或字段返回 `baka_last_error`。
- Flutter 新增 `NativeDownloadState` 薄封装和 `DownloadService.transitionNativeState`，在 worker isolate
  调用并沿用 `baka_string_free` 所有权规则；后续账本与 iOS `URLSession` 可复用同一事件格式。
- 本轮范围仍不接后台传输、不改变现有前台下载流程、不执行 IPA/Xcode 构建；状态机桥接、Apple 回调和设备
  生命周期属于后续工作。
- 验证（Windows / Rust 1.93.1 / Flutter 3.47.2 / Dart 3.13.2）：Rust `download_state` **10 项通过**，
  `rustfmt --check`、`flutter analyze --no-pub`、`python scripts/ios_ffi.py check`（**24 个活动符号**）通过。
  iOS XCTest 仅新增契约覆盖，尚未在 Apple runner 执行。
- 下一步：把 `DownloadTask` 五态映射到该契约并接入 URLSession 回调，覆盖重启重入、取消后完成和乱序事件；
  保持 Apple 编译、签名和真机验证状态分开记录。

## 本次 M4 下载账本 native phase（2026-09-14）

- 已实现（本提交；Flutter/Rust 主机验证通过，Apple/设备待接入）：`DownloadTask` 新增
  `nativePhase` 持久化字段，覆盖 `queued`、`resolving`、`transferring`、`postprocessing` 与终态，
  并在解析开始、传输开始、后处理和完成/失败/取消路径更新。旧账本缺失该字段时按五态安全回退。
- 重启恢复会把中断中的解析/传输/后处理任务重新置为 `queued`，终态文件缺失会同时标记 Flutter
  与 native phase 为失败；`copyWith(state: ...)` 会自动保持两套状态一致，明确传入 phase 时保留细分阶段。
- 本轮未直接调用新 FFI，避免在本地旧 native 库尚未重建时阻断前台下载；URLSession 回调接入后读取该字段
  并调用同一 JSON ABI。未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：下载账本/服务/质量/路径专项 **22 项通过**，`flutter analyze --no-pub`
  零问题；Apple/设备生命周期仍待 GitHub macOS runner 与用户设备验证。
- 下一步：在 URLSession 桥接中以 `nativePhase` 和 generation 处理乱序回调，补充后台恢复与取消后完成测试。

## 本次 M4 URLSession 后台下载桥接骨架（2026-09-14）

- 已实现（本提交；Swift/Dart 主机契约通过，Apple/设备待验证）：新增
  `BackgroundDownloadPlugin`，使用固定 background `URLSession` 接收任务，保存 task description 中的
  `taskId`、generation 和目标路径，并通过 EventChannel 发出 progress/completed/failed/cancelled 事件。
  `AppDelegate` 接管 `handleEventsForBackgroundURLSession`，冷启动时保留完成回调直到系统事件结束。
- 目标文件仅允许落在 Application Support 或 Documents；Dart 新增
  `IosBackgroundDownload` 通道封装和事件解析。该层不直接决定状态接受规则，后续把事件提交给 Rust JSON ABI。
- 本轮只完成桥接骨架和参数/路径边界，不改变当前前台 Dart `HttpClient` 调度，不宣称后台传输或真机恢复已完成，
  未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS shell 契约 **14 项通过**，下载专项回归 **22 项通过**，
  `flutter analyze --no-pub` 零问题；Swift 编译、Apple 生命周期和设备网络行为待 GitHub macOS runner 验证。
- 下一步：将事件映射为 native phase/generation 转换，接入账本更新和 URLSession 重启恢复，补充取消后完成、乱序
  回调及目标文件原子替换测试。

## 本次 M4 后台事件路由（2026-09-14）

- 已实现（本提交；Dart 主机测试通过，Apple/设备待验证）：新增
  `IosBackgroundDownloadCoordinator`，将 progress（解析阶段）、completed（传输阶段）、failed 和 cancelled
  路由到 Rust 状态事件名；重复 progress 在传输阶段保持账本不变，completed 只推进到 `postprocessing`，由
  Flutter 后处理和完整性校验决定最终完成。
- 路由层在调用 FFI 前检查 event generation，旧回调返回 `stale_generation`；转换器可注入，便于 URLSession
  真机接入前验证乱序和终态边界。尚未自动修改 `DownloadService` 任务，避免后台文件尚未完成校验就标记完成。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：后台事件解析/路由 **4 项通过**，`flutter analyze --no-pub`
  零问题；未执行 Swift 编译、Apple 后台唤醒和真机网络测试。
- 下一步：在 `DownloadService` 中接入 coordinator，完成目标文件校验后运行后处理，再持久化 phase 和任务状态。

## 本次 M4 后台事件接入下载账本（2026-09-14）

- 已实现（本提交；Dart 主机验证通过，Apple/设备待验证）：`DownloadService.handleIosBackgroundEvent`
  按 taskId/generation 查找任务，将 progress 更新到账本；failed/cancelled 写入对应终态；completed 先读取
  目标文件并执行媒体魔数校验，再进入现有歌词/封面/标签后处理，最后持久化 completed 与文件大小。
- 完成事件具备幂等保护；处理期间若任务 generation 已变化则丢弃结果，避免旧后台回调覆盖重试任务。后台路由器
  支持注入，主机测试不需要加载旧 native DLL。
- 本轮仍未在 iOS 真机执行 URLSession 下载、文件提供器或网络中断恢复；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：后台路由测试 **4 项通过**，下载/账本专项 **8 项通过**，
  `flutter analyze --no-pub` 零问题，iOS Python 回归 **77 项通过**。
- 下一步：在 GitHub macOS runner 重建 Rust 库后进行 Swift 编译，接入真实 EventChannel，验证冷启动、乱序、取消后
  完成以及后处理失败重试。

## 本次 M4 后台启动恢复闭环（2026-09-14）

- 已实现（本提交；Dart/Swift 主机契约通过，Apple/设备待验证）：`BackgroundDownloadPlugin.tasks()` 返回
  `taskIdentifier` 与 URLSession 状态；`DownloadService` 启动时订阅 EventChannel 并对账仍在运行/暂停的任务，
  仅在 generation 一致时将本地任务恢复为 downloading，旧任务保持不变。
- `closeForTesting` 会释放后台事件订阅；后台 session 的系统唤醒完成回调继续等待
  `urlSessionDidFinishEvents`，避免提前结束生命周期。
- 本轮未执行 Apple 编译、冷启动唤醒、网络中断恢复或真机验证；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归 **77 项通过**，后台下载/账本专项与
  Flutter 分析通过，FFI 清单 **24 个活动符号**保持一致。
- 下一步：在 macOS runner 验证 Swift API 与真实后台任务标识，补充 session 重建、旧任务清理和跨重启事件顺序测试。

## 本次 M4 iOS 队列启动接线（2026-09-14）

- 已实现（本提交；Dart 主机契约通过，Apple/设备待验证）：`DownloadService._pump` 在 iOS 分支先解析音源，
  然后调用 `IosBackgroundDownload.start` 提交 URL、请求头、目标路径和 generation；任务保持 downloading/
  transferring，完成后的文件校验与后处理继续由 EventChannel 账本路径负责。Android/桌面仍使用原有 Dart
  `HttpClient` 流程。
- iOS 启动失败会沿用现有失败状态和重试 generation；取消解析阶段仍由 `DownloadCancellationToken` 拦截，
  不会提交新的后台任务。
- 本轮未执行 Apple 编译、真实 URLSession 启动、网络中断或设备锁屏验证；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归 **77 项通过**，下载/后台专项和 Flutter
  分析通过，FFI 清单 **24 个活动符号**保持一致。
- 下一步：在 macOS runner 验证队列提交与 `URLSessionTask` 标识，处理已有后台任务去重、前台回退和真实重试。

## 本次 M4 后台任务去重与重试（2026-09-14）

- 已实现（本提交；Swift/Dart 主机契约通过，Apple/设备待验证）：后台 `start` 在创建任务前查询同
  `taskId` 的现有 URLSession 任务；generation 相同且仍有效时复用并返回 `reused=true`，旧 generation
  任务先取消后再创建新任务，避免重启或重复点击产生并行下载。
- 取消事件携带原任务 generation；任务列表和事件均带 `taskIdentifier` 与 URLSession 状态，便于启动对账和
  重试隔离。
- 本轮未执行 Swift 编译、真实 URLSession 去重、网络中断或真机测试；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归 **77 项通过**，下载/后台专项与
  Flutter 分析通过，FFI 清单 **24 个活动符号**保持一致。
- 下一步：在 macOS runner 验证 `URLSessionTask` 实际状态值和去重时序，补充前台回退与失败重试策略。

## 本次 M4 iOS 前台回退（2026-09-14）

- 已实现（本提交；主机验证通过，Apple/设备待验证）：后台 `URLSession` 提交遇到
  `PlatformException` 或 `MissingPluginException` 时，保留当前 generation，将任务 phase 标记为
  `waitingForForeground`，随后复用现有可恢复 Dart 下载、校验和后处理流程；取消令牌仍优先生效。
- 该回退只处理原生通道不可用/暂时失败，不改变正常 URLSession 事件路径，也不自动递增 generation，避免一次平台故障制造重复任务。
- 本轮未执行 Swift 编译、真实通道故障注入、锁屏/网络中断或真机测试；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归、Flutter 分析和后台下载专项通过；Apple/设备行为仍待 macOS runner。
- 下一步：在 macOS runner 验证桥接故障回退与 URLSession 失败后的有限重试策略，确认不会产生重复目标文件。

## 本次 M4 iOS 瞬时失败重试（2026-09-14）

- 已实现（本提交；主机验证通过，Apple/设备待验证）：URLSession 失败事件附带 NSError domain/code；Dart 仅对超时、找不到主机、连接中断、无网络和蜂窝受限等明确暂态网络 code 自动重排，单任务最多 2 次，
  每次递增 generation 并重新进入队列。
- 达到上限或遇到内容/解析/校验等非网络错误后保持 failed，用户仍可手动 retry；成功或手动 retry 会清理本次自动重试计数，旧回调按 generation 丢弃。
- 本轮未执行 Swift 编译、真实网络中断/蜂窝策略或真机测试；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归与 Flutter 后台下载专项通过，Apple/设备行为待 macOS runner。
- 下一步：在 macOS runner 注入 URLSession 暂态错误，验证重试上限、取消竞态和目标文件不会重复生成。

## 本次 M4 iOS 取消竞态（2026-09-14）

- 已实现（本提交；主机验证通过，Apple/设备待验证）：取消任务时递增 generation，并在 iOS 主动调用
  `IosBackgroundDownload.cancel` 取消对应 URLSession 任务；随后到达的旧取消/完成/失败事件会在 Rust/Dart
  generation 检查处丢弃，不会把已取消任务重新标记为 completed。
- 删除临时文件仍由原有 `deletePartial` 选项控制；非 iOS 平台保持原取消流程。
- 本轮未执行 Swift 编译、锁屏取消、取消后完成或真机验证；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归、Flutter 分析和后台下载专项通过；Apple/设备行为待 macOS runner。
- 下一步：在 macOS runner 验证取消时序、重复 cancel 幂等性和重试 generation 的连续性。

## 本次 M4 iOS 孤儿任务恢复（2026-09-14）

- 已实现（本提交；主机验证通过，Apple/设备待验证）：启动对账记录 URLSession 活动任务；本地仍为 downloading
  但原生任务已消失的孤儿记录会重新置为 queued、递增 generation 并重新进入队列，迟到回调不会覆盖新一代任务。
- 仍存在的 URLSession 任务按原 generation 恢复为 downloading；未知 taskId 不写入本地账本，避免外部任务污染下载记录。
- 本轮未执行 Swift 编译、系统回收后台任务、冷启动重排或真机验证；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归、Flutter 分析和后台下载专项通过；Apple/设备行为待 macOS runner。
- 下一步：在 macOS runner 注入 session 任务消失场景，验证重排与旧回调隔离。

## 本次 M4 iOS session 回调收尾（2026-09-14）

- 已实现（本提交；主机契约通过，Apple/设备待验证）：AppDelegate 收到未知 background URLSession identifier
  时立即调用 completionHandler，避免无关 session 因 Runner 不拥有其事件而持续等待；已知下载 session 仍按原流程缓存并在
  `urlSessionDidFinishEvents` 后完成。
- 本轮未执行 Swift 编译、系统多 session 回调或真机验证；未执行 IPA/Xcode 构建。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：iOS Python 回归通过；Apple/设备行为待 macOS runner。
- 下一步：在 macOS runner 验证已知/未知 identifier、冷启动回调和完成回调只触发一次。

## 本次 M4 下载任务 generation 接入（2026-09-14）

- 已实现（本提交；主机验证通过，URLSession/Apple/设备待接入）：将 Rust 状态规则所需的任务 generation 写入 Flutter 下载账本，覆盖新建、恢复、重试和
  JSON 持久化；现有下载五态、队列调度和 `.part` 命名保持不变。
- generation 从 0 开始，重试或替换失败任务时递增；旧账本缺失字段按 0 恢复，异常值限制在安全范围内。
  本轮不接 URLSession 或后台回调，避免把持久化字段误标为后台下载完成。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：`track_quality_picker_test.dart` 与设置/本地化
  专项 **26 项通过**，`flutter analyze --no-pub` 零问题，格式和 diff 检查通过。
- 下一步：将 generation 接到 Rust 状态快照与 iOS 后台回调映射，覆盖重启重入、取消后完成和乱序事件。

## 本次 iOS 自签续签记录（2026-09-14）

- 已实现（本提交；主机验证通过，Apple/签名工具/设备待验证）：在 iOS 设置页增加“安装与续签”共享卡片，允许用户记录最近一次自签/续签日期并清除记录。
  仅保存用户主动输入的日期，不从安装时间推算有效期，也不读取或展示未经验证的 profile 到期时间。
- 偏好键为 `ios.lastRenewalDate`，日期输入限制在 2020 年至当前日期；异常或未来值启动时自动忽略，清除记录不会影响应用或签名状态。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：设置键盘/本地化/播放设置专项 **25 项通过**，
  `flutter analyze --no-pub` 零问题，`python -m unittest scripts.test_ios_shell -v` **11 项通过**。
  未执行 Apple 编译、签名工具读取、通知授权或真实 7 天续签观察。
- 下一步：在首轮 GitHub macOS 构建和用户自签后记录实际工具/系统结果；再决定是否接入本地通知提醒，
  不把估算日期当作 profile 有效期证明。

## 本次 M4 下载状态规则基础（2026-09-14）

- 已实现（本提交；Rust 主机规则通过，Flutter/Apple/设备待接入验证）：在 Rust 增加可恢复下载状态机规则，明确解析、传输、等待前台、后处理、完成、失败、取消
  和重试的合法转换，并用 generation 拒绝旧回调覆盖新一代任务。
- 本轮范围：只实现 Rust 纯规则和单元测试，不接 URLSession、不改变现有 Flutter 下载状态或执行构建。
  已覆盖直连完成、等待前台恢复、失败原因、取消终态、重试 generation 和旧回调隔离。
- 验证（Windows / Rust 1.93.1）：`rustfmt --check crates/baka-ffi/src/download_state.rs` 通过，
  `cargo test -p baka-ffi download_state --locked -j 1 -- --test-threads=1` **7 项通过**。
- 下一步：将状态快照接入下载账本，再实现 URLSession 后台桥接；Apple/设备生命周期仍待验证。

## 本次 iOS 下载文件导出（2026-09-14）

- 已实现（本提交；主机契约通过，Apple/设备待验证）：为已完成下载增加受控 Files 导出入口。原生层直接复制应用沙盒内文件到临时导出目录，避免
  Dart 将整段音频载入内存；路径限定在 Application Support/Documents，导出取消或失败清理临时文件。
- 新增 `saveFile` 通道和下载页 iOS 菜单，桌面/Android 保持既有行为；原生层解析符号链接并拒绝越界
  路径、目录和不存在文件，沿用 UIDocumentPicker 的取消/关闭清理。新增导出文案三语支持。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：备份/横屏下载页专项 **12 项通过**，
  `flutter analyze --no-pub` 零问题，`python -m unittest scripts.test_ios_shell -v` **10 项通过**。
  未执行 Apple 编译、UIDocumentPicker UI、真机大文件导出和外部文件提供器验证。
- 下一步：在首轮 GitHub macOS 构建后验证 iPhone/iPad 大文件导出、取消/失败清理和越界路径错误提示；
  后台下载和任务后处理继续按 M4 推进。

## 本次 iOS Files 导入导出统一接线（2026-09-14）

- 已实现（本提交；主机契约通过，Apple/设备待验证）：将备份、封面和歌词的 iOS 文件操作统一切换到已有 `DocumentsPlugin`，保持系统 Files
  选择器、取消结果和安全作用域策略；桌面平台继续使用本地 Documents 兜底，Android 行为保持不变。
- `BackupFileService.saveBytes`、`save` 和 `pick` 在 iOS/Android 共用 `cc.baka.music/documents`
  通道；iOS 导出由 `UIDocumentPickerViewController` 处理，导入继续使用安全作用域读取，取消不会写入
  本地 Documents。新增 shell 契约检查，避免后续回归到桌面兜底。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：`flutter test --no-pub --concurrency=1`
  备份/Inbox/插件专项 **15 项通过**，`flutter analyze --no-pub` 零问题，`python -m unittest
  scripts.test_ios_shell -v` **10 项通过**。未执行 Apple 编译、UIDocumentPicker UI、真机导出或
  外部文件提供器生命周期验证。
- 下一步：在首轮 GitHub macOS 构建后验证 iPhone/iPad Files 导入导出、取消/失败清理及外部提供器
  的冷/热启动时序；后台下载和任务后处理继续按 M4 推进。

## 本次 iOS 下载索引相对化（2026-09-14）

- 进行中：完成 Rust `download.storage.ios.v1` 索引迁移与 Flutter 接线。默认目录保存为
  `ApplicationSupport/Music/BakaMusic` 相对标识；任务记录使用 `application_support`、
  `documents`、`legacy_music` 或 `unresolved` 相对位置，容器 UUID 变化时按当前根目录重新解析。
- 已实现：旧 `download.directory` / `download.tasks.v1` 作为兼容来源保留；已存在的音频、歌词和
  `.part` 文件不搬移不删除；陌生路径、越界路径、符号链接越界和非法快照隔离为失败记录，不自动重试。
  新索引写入失败时保留内存队列并显示提示，不阻塞应用启动。
- 验证（Windows / Rust 1.93.1 / Flutter 3.47.2 / Dart 3.13.2）：Rust `download_paths`
  **13 项通过**，下载目录/选择器/服务专项 **19 项通过**，`flutter analyze --no-pub` 零问题，
  `python scripts/ios_ffi.py check` **23 个活动符号通过**。Apple 编译、真实沙盒写入、覆盖安装恢复、
  签名和真机续签仍待 GitHub macOS runner 与用户设备验证。
- 范围决策：本轮只迁移索引和路径解析，不实现物理目录搬移、URLSession 后台下载或完整跨签名身份迁移；
  相关 M3/M4 待办继续保留。

## 本次 iOS 下载路径恢复（2026-09-13）

- 进行中：在 `1c4f14d` 默认沙盒目录修复之上，核对目录偏好与已保存任务的绝对路径，优先将路径识别、相对标识和旧记录兼容策略放入 Rust，Flutter 负责系统目录定位和已有偏好接线。
- 本轮先处理容器路径变化后的定位与旧记录保护，明确现有文件/临时文件的迁移边界，补容器变化、非法路径与保存失败测试；不把记录重定位当作已实现后台下载或跨签名身份完整迁移。
- 范围决策：实施不搬文件的索引迁移；旧根目录 Music 下的已知任务继续引用该容器内原位置，新默认目录保持 Application Support。新 iOS 账本独立版本化、单次写入，旧偏好原样保留；陌生路径隔离为待处理记录，不按文件名猜测位置、不自动读写或重试。物理目录合并/搬移和完整迁移包继续独立待办。
- 当前 Windows 主机；`0fd9a9a` 已准备 GitHub 未签名 IPA 工作流，仓库地址/首次 Apple 构建及用户自签设备结果仍待提供。保留未跟踪对话文件，继续分别记录主机、Apple、真机与真实 7 天续签验证。

## 本次蓝牙歌词句间保持（2026-09-13）

- 已实现（本提交；主机专项通过，设备待验证）：标题发布层去掉“行仍处于演唱区间”的额外限制，直接使用已有 Rust 时间轴保留的行锚点；句间空档/尾奏保持上一句，拖动/偏移按新位置重新选句，前奏/切歌/关闭/无歌词仍清理标题。Rust 解析、时间轴实现与 ABI 保持原样。
- 新增回归先在旧发布逻辑上复现 **6 项失败、9 项通过**，含实际 MediaItem 标题在句间变回歌名；原 Rust 锚点/active 标记测试通过，确认问题位于发布层。修复后 8 文件专项 **53 项通过**，覆盖句间边界、直接定位空档/尾奏、前后拖动、正负偏移、去重、无歌词/失效请求清理、主唱优先及媒体身份/封面保留。
- 验证环境：Windows / Flutter 3.47.2 / Dart 3.13.2；`flutter analyze --no-pub` 零问题，3 文件格式检查与本项 diff 检查通过。专项命令：`flutter test --no-pub --concurrency=1 test/bluetooth_lyrics_test.dart test/native_lyric_math_test.dart test/playback_settings_test.dart test/bluetooth_lyric_preference_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/lyric_offset_test.dart test/localization_test.dart`。PATH 前置既有 `rust/target/debug`，检查子进程排除 loopback 代理影响；修复前后日志保留于忽略目录 `artifacts/bluetooth-lyric-hold/`。
- 本轮只处理歌词标题发布策略，不调整设置布局或导航，未执行应用打包、Rust 重编译或 Apple/真机验证。后续检查真实锁屏/车机句间刷新与尾奏/停止；既有 parity 与免费账户签名/续签继续待验证，同期 IPA 构建准备记录与播放器修改保持独立。

## 本次播放设置顺序与默认值（2026-09-13）

- 已实现（本提交；主机专项通过，设备待验证）：将“与其他应用同时播放”移至共享播放卡片末尾；蓝牙歌词在未保存偏好时默认开启，保留已有开关选择。两项共用 Android/iOS 设置接线，音频会话、Rust 歌词处理和导航主题保持原样；已逐段复核设置容器，选项继续留在对应卡片内。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：9 文件专项 **68 项通过**，包含真实设置页 Android/iOS 平台分支、深浅主题、320/840 宽及 2 倍字号下的末行顺序/共享容器，蓝牙歌词初始开启与保存选择、三语开关、媒体标题/偏移及混音回归；`flutter analyze --no-pub` 零问题。
- 专项命令：`flutter test --no-pub --concurrency=1 test/playback_settings_test.dart test/bluetooth_lyric_preference_test.dart test/bluetooth_lyrics_test.dart test/audio_mixing_preference_test.dart test/audio_mixing_settings_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/lyric_offset_test.dart test/localization_test.dart`。PATH 前置既有 `rust/target/debug`，检查子进程排除主机代理对 loopback 的影响。
- 初次新增页面 fixture 的平台覆盖变量在框架检查后才回收，8 项触发测试隔离断言；改用 `TargetPlatformVariant` 后上述专项全部通过。初次与复跑日志留在忽略目录 `artifacts/playback-settings/`，不混同产品缺陷或设备证据。
- 未改原生 ABI、导航或主题，未执行应用打包、Apple 编译或真机测试。后续仍需验证真实蓝牙/锁屏和已保存选择的跨版本设备行为；既有 parity、免费账户签名/续签限制保持待办。本提交只收录本项设置、测试与文档，保留既有播放器修改和对话记录。

## 本次 GitHub 未签名 IPA 构建准备（2026-09-13）

- 已实现（本提交；主机检查通过，Apple/自签待验证）：新增 `.github/workflows/ios-unsigned.yml` 手动入口，复用 Rust 双切片和未签名设备 Release 构建，再封装 IPA、SHA256SUMS、来源清单与说明。固定 macOS 15 ARM64 runner、Xcode 26.3、Flutter 3.47.2 完整 revision 和官方 Actions SHA；Rust 继续读取仓库 1.93.1 pin，实际工具版本与解析锁文件保留在 diagnostics artifact。
- 用户已确认本地无 Mac，准备建立 GitHub 仓库；使用 GitHub 托管 macOS runner 构建，用户在自己的电脑上自签测试。Apple 账户、证书和 provisioning profile 留在用户侧，仓库和 CI 不接收签名秘密。
- 封装接入 Release app 全树/权限/链接 hash 收据，复查活动 ABI、来源、设备 Info.plist、AOT/engine 及每个 Mach-O 的架构/平台/最低系统，排除扩展、Debug kernel、签名资料和越界链接；输出仅写入仓库 build 内的生成目录，失败回滚，回滚失败保留恢复目录。工作流只读、不自动发布 Release，成功 IPA 与诊断分开上传，失败时也尝试保留已有诊断，保留期 14 天。完整发行审计和模拟器运行门禁仍待补充。
- 复核新增回归先复现 **1 失败、1 错误、1 通过**：`vtool` 的链接器 `version` 被误当最低系统，以及小文件强制 ZIP64；已按 load command 区分 `minos`/旧版 `version`，改用已知文件大小按需 ZIP64。普通 ZIP、按需 ZIP64、每个 framework 的最低系统和发布回滚均纳入主机 fixture，不作为真实 Apple 工具或签名工具兼容证明。
- 验证（Windows / Python 3.13.5 / Flutter 3.47.2 / Dart 3.13.2）：`python -m unittest discover -s scripts -p 'test_ios_*.py' -v` **73 项通过，无跳过**；`python scripts/ios_ffi.py check` **22 个活动符号通过**；`flutter pub get --enforce-lockfile` 成功，`flutter analyze --no-pub` 零问题；`flutter test --no-pub --concurrency=1 test/download_directory_path_test.dart test/download_directory_picker_test.dart` **17 项通过**。
- 辅助检查：Black 24.10.0 的 5 文件 `--check`、`ios_build.py --plan`、`ios_package.py --plan`、Actionlint 1.7.7 工作流检查、3 个 shell wrapper 的 Git Bash `-n`、5 份文档的 36 个本地链接/代码围栏及 diff 空白检查通过。命令/复核前失败/最终结果日志留在忽略目录 `artifacts/ios-github-build/`；Flutter 检查子进程排除 loopback 代理，未调整应用网络配置。
- [构建说明](IOS_BUILD.md) 与 [自签测试手册](IOS_SELF_SIGNING.md) 已补仓库准备、artifact 校验、Windows 自签、首轮测试和真实续签回报。优先取得第一轮远程 Apple 构建结果；下载路径相对化/旧任务迁移、后台下载、播放生命周期及其他 parity 继续独立推进，本轮未改 Rust/Flutter/Swift 业务或 ABI、未重跑全量 Flutter/Rust/Android 构建。
- 仓库地址尚未提供；本提交只保存本地接线，没有创建远程仓库、推送或触发运行。当前仍无真实 IPA/Apple 编译、模拟器、真机及免费账户 7 天到期/续签通过证据；固定版本/远程 refs 核对和 Windows fixture 不解除这些门槛。同期播放改动及对话记录保持独立。

## 本次 iOS 下载沙盒路径（2026-09-13）

- 已实现（本提交；主机专项和 Android 构建通过，Apple/设备待验证）：iOS 默认目录改为系统 Application Support 下的 `Music/BakaMusic`，不再从 Documents 父目录推导，每次默认值查询重新获取当前容器。Android 公共音乐目录和 Windows/macOS/Linux 的 Documents 同级 Music 策略保持原样。
- 已补 14 项跨平台路径测试，覆盖目录来源、平台分隔符、Unicode/空格/尾分隔符、Windows UNC、模拟容器变化、查询失败传播和运行时 OS 与 UI 平台隔离。保留旧目录策略的基线运行复现 **6 项失败、8 项通过**；修复后连同既有下载/FFI 回归共 **71 项通过**。
- 主机检查（Windows / Flutter 3.47.2 / Dart 3.13.2 / Python 3.13.5）：`flutter analyze --no-pub` 零问题；`python -m unittest discover -s scripts -p "test_ios_*.py" -v` **43 项通过**；`python scripts/ios_ffi.py check` **22 个活动符号通过**。Flutter 使用既有 Windows host DLL，本轮未改 Rust 源码或重跑 Rust workspace；全量 Flutter 的既有布局问题保留原账本，不声称本轮全量回归通过。
- 下载/FFI 专项命令：`flutter test --no-pub --concurrency=1 test/download_directory_path_test.dart test/download_directory_picker_test.dart test/download_service_test.dart test/download_integrity_test.dart test/download_postprocess_test.dart test/download_tags_ffi_test.dart test/download_lyric_ffi_test.dart test/download_quality_policy_test.dart test/quality_download_ffi_test.dart test/native_library_test.dart`；PATH 前置 `rust/target/debug`。
- 构建：`flutter build apk --debug --target-platform android-arm64 --no-pub` 成功，沿用已有 Android Rust 产物；保留既有 package_info_plus KGP 迁移提示。构建针对当前工作区（含既有播放器未提交修改），不是洁净发行或设备证明；本提交只收录下载路径及其测试/文档。
- 首次测试加载受主机 HTTP 代理影响，回环 WebSocket 握手返回 400；只对检查子进程清除代理并排除 loopback 后正常执行，未改应用网络设置。日志保留于忽略目录 `artifacts/ios-download-path/`。
- 范围：只修正未保存自定义路径及恢复默认操作的路径选择，既有 `download.directory` 偏好、任务 `filePath` 和旧文件保持原样，绝对路径迁移/相对标识仍待 M3/M4。系统目录定位沿用 path_provider，目录准备与下载后处理继续使用已有 Rust 接口；未调整设置 UI、导航、Swift 通道或原生 ABI。
- 当前为 Windows 主机；Apple 编译、真实沙盒写入、覆盖安装后的目录恢复和免费账户签名/续签仍待设备验证。保留工作区既有播放器修改与对话记录，独立提交本项。

## 本次外部文件页面消费（2026-09-13）

- 已实现（本提交；代码级检查通过，Apple/设备待验证）：设置页监听外部文件队列，对 `.json` 备份逐个显示导入确认，成功导入后删除 Inbox 副本，取消或读取失败保留错误提示；插件页对 `.js`/`.mjs`/`.ts` 文件执行同样的确认、Rust 导入和成功清理流程。
- 备份导入逻辑抽为共享 payload 流程，手动 Files 导入、外部冷/热启动导入沿用相同的歌单、收藏和插件恢复规则。外部插件失败不删除沙盒文件，避免脚本损坏时丢失源文件。
- 修复忙碌窗口：外部文件到达手动备份/插件操作期间会保留在队列，相关操作结束后主动 drain，不依赖下一次系统事件触发。
- Inbox 维护：Dart 初始化时调用原生 `cleanupInbox`，删除 Application Support/Inbox 中超过 7 天的普通文件；清理失败不阻塞启动，也不触碰仍在保留期限内的未知扩展名文件。
- 验证（Windows / Flutter 3.47.2 / Python 3.13.5）：`flutter analyze --no-pub` 零问题；外部文件测试 **2 项通过**；本地化与页面消费回归 **14 项通过**；`python -m unittest scripts.test_ios_shell` **9 项通过**；本地化目录已重新生成。未执行 Apple UI、冷/热启动实际回调或真机导入确认。
- 遗留：当前只按扩展名分流，未知扩展名仍留在 Inbox；需要 Mac/真机验证弹窗展示时机、重复事件、取消后重试策略和 Inbox 清理。M3 页面消费继续完善。

## 本次外部文件冷/热启动队列（2026-09-13）

- 已实现（本提交；代码级检查通过，Apple/设备待验证）：`SceneDelegate` 同时处理冷启动 `connectionOptions.urlContexts` 和运行中 `openURLContexts`，`DocumentsPlugin` 在 security-scoped 有效期内将文件复制到应用支持目录 `Inbox`，再通过 `cc.baka.music/documents/events` 发送给 Dart。
- 新增 `ExternalDocumentInbox`，在 Dart `main()` 绑定完成后立即订阅并保留待消费队列；每个记录包含原始显示名、沙盒路径和读取错误，成功处理后由消费者删除临时文件。单文件复制上限 20 MiB，避免把外部 URL 生命周期带入业务层。
- 验证（Windows / Flutter 3.47.2 / Python 3.13.5）：`flutter analyze --no-pub` 零问题；`flutter test --no-pub test/external_document_inbox_test.dart` **2 项通过**；`python -m unittest scripts.test_ios_shell` **9 项通过**。未执行 Swift 编译、SceneDelegate 生命周期、冷/热启动系统回调或真机文件访问。
- 遗留：备份设置页和插件页尚未消费该队列；下一步接入按扩展名/内容校验的导入提示，并覆盖取消、失败、重复打开和 Inbox 清理。M3 继续进行中。

## 本次 WebDAV 凭据 Keychain 接入（2026-09-13）

- 已实现（本提交；主机验证通过，Apple 编译/设备待验证）：新增 `KeychainPlugin.swift` 与 Dart `KeychainStorage`，iOS 使用稳定的 `cc.baka.music` service 写入 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`。WebDAV 设置页首次读取时迁移旧 SharedPreferences 密码，后续 iOS 保存/读取均走 Keychain；Android/桌面仍沿用原有 SharedPreferences 路径。
- 稳定 service 不依赖运行时 Bundle ID，覆盖改签名身份的恢复路径；Keychain 只保存密码值，URL/用户名及备份格式不变。未新增额外 entitlement 或共享容器声明。
- 验证（Windows / Flutter 3.47.2 / Python 3.13.5）：`flutter analyze --no-pub` 零问题；`flutter test --no-pub test/keychain_storage_test.dart` **2 项通过**（显式绕过本机代理访问回环测试端口）；`python -m unittest scripts.test_ios_shell -v` **8 项通过**；`ios_ffi.py check` 22 个符号保持通过。
- 遗留：Mac 上需确认 Security.framework 链接、Keychain 首次解锁行为、改 Bundle ID 覆盖安装及卸载重装策略；真机验证前不宣称凭据迁移完成。M3 继续进行中。

## 本次 Files 与系统分享桥接（2026-09-13）

- 已实现（本提交；主机契约通过，Apple 编译/设备待验证）：新增 `DocumentsPlugin.swift` 与 `SharePlugin.swift`，注册到隐式 Flutter engine。iOS Files 支持备份 JSON 导入、插件多选导入、二进制/文本导出、沙盒目录信息和安全作用域 URL 读取；插件逐文件限制 5 MiB，导出临时文件在完成或取消后清理，重复调用与 iPad 分享 popover 有明确处理。
- Dart 侧现有 `BackupFileService`、`LocalPluginImport`、`TrackShareService` 通道无需平台分支改动，Android 行为保持不变。iOS 仍不申请整盘文件权限，不把 Documents 暴露为系统文件共享目录。
- 验证（Windows / Python 3.13.5）：`python -m unittest discover -s scripts -p "test_ios_*.py" -v` **41 项通过**；`flutter analyze --no-pub` 零问题；`git diff --check` 通过。未执行 Xcode/Swift 编译、模拟器、Files 真机导入导出、iPad popover 或系统分享投递验证。
- 遗留：需要在 Mac 上确认 UniformTypeIdentifiers、UIDocumentPicker 生命周期和插件自动注册顺序；真机上验证冷/热启动文件打开、取消/失败不破坏数据、外部文件访问期限及分享目标返回。M3 继续进行中，M0/M1 Apple 构建门槛仍未解除。

## 本次播放页无感节流（2026-09-13）

- 已实现，主机集成验证完成（本提交）：共用 Flutter 播放页减少时间文字的逐帧重建、完全离屏歌词的高频更新，暂停播放时冻结流动背景。保留可见歌词的帧率、绘制效果、Rust 时间轴及原有分页状态；本轮不启用归档 renderer，也不合并图层或引入 shader。
- 首帧修复：新增测试发现窄屏隐藏后旋转分栏时，沿用旧几何并在帧后定位会露出旧行；已在新布局测量后、列表绘制前校准，并通过实际播放页首帧回归。首次分页 fixture 漏推进动画起始帧的问题已修正；失败与复跑日志分别保留。
- 验证结果（Windows / Flutter 3.47.2 / Dart 3.13.2）：播放/歌词专项 **56 项通过**，覆盖 seek/偏移、Android/iOS 明暗部分/取消滑动、手动位置与分页/旋转状态、原有歌词像素/运动；`flutter analyze --no-pub` 零问题。含导航门禁的运行 **77 通过 / 1 失败**，失败为 `secondary_navigation_test.dart:114` 缺少入口元素；该失败在 `ebdb309` 源码快照同样复现，属于既有布局回归，与本提交无关。全量运行还复现同一既有失败；日志留在忽略目录 `artifacts/player-idle-work/`。范围、复跑命令和设备采样要求见 [播放页节流](PLAYER_POWER.md)。
- Android/iOS 真机视觉与功耗、Apple 构建、既有 parity 和免费账户签名/续签待办保持待验证；不以主机刷新次数代替设备耗电结果。

## 本次与其他应用同时播放（2026-09-13）

- 已实现（本提交），主机专项通过：播放卡片新增默认关闭、持久化的“与其他应用同时播放”。iOS 歌曲会话使用 playback + mixWithOthers，MV 在创建及切换清晰度时应用相同设置；Android 开启时释放已有焦点并跳过歌曲后续焦点请求。设置即时应用到当前歌曲，关闭不主动恢复已暂停内容。
- UI：简繁中文/英文、共享卡片、整行点击、保存期间禁用、失败保留开关状态；屏幕阅读器将名称、说明和开关状态作为单项读取。三语、深浅主题、320/840 宽与 2 倍字号覆盖通过。原生会话接线由 Dart 完成，Rust 解析/队列/歌词及归档 renderer 保持原样。
- 验证（Windows / Flutter 3.47.2 / Dart 3.13.2）：10 文件专项 71 项通过，命令见 `docs/AUDIO_MIXING.md`；全项目分析零问题。首版 UI 测试的语义句柄释放时机及弃用断言已修正。Apple 构建与模拟器/真机双应用同时播放、电话/闹钟中断、蓝牙和锁屏仍待验证；本轮没有设备证明。既有 parity、免费账户签名/续签待办保持原状态。

## 本次蓝牙逐行歌词（2026-09-13）

- 已实现（本提交；主机专项通过，设备待验证）：共用 audio_service 媒体标题接入逐行歌词，设置放在播放卡片，默认关闭并持久化；不依赖逐字显示或桌面悬浮窗。沿用 Rust 解析、时间轴及偏移计算；关闭/空白/无歌词恢复歌名，在途旧请求失效，更新不重载音频。
- 用户文案：简繁中文及英文同步，说明车载逐行显示及锁屏标题影响；不暴露实现术语。6 文件专项 `flutter test --no-pub --concurrency=1 test/bluetooth_lyric_preference_test.dart test/bluetooth_lyrics_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/lyric_offset_test.dart test/localization_test.dart` 共 35 项通过，覆盖完整行去重、词时间不影响输出、拖动/偏移、前奏/空白、加载失败/竞态、媒体元信息保留及三语横竖屏 2 倍字号设置。测试初次分析提示两处多余非空断言，已移除；最终 `flutter analyze --no-pub` 零问题、8 文件格式检查通过，设置专项再跑 6 项通过。
- 环境：Windows / Flutter 3.47.2 / Dart 3.13.2；本轮未修改原生 ABI、导航或主题。不包含 Android/Apple 构建或真机证明。使用说明、复跑命令与车机验收清单见 `docs/BLUETOOTH_LYRICS.md`。
- 边界：iOS Now Playing 接线纳入实现，Apple 构建、后台/锁屏及真实蓝牙车机刷新待验证；不是 CarPlay 应用接入。既有 parity、免费账户签名/续签限制保持待办。

## 本次 MV 后台播放修复（2026-09-13）

- 已实现（本提交），主机专项通过：移除 MV 页面退后台主动暂停及控制器前台播放门槛，启用 video_player 后台播放。保留来电/拔耳机暂停、手动暂停及退出 MV 的资源释放；iOS 既有 audio 后台声明保持原样。
- 验证（Windows）：`flutter test --no-pub test/mv_playback_controller_test.dart test/mv_options_test.dart test/mv_player_surface_test.dart` 22 项通过；三份变更 Dart 文件分析零问题、格式检查通过。覆盖后台生命周期、加载中退后台、清晰度成功/失败与暂停状态。初版 widget fixture 异步释放挂起，换真实异步生命周期单测后通过。
- 待设备验证：Android/iOS 锁屏、长时间后台播放、回前台画面恢复及系统中断。本次修复应用主动打断，不代表系统保活或 MV 系统媒体控制完整接入；Apple 构建、既有 parity、免费账户签名/续签待办保持原状态。

## 本次 M1 Rust Apple 静态集成（2026-09-13）

- 已实现（本提交；主机专项通过，Apple 待验证）：XCFramework 构建、薄本地 pod 接线与 Release 活动 ABI 符号检查。本轮已先读取三份 iOS 文档，范围不包含 UI、歌词渲染或播放业务改动。
- 当前为 Windows/PowerShell；fast-context 工具本轮未提供，使用文件读取与 rg。保留工作区其他任务及未跟踪对话记录，独立审查和提交本项。
- 验证边界：主机配置/构建计划/ABI 专项及 Android 构建已完成；全量 Flutter 的两项既有布局失败保留在下方。Apple 编译、QuickJS Apple ABI、Swift 测试、模拟器/真机启动和签名续签仍待实际环境验证。
- 下一步：确认 Mac/Xcode，按 IOS_BUILD.md 执行双 target 构建、pod 解析、模拟器探针、设备 Release 门禁和免费签名实测；M0/M1 整体继续进行中，不将主机结果提升为 Apple 产物或设备证明。
- 实质进展：生产导入图核对 22 个活动 C ABI，已生成与 Rust 签名一致的头文件/XCTest 清单；完成双 target Release staticlib、XCFramework、本地 pod、逐架构 nm 与设备 Release dyld exports 门禁。QuickJS 改为 iOS 专属 bindgen，使用实际 C 编译 target/SDK 参数；归档 renderer 继续关闭。详细命令与未验收范围已写入 IOS_BUILD.md。
- 主机初验：40 项 Python 配置/构建流程测试通过；构建流程使用合成工具响应，不代表 Apple 构建。首轮回滚测试因 Windows 临时目录短路径与 resolve 后长路径比较未命中模拟异常而失败，统一 fixture 路径后通过，生产回滚逻辑未因此改动；Rust 格式初检提示已修正。
- 依赖核查：Cargo.lock 新增 iOS bindgen 依赖。首次用 cargo metadata 的合并 feature 集合断言平台隔离失败；改用 `cargo tree -p baka-ffi --target … -e features -i rquickjs-sys --locked` 验证，iOS 启用 bindgen，Windows/Android 不启用。既有依赖版本和生产 renderer feature 保持原样。
- 主机回归进展：Windows host DLL/staticlib 构建成功；`cargo test --workspace --locked --no-fail-fast -j 1 -- --test-threads=1` **179 项通过、4 项既有测试忽略**；`flutter pub get --enforce-lockfile` 成功，分析零问题。使用实际 host DLL 复核 XCTest 同款 QuickJS async/UTF-8/字符串释放/线程局部错误 fixture，通过；NDK Clang 对生成头的 C/C++ 语法检查通过。以上均非 Apple ABI/Swift 执行证明。
- Flutter 验证：6 文件 FFI 专项 **19 项通过**（与既有加载器专项相同命令）；全量 `flutter test --no-pub --concurrency=1` **727 项通过、2 项失败**，未标为全绿。失败为 `library_workspace_test.dart` 的英文大字号折叠窗用例和 `search_landscape_test.dart` 的折叠搜索用例，均硬编码寻找缺失的 `navigation-rail-*` 键；两文件单独复跑仍为 **9 通过 / 2 失败**。
- 已核对回归基线：由 `git archive 4b20c91` 建立独立源码快照，获取同一锁定依赖、使用同一 host DLL 后执行上述两文件，仍为 **9 通过 / 相同 2 失败**。该快照没有本次 iOS 源码改动，但并非独立重编的旧 DLL；本轮 lib/test 无差异，保留断言原样，列为既有共用布局回归待办。初次全量、专项复跑和基线日志分别保留在忽略目录 `artifacts/ios-static-integration/`。
- Android 回归：`scripts/build-arm64-v8a.bat debug` 成功完成 Rust ARM64 Release 库及 debug APK；NDK **29.0.14206865**。包内 FFI 核对为 AArch64 ELF，22 个活动 ABI 全部导出，归档 renderer 符号未出现。保留既有 package_info_plus KGP 未来兼容提示；未执行 Android 设备测试。
- 收尾：Python/Black、Rust build.rs 格式、两份 shell 语法、生成 ABI 漂移与 diff 检查通过；Mac 命令、手动 pod 刷新、防陈旧头/符号检查及产物边界已同步到构建文档。此次交付可执行构建接线和回归，不包含 IPA、Apple 环境成功记录或免费签名/真实 7 天续签证明。

## 本次二级页面过渡修复（2026-09-12）

- 已实现（本提交），主机验证通过：根 MaterialApp 接共用过渡主题，覆盖首页/设置/音乐库等所有普通二级路由及继续下钻。Android 保留 SDK predictive-back 检测与前景动画，冻结旧页 secondaryAnimation，避免两页同时淡出到主题底色；Windows/Linux/Fuchsia 使用保留底层的 FadeUpwards，iOS/macOS 保留 Cupertino。原音乐库透明基页及主从状态逻辑不变，未修改业务/Rust 或扩大壁纸页面范围。
- 已复现并回归：旧默认策略在 Android/Fuchsia/Linux/Windows 明暗两组共 **8 项逐帧像素断言失败**，iOS/macOS 4 项通过；修复后 12 项通过。新增 Android predictive-back 与 iOS 返回手势取消/完成、双层 push/pop、横竖屏及原 State 保留验证。真实 BakaApp 覆盖图标与壁纸、插件管理、下载管理、导入歌单、通过 ID 播放的首帧像素与返回 State；共 **23 项导航专项通过**，防复发约束已写入 `AGENTS.md`。
- 验证环境：Windows / Flutter 3.47.2 / Dart 3.13.2；工作区 `flutter test --no-pub --concurrency=1` 首轮 **671 项通过**（3 分 21 秒），分析零问题。并行任务正在修改外观顺序/布局，另以 `43ac95c` 加本次变更建立隔离快照；快照分析零问题、5 个 Dart 文件格式检查通过，`python -m unittest discover -s scripts -p test_ios_shell.py -v` **6 项主机静态检查通过**。
- 验证历史：隔离快照全量 **663 项通过 / 1 个测试文件加载失败**；`track_action_icon_test.dart` 的 Flutter 进程明确报 `Exhausted heap space` / `Out of memory`，同期 PowerShell 启动也报页面文件不足。未改该文件，随后该文件 8 项加上述导航专项一起复跑 **31 项通过**；未将隔离首轮标成全绿。真实入口 fixture 初次因顶栏吸附导致 ensureVisible 后点击越界，改为中部对齐后通过。日志及隔离源码在忽略目录 `artifacts/route-transitions/`，TEMP/TMP 也在 D 盘；快照排除同期外观、布局和无关 Rust 变更。
- 复跑命令：`flutter test --no-pub --concurrency=1 test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。设备边界：以上均为主机证据；Android 真机动画/predictive-back、Apple 构建、模拟器及 iPhone/iPad 进出/返回手势仍待验收；既有 parity 和免费账户签名/续签待办保持不变。

## 本次外观卡片顺序调整（2026-09-12）

- 已实现（本提交），主机验证通过：页面从上到下依次为“自定义壁纸 → 桌面图标 → 启动图案”；各设置仍在原共享卡片内，卡片之间保留 16 dp 间距，内部操作和独立设置逻辑保持原样；入口文档同步更新。
- 已复现并回归：新顺序断言在旧布局下因首张卡片缺少 `wallpaper-picker` 失败，调整后四文件专项 **41 项通过**，覆盖三语、横竖屏、两倍字号、选图及设置独立性。命令：`flutter test --no-pub --concurrency=1 --dart-define=appIcon.screenshots=true --dart-define=wallpaper.font=C:/Windows/Fonts/NotoSansSC-VF.ttf --dart-define=wallpaper.icons=D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf test/appearance_customization_test.dart test/wallpaper_redesign_test.dart test/wallpaper_preferences_test.dart test/appearance_test.dart`。
- 验证环境：Windows / Flutter 3.47.2 / Dart 3.13.2；`flutter analyze --no-pub lib/features/settings/appearance_customization_page.dart test/appearance_customization_test.dart` 零问题；`dart format --output=none --set-exit-if-changed lib/features/settings/appearance_customization_page.dart test/appearance_customization_test.dart` 通过。首屏真实字体截图 `artifacts/appearance-order/normal-order.png` 已复核，失败/通过日志保留在同一忽略目录；TEMP/TMP 使用该目录下的 D 盘临时目录。
- 验证边界/下一步：以上为主机证据，本轮仅调整卡片顺序，未执行 Rust、Android APK 或 Apple 构建。Apple 编译、模拟器/真机界面与系统选图、既有 parity 和免费账户签名/续签待办保持原状态。

## 本次图标与壁纸界面优化（2026-09-12）

- 已实现（本提交；主机验证通过，Apple/设备待验证）：桌面图标、启动图案、壁纸继续各占共享卡片；80 dp 紧凑预览与用途说明并排，窄屏大字号自动上下排列，顶栏标题避让返回按钮。简繁中文/英文统一为用户文案，iOS 选图与恢复默认提示后续导出，Android 提示添加或更新；清理 20 条已停用的翻译键。检查了设置主页面各分组，下载路径、播放/后台选项和 WebDAV 表单仍在对应卡片内。
- 已修复并回归：损坏 JSON、缺失或非法 `asset` 均保留可恢复图标副本；显式 `{"asset": null}` 才表示恢复默认。两个图标目标均覆盖，新用例修复前 **9 项通过、1 项失败**，修复后定向和全量通过，失败证据保留。
- 验证环境：Windows / Flutter 3.47.2 / Dart 3.13.2 / Rust 1.93.1 / Python 3.13.5；基线 `e57080b` 加本次功能。11 文件专项 **83 项通过**，`flutter test --no-pub --concurrency=1` **656 项通过**（3 分 02 秒），`flutter analyze --no-pub` 零问题；`python -m unittest discover -s scripts -p test_ios_shell.py -v` **6 项通过**。暂存 Rust 快照核对 255 个文件一致，FFI lib **89 项通过、1 项既有在线测试 ignored**（含 12 项图片用例），host DLL 构建成功；命令与范围见 [图标与壁纸验证](APPEARANCE_CUSTOMIZATION.md#验证入口)。
- 构建与视觉：Android NDK 29.0.14206865 的 ARM64 Rust release 库及 **ARM64 debug APK 构建成功**；APK 内 FFI 为 AArch64，`baka_wallpaper` 导出已核对，归档 `native-lyric-renderer` 未启用。保留既有 package_info_plus KGP 迁移提示。**11 项真实字体视觉 fixture 通过、21 张 Noto Sans SC / Material Icons 主机截图已复核**，覆盖三语、横竖屏及两倍字号；21 个 Dart 文件、Rust 图片模块格式检查与 diff 检查通过。以上均为主机/构建证据。
- 验证历史与证据：上轮全量 654 项通过；末轮 Rust 编译随会话中断未得到结果，本轮已重新验证。上轮截图与全量测试争用 SQLite DLL，串行复跑通过；本轮 C 盘余量较低，TEMP/TMP 使用 D 盘忽略目录。日志、截图、源码快照、APK 与校验清单在 `artifacts/appearance-polish/resume/`，前置记录保留在 `artifacts/app-icon/`；构建物、对话原文和无关 Rust 工作区改动均排除在功能提交外。
- 待验证/下一步：Apple 编译、静态 Rust 集成、模拟器/真机 Photos/HEIC/Files/iPad、系统桌面操作与冷启动继续待验收；既有 parity、完整迁移与免费账户签名/续签限制仍保留。顶栏透明度、播放队列/导入歌单/通过 ID 播放页的壁纸、表单和面板主题均保持原范围；后续 A/B/C 方案见 [设置页方案](APPEARANCE_CUSTOMIZATION.md#后续方案待实施)，按轻透壁纸 → 表单面板 → 高级自定义渐进实施。

## 本次自定义桌面图标与启动屏 Logo（2026-09-12）

以下为前置实现阶段的历史记录；最终布局、文案和集成验证以上方收尾条目为准。

- 已实现（本提交；主机验证通过，Apple/设备待验证）：“图标与壁纸”统一二级页面，桌面图标、Flutter 启动屏 Logo、壁纸各占独立卡片。桌面与启动图使用不同偏好键和存储目录，分别选图/恢复默认，也可显式复制另一项图片而不保持联动。Android 接系统固定快捷方式，iOS 接 Files 图标导出及快捷指令添加主屏幕说明；说明见 [图标与启动屏](APPEARANCE_CUSTOMIZATION.md)。
- 范围已区分：任意上传图片用于桌面快捷入口与 Flutter 启动页；原安装图标和最初的系统原生开屏仍使用包内资源，其他页面图标保持原样。iOS 桌面入口由用户在快捷指令中完成，不标作原安装图标已替换。
- Windows / Flutter 3.47.2 / Dart 3.13.2 / Rust 1.93.1：11 文件专项 **81 项通过**；基线 `78d2205` 加本次功能的隔离快照，`flutter test --no-pub --concurrency=1` **650 项通过**（3 分 22 秒），`flutter analyze --no-pub` 零问题。Rust FFI lib **83 项通过、1 项既有在线测试 ignored**，含 12 项图片用例；host DLL 构建、锁文件获取、6 项 iOS 主机静态检查通过。
- 三语/横竖屏/两倍字及普通字号的 **20 张 Noto Sans SC 主机截图已复核**，11 项视觉 fixture 通过。Android NDK 29.0.14206865 的 ARM64 Rust release 库、**ARM64 debug APK 构建成功**；确认 `baka_wallpaper` 导出且未启用归档歌词 renderer。既有 package_info_plus KGP 迁移提示保留。日志、截图、快照与 APK 位于忽略目录 `artifacts/app-icon/`；不是设备证据，也不含同期独立插件/播放页变更。
- 验证历史保留：初次 9 项 lint 及私有初始化形参调用名已修正；文件与截图 fixture 的 fake-async 等待已改用 `tester.runAsync`。首次全量 649 项通过/1 项 `lazy_plugin_bridge_test` 30 秒超时，该文件保持原样，单独复跑通过后全量 650 项通过，未判定超时根因。首次交叉构建从快照根目录启动，未读取 Rust 子目录 linker 配置；改在 Rust 目录使用明确的 NDK linker 后通过。失败与成功日志分开保存。
- 待验证：Apple 编译、静态 Rust 集成、照片/HEIC/Files/iPad、两端系统桌面操作及冷启动；Android 真实确认/取消/更新/Activity 回收保持设备待办。既有 parity、免费账户签名/续签和完整迁移待办保持不变。

## 本次横屏侧栏完善（2026-09-12）

- 已实现（本提交），主机验证通过：四项在安全区内上下对齐、等距分布；超出高度时保留滚动与至少 48 dp 点击区。壁纸模式移除 86% 不透明的通栏矩形，仅选中项显示局部圆角底色；宽窗展开控制、窄窗/IME 策略及页面状态保留。
- Windows / Flutter 3.47.2 / Dart 3.13.2：两文件专项 **12 项通过**，全量 `flutter test --no-pub --concurrency=1` **606 项通过**（2 分 51 秒），`flutter analyze --no-pub` 零问题；20 张 Noto Sans SC / Material Icons 主机截图已复核。新增断言首轮复现 6 项失败，修复后的像素检查逐点对比侧栏空白区与共用壁纸；覆盖深浅色、高对比度、568/844/1280 dp、安全区、展开/收起、旋转及两倍英文字号。
- Android ARM64 debug APK 构建成功；`python -m unittest discover -s scripts -p test_ios_shell.py -v` **5 项静态配置检查通过**，3 个 Dart 文件格式及 diff 检查通过。构建保留既有 package_info_plus KGP 迁移提示，未影响产出。
- 日志/截图位于忽略目录 `artifacts/sidebar-polish/`，保留修复前失败和首次分析的冗余导入提示；导入已清理、分析复跑通过。上述截图与测试均为主机证据。复现命令见 [横屏侧栏验证](LANDSCAPE_DESIGN.md#横屏侧栏收尾本提交)。
- Apple 编译、模拟器和真机视觉/安全区验证保持待办；既有 parity 及免费账户签名/续签限制保持不变。

## 本次本地歌单进入闪屏修复（2026-09-12）

- 已实现（本提交），主机验证通过：本地详情进入/返回期间保留音乐库作为绘制底层，完全覆盖后才隐藏；过渡底层禁用点击、焦点及语义访问。窄窗使用透明 Navigator 基页，避免 Android 默认过渡重新填充浅色背景；宽窗空详情提示保留，远程歌单路由保持原样。
- 已复现并修复：纯色 fixture 排除封面/数据库因素，原 Android/iOS 两项测试均在进入第 0 帧失败。新增 8 项覆盖 Android/iOS/Windows、横竖屏逐帧像素、返回手势取消/完成、嵌套路由、快速替换和销毁；3 文件定向 **25 项通过**，含真实音乐库/3000 首/状态保留/重命名删除。`dart analyze` 零问题。
- 全量首轮 **576 项通过、1 项失败**：`home_landscape_test.dart` 首项异步首页内容断言失败（用例仅挂载 `HomePage`，未创建详情容器）；该文件保持原样，单独复跑 **8 项通过**，随后 `flutter test --no-pub --concurrency=1` 全量复跑 **577 项通过**（3 分 01 秒）。首次失败与复跑日志分别保留；2 个改动 Dart 文件格式、diff 检查通过。
- 验证环境：Windows / Flutter 3.47.2 / Dart 3.13.2；共享工作区的 SQLite DLL 被其他测试占用，使用 `e6af84e` 加本次修复的独立快照验证。专项命令：`flutter test --no-pub --concurrency=1 test/adaptive_detail_workspace_transition_test.dart test/adaptive_detail_workspace_test.dart test/library_workspace_test.dart`；日志在忽略目录 `artifacts/local-playlist-entry/`。Apple 构建、模拟器和真机进出/返回手势验收待执行，既有 parity 和免费账户签名/续签限制保持待办。

## 本次横屏播放页重排（2026-09-12）

- 已实现，主机验证通过（本提交）：左侧顶栏/播放控制/底部工具栏、右侧安全区全高歌词；歌词设置卡片内提供显示开关，保留竖屏分页及歌词状态。空闲沉浸时左侧控制区整体退场，封面以 380ms 缓动扩大为左区最大正方形，点击反向恢复，减少动态效果直接切换。设计与验证入口见 [横屏播放页](PLAYER_LANDSCAPE.md)。
- 已通过：5 项真实播放页字体加载截图回归，6 张普通/沉浸主机截图已复核；隔离快照 `flutter analyze --no-pub` 零问题，5 文件专项 **33 项通过**，`flutter test --no-pub --concurrency=1` 全量 **518 项通过**（2 分 09 秒），5 个 Dart 文件格式检查通过。
- 环境记录：Windows / Flutter 3.47.2 / Dart 3.13.2；C 盘满导致首次编译临时文件写入失败，本轮 TEMP/TMP 指向 D 盘忽略目录。共享工作区其他 P2 代码编译变动影响初次全量测试，因此采用 HEAD 加本任务改动的独立快照验证；首轮快照缺少根目录 host DLL，补齐现有 DLL 后重跑，日志均保留在 `artifacts/player-redesign/`。
- Apple 构建及真机旋转、触摸、动画流畅度和安全区验证仍待执行；以上截图/测试为主机证据。既有 parity 与免费账户签名/续签限制保持不变。

## 本次共用主题壁纸（2026-09-12）

- 已实现，主机验证通过（本提交）：首页、搜索、音乐库和设置共用固定壁纸，所有控件留在外观卡片；播放/歌词、详情和弹窗保留原背景。支持系统文件选图、预览、模糊/主题遮罩、居中裁剪/完整显示、关闭/移除；文案覆盖三语。范围与原理见 [主题壁纸](THEME_WALLPAPER.md)。
- 架构：Rust 在 worker isolate 完成限量解码、EXIF 方向、缩放/去元数据、原子 PNG 副本及受限清理；Flutter 负责界面、合成和偏好事务。文件名持久化为相对资源标识，安装容器变化后重新解析；同图重导入刷新失败图片缓存，切换背景保持页面 State。
- 主机验证：Windows/PowerShell，Flutter 3.47.2、Dart 3.13.2、Rust 1.93.1。`cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib --locked -j 1 -- --test-threads=1` **80 项通过、1 项 live provider 忽略**（含 9 项壁纸原生测试）；host DLL 构建成功。`flutter test --no-pub --concurrency=1` 最终 **508 项通过**；`flutter analyze --no-pub` 零问题，Dart/Rust 格式及锁文件检查通过。
- 构建/视觉验证：`scripts/build-arm64-v8a.bat debug` 完成 Rust ARM64 release 库及 debug APK，最终 Dart 补查后再构建 APK 成功；`llvm-nm` 确认 ARM64 `baka_wallpaper` 导出。5 项 iOS shell 静态检查通过；15 项加载主机字体的壁纸设置/壳层测试通过，截图已复核（包含三语、2 倍字体与横屏）。日志/截图在忽略目录 `artifacts/wallpaper/`；非设备证据。Android 仍有既有 package_info_plus KGP 迁移提示。
- Apple 静态集成与编译仍待执行；Files/iPad、真机效果，以及 Android 真实系统选图、低内存/后台返回待设备验收。壁纸未纳入 v3 歌单备份，完整迁移、免费账户签名/续签和既有 parity 待办保持原状态。

## 本次共用横屏适配（2026-09-12）

- 本轮 P2 集成验证（功能基线 `7fe44ac`）：Windows 全量 Flutter **592 项通过**（2 分 55 秒）、分析零问题、Rust workspace **165 项通过 / 2 项既有在线测试 ignored**，iOS 工程静态脚本 **5 项通过**，**Android ARM64 debug APK 构建成功**；FFI ELF/ABI 检查通过。日志及单独保存的 APK/校验快照在 `artifacts/adaptive-workspace/`，命令和边界见 [P2 集成账本](LANDSCAPE_DESIGN.md)。全量结束后的独立队列滑动视觉/绘制编辑不计入此基线，保持隔离。
- P2-C 侧队列已实现（`7fe44ac`，主机验证通过）：mini player 与全屏播放器接入同一根导航 modal；宽窗尾侧 360–420 dp、窄窗连续区全屏，按物理屏区与 IME 选择位置。旋转/折叠保留 State、控制器及阅读锚点；48 dp 头部操作避开长标题，清空确认优先响应 Esc/返回，蒙层/焦点恢复与减少动态效果接线。
- P2-C 专项：Windows / Flutter 3.47.2 / Dart 3.13.2，7 文件 **45 项通过**，全项目分析零问题；8 项真实字体 Flutter fixture 及 8 张宽屏/折叠/侧队列截图已复核。真实拖排/滑删/末项停止和清空保留 Rust/服务合同，测试修正了持久化 Future 跨 fake-async fixture 的调度生命周期。以上是主机证据，Apple 编译/模拟器/设备、真实系统键盘、读屏及性能仍待验收；既有 parity、免费账户签名/续签限制保持待办。

- P2-B 已实现（`e6af84e`，主机验证通过）：音乐库/歌单/收藏/历史使用宽屏主从与折叠双窗格，窄窗保留同一详情 Navigator；重命名/删除同步主栏，播放器/MV 使用根导航。隐藏窗格和一级页冻结布局，修复切页/旋转导致滚动锚点收缩，安全区按窗格归属消费。11 文件定向 **79 项通过**，全项目分析零问题；SQLite/FFI 等待修复后保留失败与成功日志。侧队列结果见 P2-C，Apple/设备/性能和既有 parity、签名/续签限制保持待办。

- 一级页面顶栏调整已实现（`3f8fa29`，主机验证通过）：横屏首页、搜索、音乐库和设置移除整条顶栏及占高，保留系统安全区；竖屏标题、二级返回栏和搜索输入行保持原样。极窄/IME 横屏的非搜索页使用正文侧边导航按钮，切页与旋转保留 State。
- 顶栏验证：Windows 主机 8 文件定向 **50 项测试通过**，4 个改动 Dart 文件定向分析零问题、格式检查通过；覆盖完整壳层、壁纸、旋转、折叠、菜单/IME 与竖屏平板，命令见 [横屏顶栏验证](LANDSCAPE_DESIGN.md)。Apple 编译及 iPhone/iPad 真机安全区、旋转和导航仍待验证；既有 parity、免费账户签名/续签限制保持原状态。

- P2-A 已实现（`f48d345`）：连续屏区按实际铰链/半开折痕拆分，局部窗口大小、安全区/IME/系统手势和 feature 坐标同步调整；普通路由、播放器及壳层只占连续可用区。旋转/折叠保持 State、输入及控制器；双铰链避免前一区域扩回遮挡内。6 文件主机回归 **45 项通过**；音乐库主从和侧队列见 P2-B/C。全项目分析首轮遇到共享壁纸页面创建中的 4 项引用错误，16 个相关文件定向分析零问题，最终全量另记；设备/OEM/Apple 验证保持待办。

- 上轮集成验证（`6155465`）：当前共享工作区全量 Flutter **507 项全部通过**（2 分 14 秒），`flutter analyze --no-pub` 零问题；Windows host Rust FFI 构建通过，iOS 工程静态脚本 **5 项通过**；**Android ARM64 debug APK 构建成功**，内含 AArch64 FFI。
- Rust workspace：**165 项通过、2 项既有在线服务测试保持 ignored**。两次默认测试编译因主机虚拟内存不足终止；改用独立目录、关闭测试调试信息及增量构建后串行复核通过，测试范围/断言及生产配置保持原样。失败与成功日志分开保留，命令见 [横屏验证账本](LANDSCAPE_DESIGN.md)。
- 验证边界：以上为 Windows 主机结果；执行时包含共享工作区中独立进行的主题壁纸变更，相关源码保持独立提交。APK 是本机调试集成包，不代表洁净发行产物、Apple 构建或设备运行证据。

- MV 控件已实现（`2b9f705`）：修复两倍字体下底部控制条的横向溢出；播放/全屏固定，次要操作可横滚，时间按安全宽度/字号换行；按钮与 seek 命中高度 48 dp。长错误与重试在头尾之间独立滚动，不再盖住返回/全屏；视频视口和控制器合同保持。
- MV 主机验证：4 文件 **21 项通过**，2 个改动 Dart 文件定向分析零问题；覆盖 320×320/568×320/844×390、两倍字、刘海、手势分离、旋转及显隐保留 video Element、长错误实际重试。3 张加载真实字体的 Flutter fixture 截图已复核，仍非设备/真实视频证据。全量集成结果见本节首项；系统方向恢复、Apple/设备验收继续待办。

- 首轮全量回归与修复：全量 Flutter 首轮 **467 项通过、1 项失败**（导入快照保存），定向复现确认是编码 isolate 闭包连带捕获 LibraryService/播放器 listener 中的不可发送对象。`ce86399` 以顶层 worker + 显式输入修复导入保存及批量添加，保留后台编码、来源顺序、去重和事务合同；不改 Rust 业务或队列逻辑。
- 保存回归验证：6 文件 **24 项通过**，含 1201 首真实页面保存、重复保存、附带 ReceivePort listener 的两条编码路径、顺序及导入/库入口；3 个改动文件的定向 `flutter analyze --no-pub` 零问题。全量复跑已通过，首轮失败日志保留；Apple/设备验证待执行。

- P1-C 次级页面已实现（`616c726`）：独立 Miuix 页正文统一扣除小顶栏与底部安全区/IME，popup host 保持全窗，左右安全区及 720/960 dp 内容上限保留。队列摘要与懒曲目列表共享 sliver 滚动，保留拖排/滑删，定位按钮避让右侧刘海，删除末项同步禁用清空入口。下载改为懒列表，完整错误/路径可在自适应详情面板查看。
- 音乐输入保留草稿与预览，来源选择器使用窗口级弹层，修复滚出懒视口后的 controller 生命周期问题；插件页限宽、简化短高标题，长标题/表单对话框整体可滚；评论紧凑头部、回复展开及正文各用独立存储 key，避免旋转恢复时混用布尔展开值和滚动偏移。
- 次级页面主机验证：9 文件 **50 项通过**，`flutter analyze --no-pub` 零问题；覆盖 568×320/844×390、160 dp IME、1.6–2 倍字体、左右刘海、3000 条队列/下载懒构建、真实导入/删除/清空、拖排边缘自动滚动、旋转草稿/回复保留及分页末项。全量集成结果见本节首项；Apple/设备/系统键盘验收仍待执行。

- P1-C 首页已实现（`faf8d0f`）：短高推荐封面 112 dp、榜单封面 48 dp，平台菜单合并进栏目标题，减少重复问候/装饰副标题；保留正常竖屏尺寸。横向推荐只保留懒视口，旋转按卡片位置恢复，滚到榜单末尾后再旋转亦保持位置；不重复调用插件。
- 首页主机验证：真实 Rust 插件 fixture 的推荐/榜单、双轴手势、失败重试、换平台、离屏旋转保留及壳层回归共 **19 项通过**；`flutter analyze --no-pub` 零问题。其余页面主机专项及全量集成结果见上；设备验证仍待执行。

- P1-C 详情页已实现（`6ad1336`）：短高使用 56 dp 固定工具栏、96 dp 封面摘要和直接播放入口；完整标题/介绍在可滚详情中访问，次要动作收进更多菜单；左右安全区与 1060 dp 列表宽度上限按局部约束计算。保留同一控制器、筛选/排序/编辑状态，旋转按首个可见行及行内比例恢复；3000 首仍懒构建。
- 详情页主机验证：6 文件 **43 项通过**，`flutter analyze --no-pub` 零问题；覆盖 568×320/667×375/844×390、左右刘海、2 倍字体、播放/详情/刷新实际点击、局部短视口、旋转与 IME 下草稿/排序/加载次数保持。其余页面主机专项及全量集成结果见上，设备验收范围不变。

- P1-B 已实现（`b34ca1e`）：选择/音质/批量下载/歌词偏移及插件导入使用统一限宽、剩余高度和底部 IME 避让；重排固定头部，批量提交固定、其他内容纵向滚动。设置路径/命名和歌单编辑/确认使用 Miuix 全内容可滚弹层，按钮可换行；设置主分组卡片保持完整。
- P1-B 主机回归：31 项相关测试通过，`flutter analyze --no-pub` 零问题；覆盖短高/大字/IME/安全区、末项选择、草稿/选择/加载保留及 3000 首懒构建。命令见 [横屏验证账本](LANDSCAPE_DESIGN.md)。仅 Flutter 主机验证，设备触摸/系统键盘/读屏仍待验收。

- P1-A 已实现（`531e491`）：560 dp 局部宽度起双栏；低高度紧凑元信息/可滚次要动作、固定主 transport；顶栏显式歌词/封面切换。歌词 State/controller 跨分页/双栏/隐藏保留，按行内视觉锚点恢复，修复懒列表旋转后旧前缀高度偏移。P0 已提交为 `78c9c44`。
- P1-A 主机验证：真实 PlayerPage/Rust 插件歌词用例覆盖暂停直接可达、48 dp 命中区、568×320/667×375/844×390、安全区、1.6 倍文字、旋转保留与手动浏览同一行；6 文件 37 项通过；`flutter analyze --no-pub` 零问题，`flutter test --no-pub --concurrency=1` **409 项通过**。发现并修复初次歌词按钮 lazy 初始化、减少动态效果下 build 内跳页回调及布局前缀高度漂移；设备结果仍为待验证。

- 已实现（`78c9c44`，P0）：用户选择推荐紧凑侧栏方案；竖屏底栏、横屏 80 dp 侧栏、宽窗展开侧栏、极窄矮窗菜单及短高 IME 输入专注模式。壳层一次性避让安全区/键盘，保留全窗弹层 host 和页面挂载；紧凑顶栏、无曲目时回收播放条空间。
- 搜索采用单条主 sliver 滚动链，固定输入工具栏；类型/来源筛选菜单、发现/结果/分页均可滚动，保持 provider/选择模式合同、当前歌曲定位、查询/焦点/滚动状态。首页/搜索/库/设置限制内容宽度，设置分组保持完整。
- 主机验证：Windows/PowerShell，Flutter 3.47.2、Dart 3.13.2；`flutter analyze --no-pub` 零问题；定向回归及补充导航/分页用例通过，最终 `flutter test --no-pub --concurrency=1` **395 项全部通过**。覆盖 568×320、667×375、844×390 完整壳层搜索/IME/旋转、左右安全区及 1.6 倍文字。命令和详细账本见 [LANDSCAPE_DESIGN.md](LANDSCAPE_DESIGN.md)。
- 独立设计预览：Chrome 152.0.7977.83，36 项交互/尺寸检查通过，控制台/资源无错误；不接入生产 JS，也不作为 Flutter/设备证明。
- 下一步：设备上的 MV 方向恢复、真实系统键盘、读屏/性能验收待执行；折叠连续区、音乐库主从和宽窗尾侧队列已实现并通过主机专项。核心共用页面已落地与设备/平台验收分开记录，既有 parity、免费账户签名/续签限制保持待办。
- iOS 范围：左右横屏安全区、键盘、iPad 分屏及旋转状态已纳入方案；本轮 Apple 编译、模拟器、真机验证未执行。M0/M1、待补 parity 及免费账户签名/续签限制保持原状态。

## 本次共用多语言工程（2026-09-12）

- 已实现（本提交）：简体中文、繁体中文和英语；默认跟随系统及手动语言持久化；Material/Cupertino 文本选择菜单；iOS `CFBundleLocalizations` 声明。界面文案覆盖各页面、弹窗、歌词/播放控件；歌曲及歌词内容、协议标识保持原样。
- 主机验证：Windows/PowerShell，Flutter 3.47.2、Dart 3.13.2；`flutter analyze --no-pub` 无问题；`flutter test --reporter expanded` 346 项通过；`flutter test test/localization_test.dart --reporter expanded` 12 项通过（含三语 × 两种平台风格选择工具栏、360px/1.3 倍文字下的语言设置）。
- 配置/构建验证：`python -m unittest discover -s scripts -p test_ios_shell.py -v` 5 项通过，含 bundle 三语声明；`flutter build apk --debug --target-platform android-arm64 --no-pub` 成功。Android 构建有 package_info_plus 的 KGP 未来兼容提示，非本次构建失败。
- 下一步：在 Android/iOS 真机验证复制/剪切/粘贴/全选、系统语言变化、手动设置重启恢复、长英文布局和桌面歌词同步。实现与维护说明见 [LOCALIZATION.md](LOCALIZATION.md)。
- 当前为 Windows 主机实施；Apple 编译、模拟器、真机语言/选择菜单验证待执行。免费账户签名/续签限制和其他 iOS parity 工作保持原有状态。

## 1. 当前结论

- **当前阶段：M0 基线核查进行中；M1 共用加载器、iOS shell 与 Rust 静态构建接线已实现，Apple 编译/运行待验证。**
- 已完成：源码差距审计、[完整工作计划](IOS_WORK_PLAN.md)、本状态文档及项目持续更新规则。
- 已实现：统一 FFI 加载器/staticlib、固定 UI 依赖、iOS shell、双 target XCFramework/本地 pod、QuickJS iOS bindings 生成及 Release ABI 门禁；本提交增加 GitHub 手动构建、未签名 IPA 封装及用户自签指引。构建接线与 Apple 实际编译/运行分开验收，平台 parity 与发行验收仍待推进。
- 现有 iOS 产物：无；Apple 编译、模拟器、真机、免费签名/续签测试：均未执行。
- 本次环境为 Windows/PowerShell；用户已确认无本地 Mac，计划 GitHub macOS runner 构建、用户自签测试。仓库尚待建立，实际 Xcode/SDK 构建结果、测试设备型号/系统和签名工具版本待记录。
- 范围：单主 App、免费 Apple 账户自签；Rust 业务/歌词计算 + Flutter 渲染 + Swift 系统接口。不启用归档原生歌词渲染器。

## 2. 更新规则与状态定义

本文件记录**实际进展**；工作计划定义范围、方案与验收门槛，两者互相链接。每次 iOS 工作先读取两份文档。

更新时机：任务开始 → 实质进展/检查结果/阻碍发生 → 每次结束工作前。每个功能或修复的原子提交包含对应状态更新；未完成事项保留，不为了整理状态提交半成品代码。

| 状态 | 含义 |
| --- | --- |
| 未开始 | 尚无实际实施或验证 |
| 进行中 | 已开展工作，明确当前步骤和剩余内容 |
| 待验证 | 实现已具备，但所需检查或硬件验证未完成 |
| 受阻 | 记录具体原因、已尝试操作和解除条件；不把未确认环境直接视作阻碍 |
| 已完成 | 对应验收门槛通过并有证据；文档完成仅代表文档交付 |
| 延后 | 明确范围决策、原因和重新进入条件 |

每次更新至少包含：日期、事项、状态、变更范围、检查/结果、遗留问题、下一步。真机记录附系统/机型/签名工具版本，日志需脱敏。当前变更可引用“本提交”，后续更新再补入历史 hash，避免自引用提交哈希。

## 3. 里程碑看板

| 阶段 | 状态 | 已完成/证据 | 剩余门槛 |
| --- | --- | --- | --- |
| 规划与审计 | 已完成 | `0bd8f86`：完整工作计划；`ddc6765`：状态文档和 AGENTS.md 更新规则 | 实施时持续校正差距，不代表 iOS 功能已交付 |
| M0 基线与签名可行性 | 进行中 | 已记录 Windows Flutter/Dart/Rust 基线；`921f6b9` 固定 UI 依赖；本提交准备 GitHub macOS 构建，无 Apple 实测 | 首轮远程构建确认工具链/最低系统/依赖，Release 真机免费签名及后台音频配置验证 |
| M1 工程与 Rust/FFI | 进行中 | `ce9e422`：加载器/staticlib；`0c0c2f6`：iOS shell；`28a3997`：XCFramework/pod/QuickJS SDK 接线及 ABI 检查 | Apple 双 target 实编、pod/SPM 解析、Release 符号及 Flutter isolate 调用、真机/模拟器启动 |
| M2 播放与歌词 | 进行中（路由/中断主机验证通过） | `d074bf9`：中断策略；`efcd207`：原生输出快照、首次断连保护与加载/恢复/MV 竞态；既有媒体会话已接线 | Apple 编译/AVAudioSession、真实路由与系统事件、锁屏换曲、30 分钟播放、歌词性能 |
| M3 文件、插件与迁移 | 进行中 | `a9a9065`：Files/分享桥接；`4a328a4`：iOS Keychain 凭据桥接及迁移逻辑；Android SAF/SharedPreferences 保持原实现 | Apple 编译/真机 Files 生命周期、改 Bundle ID 覆盖安装、Keychain 行为、兼容备份和完整迁移 |
| M4 下载生命周期 | 进行中（传输/准入主机验证通过） | 已有相对索引、generation、URLSession 与落盘校验；本提交：Rust 请求准入及单次解析回退 | Apple 后台传输/恢复、真实前台等待、DNS/重定向/短时效资格、MV 后台、物理迁移、空间不足 |
| M5 设置与 iOS 体验 | 进行中（共用语言/壁纸） | 已有三语设置、选择菜单代理、iOS 语言声明、主题壁纸及相对资源恢复，仅 host 验证 | 设置容器、Files 真机选图、平台入口、续签提示、更新检查、安全区/iPad/无障碍 |
| M6 自签发行验收 | 进行中（构建/手册准备） | 本提交：GitHub 手动工作流、未签名 IPA 封装/来源校验、自签测试手册；仅主机验证 | 首轮真实 IPA、完整发行审计、工具安装/覆盖更新、真实 7 天周期、到期续签与数据恢复 |

具体阶段依赖、工作日估算和验收要求见[计划第 10–11 节](IOS_WORK_PLAN.md#10-分期执行与完成门槛)。阶段中的单项完成不自动将整个阶段标记完成。

## 4. 功能与平台适配清单

以下状态均针对 **iOS 接入与验证**，不否认已有共用实现。

| 工作项 | 状态 | 当前差距/后续验证 |
| --- | --- | --- |
| iOS 工程与可复现依赖 | 进行中 | flutter_miuix 已固定完整 Git SHA；锁文件获取、host 测试及 Android 构建通过；iOS shell 已建立，Apple 构建及系统兼容性待验证 |
| Rust Apple 构建/QuickJS/FFI | 进行中（接线已实现） | 共用加载器/staticlib、XCFramework/本地 pod、25 个活动符号与 iOS bindgen 已接线；Apple 编译/Release 动态查找/QuickJS/worker isolate 实测待验证 |
| 在线/本地播放与队列 | 未开始 | 验证 Apple 播放器、自定义请求头、Range 和 URL 到期 |
| 后台音频/锁屏/耳机/AirPlay | 进行中（会话/中断/路由已接线） | 原生前后输出快照与路由/中断策略主机验证通过；Apple 编译、真实耳机/AirPlay、锁屏代理及换曲待验证 |
| 歌词/封面分页与 MV | 未开始 | AMLL 行为对照、Flutter 排版/手势、音频互斥及性能 |
| 搜索/曲库/收藏/歌单/评论 | 未开始 | 复用共用层，在 iOS 核验全部页面业务闭环 |
| 插件/订阅/LX 导入 | 进行中（桥接、启动队列与页面消费已实现） | iOS `UIDocumentPicker` 多选导入、SceneDelegate 冷/热启动 Inbox 队列、插件页确认导入、逐文件错误返回和 5 MiB 限制已接线；真机宿主执行待验证 |
| 下载/后处理/离线文件 | 进行中（默认目录已实现） | 默认路径固定在 Application Support 下；已有绝对路径迁移、Files 导出、URLSession、分级后台能力、恢复和完整性仍待推进 |
| Files/系统分享 | 进行中（桥接、启动队列与页面消费已实现） | iOS 文档导入/导出、安全作用域读取、外部文件冷/热启动 Inbox、备份/插件页确认消费和 `UIActivityViewController` popover 已接线；真机投递与访问生命周期待验证 |
| 备份/WebDAV/Keychain | 进行中（Keychain 已接线） | iOS WebDAV 密码迁移至稳定 service 的 Keychain；备份 v3、跨签名覆盖安装及真机生命周期待验证 |
| 设置/签名信息/提醒/更新 | 进行中（共用语言/壁纸） | 三语与壁纸设置位于外观卡片，iOS 真机语言/菜单/选图待验证；签名期限、提醒、更新与外部重签引导仍待实施 |
| IPA/签名手册/诊断 | 进行中（脚本/文档已实现） | 手动 CI、IPA 封装/校验与诊断 artifact、自签手册已接线；无真实 IPA，首轮远程构建、双路径安装、Release 脱离调试启动与续签待验证 |

## 5. 验证账本

| 日期 | 范围/环境 | 检查 | 结果与证据 |
| --- | --- | --- | --- |
| 2026-09-12 | 工作计划，Windows | 13 章节、M0–M6、代码围栏、相对文档链接；`git diff --cached --check` | 通过；`0bd8f86`，仅文档验证 |
| 2026-09-12 | 状态/持久规则，Windows | 文档链接、状态阶段、AGENTS.md 规则和 staged diff 检查 | 通过；`ddc6765`，仅文档验证 |
| 2026-09-12 | Windows，共用 FFI | `flutter analyze --no-pub`；6 个文件的定向 Flutter 测试；`cargo test --manifest-path rust/Cargo.toml -p baka-ffi --locked` | 通过：分析零问题；Flutter 19 项；Rust 68 项、1 项 live provider 忽略；`ce9e422` |
| 2026-09-12 | Windows，staticlib/dynamic library | `cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked` | 通过，host `.lib` 和 `.dll` 已生成；不是 Apple 产物 |
| 2026-09-12 | Windows，共用层全量回归 | `flutter test --no-pub --concurrency=1`；Rust workspace `--no-fail-fast -j 1 -- --test-threads=1` | Flutter 334 项通过；Rust 重试 153 项通过、2 项忽略；首次 live 源失败见日志记录；`ce9e422` |
| 2026-09-12 | Windows → Android ARM64 | `scripts/build-arm64-v8a.bat debug` | 成功生成 debug APK；Rust release `.so` 构建成功；未做设备播放测试；`ce9e422` |
| 2026-09-12 | Windows，固定 UI 依赖 | `flutter pub get --enforce-lockfile`、`flutter analyze --no-pub`、`flutter test --no-pub --concurrency=1`、`scripts/build-arm64-v8a.bat debug` | 全部通过；Flutter 334 项，Android ARM64 debug APK；仅 UI 依赖来源变化；`921f6b9` |
| 2026-09-12 | Windows，iOS shell 静态配置与回归 | Python unittest（test_ios_shell.py）；flutter analyze；Flutter 全量低并发测试；Android ARM64 debug 构建 | 5 项配置检查、334 项 Flutter 测试通过；分析零问题、APK 构建通过；不是 Apple 编译证明；`0c0c2f6` |
| 2026-09-13 | Windows / Python 3.13.5，M1 构建接线 | `python -m unittest discover -s scripts -p "test_ios_*.py" -v`；`python scripts/ios_ffi.py check`；计划预览 | 40 项主机测试、22 个活动 ABI 清单通过；Apple 工具响应为合成 fixture，非 Apple 构建证明；本提交 |
| 2026-09-13 | Windows / Rust 1.93.1 | host build；workspace `--locked --no-fail-fast -j 1 -- --test-threads=1`；三 target 的 `cargo tree` | DLL/staticlib 成功；179 项通过、4 项既有忽略；仅 iOS 解析启用 bindgen；本提交 |
| 2026-09-13 | Windows / Flutter 3.47.2 / Dart 3.13.2 | 锁文件获取、analyze、6 文件 FFI 专项、全量测试、两文件基线对照 | 获取成功/分析零问题/专项 19 通过；全量 727 通过、2 失败，`4b20c91` 源码快照以同一 host DLL 复现相同两项；未标全绿，本提交 |
| 2026-09-13 | Windows → Android ARM64 / NDK 29.0.14206865 | `scripts/build-arm64-v8a.bat debug`；包内 ELF/导出检查 | Rust Release 库和 debug APK 构建通过；AArch64、22 个 ABI、无归档 renderer；非设备证明，本提交 |
| 2026-09-13 | Windows / Python 3.13.5 / Flutter 3.47.2 | iOS Files/分享桥接契约、`ios_ffi.py check`、`flutter analyze --no-pub`、`git diff --check` | 41 项 iOS Python 测试通过；22 个活动 ABI 通过；分析零问题；Swift/Xcode、模拟器、真机 Files/分享仍待验证；本提交 |
| 2026-09-13 | Windows / Flutter 3.47.2 / Python 3.13.5 | iOS Keychain 桥接、WebDAV 密码迁移单测与工程契约 | Keychain Dart 2 项通过、iOS shell 8 项通过、22 个 ABI 通过、分析零问题；Security.framework/真机迁移仍待验证；本提交 |
| 2026-09-13 | Windows / Flutter 3.47.2 / Python 3.13.5 | SceneDelegate 冷/热启动 URL、Inbox 复制与 Dart 队列 | 外部文件单测 2 项、iOS shell 9 项、分析零问题；Swift/系统回调/真机访问及页面消费仍待验证；本提交 |
| 2026-09-13 | Windows / Flutter 3.47.2 / Dart 3.13.2 / Python 3.13.5 | 下载沙盒路径；10 文件 Flutter 专项、analyze、iOS Python/ABI、Android ARM64 debug 构建 | 71 项 Flutter（含新增路径 14 项）、43 项 Python、22 个 ABI 通过；分析零问题、APK 构建成功；Apple 沙盒与迁移仍待验证，范围与命令见顶部；本提交 |
| 2026-09-13 | Windows / Python 3.13.5 / Flutter 3.47.2 / Dart 3.13.2 | GitHub 工作流、Release 收据/IPA 封装；Python/ABI、锁文件获取、analyze、路径专项、Actionlint、Black、Bash 语法与计划预览 | 73 项 Python、22 个 ABI、17 项 Flutter 通过，分析零问题，其余检查通过；新增封装回归的初次失败和修复结果见顶部，非 Apple/签名证据；本提交 |
| 2026-09-16 | Windows / Flutter 3.47.2 / Python 3.13.5 | `AudioInterruptionPolicy`、播放/音频会话/媒体通知/恢复/切歌/MV 专项；iOS shell 与 FFI | 中断策略 4 项、播放相关 42 项、iOS Python 14 项通过；`flutter analyze --no-pub` 零问题，24 个活动 ABI 通过；Apple AVAudioSession 与真机事件仍待验证；this commit |
| 2026-09-17 | Windows / Flutter 3.47.2 / Dart 3.13.2 / Python 3.13.5 | 原生路由桥接契约、15 文件播放专项、分析、FFI、Android ARM64 debug 构建 | Flutter 75 项、Python 79 项、24 ABI 通过，lib/test 分析零问题，APK 成功；全项目第三方 7 条 info 与首轮已修复测试导入错误见顶部；Apple/XCTest/设备待验证；本提交 |
| 2026-09-18 | Windows / Rust 1.93.1 / Flutter 3.47.2 / Python 3.13.5 | Rust 后台请求准入、下载扩展回归、FFI/平台通道与 Android native/APK | Rust 45 项（含准入 6 项）、Flutter 86 项、Python 80 项、25 ABI 通过；lib/test 分析零问题，全项目第三方 7 条 info；Android 重建/包内导出通过，Apple/XCTest/设备待验证；本提交 |
| — | Apple 编译/Release ABI/模拟器 | 尚未执行 | 首轮 GitHub macOS 运行待仓库建立；当前工作流含设备构建，不运行模拟器探针 |
| — | 真机播放/下载/文件/性能 | 尚未执行 | 待相应功能接入 |
| — | 免费签名/真实到期/续签/覆盖升级 | 尚未执行 | 待 M0 起建立跨 7 天观察记录 |

后续检查失败时保留失败结果、原因和修复验证，不以最新一次通过删除必要历史。区分本次新增回归和已有失败。

## 6. 待确认项、限制与风险

| 项目 | 当前状态 | 下一步/解除条件 |
| --- | --- | --- |
| Mac/Xcode 与真机资源 | 用户无本地 Mac；GitHub macOS 构建已接线，仓库/首跑待办 | 记录远程实际工具版本、用户测试机型/系统及签名工具，不记录设备唯一标识；托管构建与真机验收分开 |
| GitHub 构建与产物保留 | 手动 artifact 测试流程，尚无真实 Apple 运行 | 仓库建立后首跑；核对 runner 额度/费用、14 天保留期，审查真实 Pod/SPM 锁文件；完整发行审计与模拟器门禁继续待补 |
| 最低 iOS 版本 | 暂定 15.0，未锁定 | 按实际 Flutter/Xcode/插件编译要求确定 |
| 免费签名周期/名额 | 官方限制已纳入计划，项目安装未验证 | 当前按 7 天及每台 3 个此类 App 设计；发布前复核并实测 |
| 签名工具 | Sideloadly 优先、Xcode 基准；AltStore Classic 第二路径待验收 | 记录版本、安装/续签结果及 Bundle ID 行为 |
| 后台任务与 loopback | 提交前 Rust 分类已接入；请求形状校验不等于完整后台资格 | 验证 DNS/重定向、短时效资源；依赖应用进程的任务接入真实持久化等待/恢复 |
| 改签名身份/卸载数据风险 | 方案已列，未验证 | 覆盖安装、完整外部备份、相对路径与跨 ID 导入测试 |
| 下载旧路径与任务恢复 | 默认目录已修正，但偏好和任务仍为绝对路径 | 实现旧目录显式迁移、相对标识、失败回滚及覆盖安装后的容器变化恢复；不把默认值重定位视为任务恢复 |
| 额外扩展/付费 capability | 首发排除，不列作已支持 | 后续独立验证 entitlement/App ID/共享容器要求再决策 |
| 共用折叠布局测试回归 | 2026-09-13：2 项侧栏键断言在本轮与 `4b20c91` 源码快照均失败 | 单独核对竖向连续窗格的导航形态及 fixture 期望；不通过放宽断言掩盖问题，保留全量失败记录 |

## 7. 下一次工作入口

1. 读取本文件、工作计划及项目规则，检查工作区，保留其他进行中的修改。
2. 用户建立仓库并放入经审查的已提交源码后，按 IOS_BUILD.md 手动运行 **Actions → iOS unsigned IPA → Run workflow**；首次保持 Intel 模拟器选项关闭，不上传本地配置、签名资料或对话记录。
3. 收集首次 macOS/Xcode/SDK/CocoaPods 日志，先处理实际 QuickJS Apple bindings/静态链接/pod/SPM 问题；成功后审查真实 Podfile.lock/Package.resolved 并提交，补模拟器 XCTest 与 Flutter 主/worker isolate 运行门禁。
4. 取得并校验 artifact 内 IPA，用户按 IOS_SELF_SIGNING.md 自签，记录工具/系统版本与真机脱离电脑启动；再验收最短插件/播放/下载/Files 链路，从 M0 开始建立真实 7 天到期/续签观察。
5. 等待仓库/设备结果期间可独立继续 M3/M4：旧默认目录及已保存路径/任务迁移、相对资源标识、容器变化与失败回滚，再接 Files 音频导出及分级后台传输；不把默认路径单测当作完整下载验收。
6. 在可启动基线上推进 M2 音频会话/系统媒体控制及完整迁移/性能验收；保留平台 parity、最低系统与设备生命周期待办，不把主机结果提升为设备证据。

## 8. 变更日志

### 2026-09-12：初始化状态跟踪

- 完成状态看板、功能清单、验证账本、风险与下次工作入口。
- 将持续更新规则写入项目 `AGENTS.md`，供后续会话读取遵循。
- README 与工作计划增加本文件入口，实际实施进度统一在此维护。
- 本次没有实施 iOS 功能，也没有生成 IPA；下一步为 M0。

### 2026-09-12：启动 M0 与 M1 共用层准备

- 已读取工作计划和状态，当前 Windows 主机：Flutter 3.47.2（d3b14c8769）、Dart 3.13.2、rustc 1.93.1。Apple 环境/设备仍待确认。
- fast-context 工具本轮未提供，使用文件读取与 rg。保留未跟踪的 `.workbuddy/`，不纳入提交。
- flutter_miuix 仍为本地路径，当前 checkout 为 `964c180e3b4687820986a53ff2d8b7bc9cf7a395`；尚未改变获取方式或声称依赖可复现。
- `ce9e422` 完成共用加载器与 8 处 FFI 入口收敛，按 isolate 延迟缓存；未知平台显式报错，iOS 使用 `DynamicLibrary.process()`，保留其他平台文件名。新增 8 项策略/缓存/异常/worker isolate 测试。
- Cargo 增加 `staticlib`，保留 `cdylib`/`lib`；未启用 `native-lyric-renderer`。归档渲染入口仅替换加载器，不恢复生产使用；活动歌词仍由 Flutter 渲染。
- 初次 analyze 检出移除 `dart:io` 导致 bridge HTTP 类型缺失，已恢复 import，重新检查零问题。
- 定向测试命令：PATH 前置 `rust/target/debug` 后运行 `flutter test --no-pub test/native_library_test.dart test/lazy_plugin_bridge_test.dart test/download_tags_ffi_test.dart test/download_directory_picker_test.dart test/native_lyric_math_test.dart test/download_lyric_ffi_test.dart`，19 项通过；真实 Windows DLL 调用覆盖插件、标签和歌词 worker isolate，不代表 iOS ABI。
- 广泛回归首次并行执行 `flutter test --no-pub` 与 Cargo workspace 测试遇到主机内存/页面文件不足（Rust os error 1455、Flutter 测试进程退出），中止 Flutter 本轮执行并改用低并发重试；未将资源失败判定为源码既有缺陷。
- iOS shell、Apple 静态链接/符号保留、设备运行和签名续签仍待执行；免费账户期限和能力限制不变。

### 2026-09-12：接续对话记录，收尾共用 FFI

- 本次启动时：核对对话遗留改动，串行重跑 Rust workspace 与 Flutter 全量回归；收尾结果见下方记录。
- 本轮未提供 fast-context，使用文件读取与 rg；保留 .workbuddy/ 和对话原文，不纳入功能提交。

- 本轮 `flutter analyze --no-pub` 通过（零问题）；首次串行 Rust workspace 回归在 live Tencent 验收失败：搜索成功，上游播放源接口返回错误。继续使用 `--no-fail-fast` 收集完整结果，不修改插件或弱化验收断言。
- `--no-fail-fast` 复跑时 Tencent 通过；`concurrent_ffi_results_remain_isolated_across_threads` 超过数分钟未结束，定向终止该测试进程以收集其余 target（其余通过）。随后以 `-j 1 -- --test-threads=1` 复核，结果见下方本轮记录；`-j 1` 仅限制编译任务，不限制测试线程。并发测试停滞原因待定位，不归因于本次平台加载器。

### 2026-09-12：再次接续执行

- 本次启动时：审查遗留 FFI 差异；重新执行低并发 host 回归，补齐 BUILD 文档旧加载策略说明。此前串行回归日志已结束，仍以本轮命令结果记录验收。
- 保留未跟踪的 .workbuddy/ 与 docs/对话.md；本轮无 fast-context 工具，使用文件读取与 rg。

- 本轮 `flutter analyze --no-pub` 零问题；`cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked -j 1` 成功。
- Rust 首次串行 workspace 回归失败于 live Tencent 搜索连续两次空结果；保留此失败，未修改断言。随后执行 `cargo test --manifest-path rust/Cargo.toml --workspace --locked --no-fail-fast -j 1 -- --test-threads=1` 全部通过（153 项、2 项忽略），包含此前停滞的并发 FFI 测试；这是低并发重试通过，非已定位或修复资源/并发问题。
- BUILD 文档两处平台加载说明已同步，所有 8 个加载入口复核完成；iOS 进程符号策略仅为链接准备，不表示 Apple ABI 已验收。

- `flutter test --no-pub --concurrency=1`（PATH 前置 `rust/target/debug`）：334 项全部通过；`dart format --output=none --set-exit-if-changed` 检查 10 个相关 Dart 文件，零格式变更。

- Android `scripts/build-arm64-v8a.bat debug` 通过：Rust ARM64 release 库及 Flutter debug APK 均构建成功；package_info_plus 的 Kotlin Gradle Plugin 提示为后续工具链兼容风险，不是本次构建失败。未开展 Android 真机功能验证。
- 收尾：共用加载器/staticlib 这一独立准备项已实现、审查并通过 host/Android 构建检查，随 `ce9e422` 保存；M0/M1 整体仍进行中。下一步固定 flutter_miuix 依赖、建立 iOS shell 与 Apple 静态集成，再验证 Release ABI/设备启动；免费签名及真实 7 天续签周期仍待验证。

### 2026-09-12：M0 固定 UI 依赖

- 本次启动时：将 flutter_miuix 的本机路径切换为当前已回归的完整 Git SHA，更新锁文件及构建指引，验证远程获取和共用层回归。
- 已核对本地依赖的已跟踪文件无修改；远程 HEAD 与本地提交均为 964c180e3b4687820986a53ff2d8b7bc9cf7a395。保留依赖目录的未跟踪说明文件和本仓库 .workbuddy/。
- 本轮 fast-context 未提供，使用文件读取与 rg；Apple 编译/签名/续签仍待验证。

- `flutter pub get` 成功（仅 flutter_miuix 一项依赖来源变化）；`flutter pub get --enforce-lockfile` 成功；package_config 指向 Pub Git 缓存而非原 checkout，缓存 HEAD 与固定 SHA 一致且已跟踪文件无差异。
- `flutter analyze --no-pub` 零问题；`.gitignore` 增加本地覆盖文件，`git check-ignore pubspec_overrides.yaml` 通过。后续全量回归和 Android 构建结果见下方。

- `flutter test --no-pub --concurrency=1`：334 项全部通过（Windows DLL 路径与上一轮一致）。此变更未调整 Rust 源码；Rust workspace 结果沿用 ce9e422，不标作本轮重跑。

- `scripts/build-arm64-v8a.bat debug` 成功；仍有 package_info_plus 的 KGP 迁移提示。未执行 Apple 构建或设备测试，不将 Android 构建视为 iOS 验证。
- 完成：UI 依赖获取方式及锁文件已固定，文档包含本机联调覆盖与发布前移除覆盖的要求；随 `921f6b9` 保存。下一步为 iOS shell/静态集成与 Mac 工具链验证；M0/M1 保持进行中，免费账户签名和 7 天续签观察仍待执行。

### 2026-09-12：M1 iOS 工程骨架

- 本次启动时：生成 Flutter iOS shell、配置部署目标与单 App 基线，补充静态配置测试和 Mac 接入说明。Apple 静态库集成、编译及真机验证仍待执行。
- 本轮 fast-context 未提供；使用文件读取与 rg，保留 .workbuddy/。

- 已生成 Flutter 3.47.2 默认 SPM/SceneDelegate 工程，补入官方 Podfile/xcconfig fallback；使用 cc.baka.music、iOS 15.0、仅 audio 后台模式。未设置个人 Team/profile，未全局放开 ATS 或提前暴露 Documents。
- 图标/启动图从现有品牌资源生成，AppIcon 为 RGB 无 alpha；新增 5 项 Python 主机配置检查全部通过。Swift RunnerTests 已增加配置断言，Apple 执行仍待验证。

- `flutter analyze --no-pub` 零问题。生成工作在临时目录进行，只复制 ios/ 并追加 .metadata 的 iOS 记录；Android/lib/pubspec 无源码差异。生成与验证未使用 Apple 工具链。

- `flutter test --no-pub --concurrency=1` 334 项通过；`scripts/build-arm64-v8a.bat debug` 成功生成 ARM64 APK。Rust 源码未变，workspace 测试沿用 ce9e422；本轮 Android 构建执行了 Rust ARM64 库构建。
- 格式与 diff 检查通过；生成配置、插件注册文件、Pods/SPM 临时文件与签名产物的忽略规则已核验。
- 收尾：iOS 工程骨架准备项完成，Apple 编译/插件解析/Swift 测试待验证；新增 IOS_BUILD.md 记录缺失静态链接和 Mac 接入顺序。下一步实现 XCFramework 构建、薄插件/pod 接线及 Release ABI 检查。M0/M1 整体未完成，无 IPA，无真机或免费签名/7 天续签实测。

- Flutter 构建自动迁移 analysis_options.yaml，新增 ios/** 平台目录排除；已对照 SDK 的 AnalysisOptionsMigration 确认来源，纳入同一 shell 提交。iOS 配置由独立 Python 检查覆盖，Swift 编译仍待 Apple 环境。

## 自定义壁纸体验重构（2026-09-12）

- 已实现（本提交）：外观卡片内仅保留无图标/描述/额外分割线的壁纸入口；独立二级页沿用自适应路由和共享设置卡片。启用壁纸后，共享卡片、首页榜单、搜索框/历史条目使用 45% 不透明度，顶栏 22%；高对比度保持实心，底栏与弹窗不变。
- 照片选择：Android Photo Picker（旧系统无提供者时由系统回退）/iOS 照片库，关闭完整元数据请求；iOS 新增照片用途声明；Android 启动恢复被系统回收的选择，失败保留原壁纸。图片校验、规范化、保存及清理继续使用 Rust。
- 主机验证：Windows/PowerShell，Flutter 3.47.2、Dart 3.13.2；`flutter analyze --no-pub` 零问题；`flutter test --no-pub --concurrency=1` **540 项通过**；`python -m unittest discover -s scripts -p test_ios_shell.py -v` **5 项通过**（更新照片用途声明断言，仍禁止相机/麦克风/通讯录/照片写入权限）。
- `flutter build apk --debug --target-platform android-arm64 --no-pub` 成功；保留既有 package_info_plus KGP 未来迁移警告。主壳层 8 张横竖屏截图以 Noto Sans SC/Material Icons 主机字体复核；二级页覆盖窄屏、短高和 2 倍文字，照片平台参数使用 mock 测试。均不作为设备证明。
- Apple 编译、照片选择及真机视觉验证待执行；免费账户签名/续签限制及既有 parity 待办不变。


## 2026-09-21：共享本地音乐视图文案与 Android 入口

- 已实现（this commit）：共享 LocalMusicView 支持托管文件副本操作文案；正式入口和应用级 owner 仅在 Android 使用，未开放 iOS 文件导入。
- Windows 主机验证：导航三专项及本地视图/session/平台适配共 30 项通过；新增共享文案测试后视图 4 项复跑通过，定向 analyze 零问题，Android Kotlin 编译通过。均非 Apple 编译或设备证明。
- 下一步仍为 iOS security-scoped 访问及导入/播放设备闭环；既有 parity 工作、免费账户签名和续签限制保持待办。Android 完整 native 安装包与设备出声也仍待验证。

## 2026-09-21：共享本地内嵌封面链路

- 已实现（this commit，主机验证）：Rust 读取内嵌封面并校验/缓存，本地解析器传递 file URI，共享 Flutter 封面加载器增加本地读取。未增加 iOS 平台授权或生产入口。
- 主机阶段：Rust 本地库专项 12 项、Flutter 封面/解析器/播放回归 5 项通过，定向 analyze 零问题。Apple 编译、设备封面效果、免费账户签名续签及既有 parity 仍待验证。

- 收尾：Android Rust 库构建成功，APK 资源压缩受宿主 C 盘空间不足阻碍，未新安装。曲库批量封面、目录图和歌词仍待完成；共享实现不代表 iOS 已接平台导入或通过设备验证。


## 共享诊断日志（2026-10-19，已实现，待 Apple/设备验证）

- 已实现（this commit）：Rust 有界持久化日志/异常归档与异步写入线程；Flutter
  运行异常、启动、播放、扫描、下载、插件及网络诊断；本地/在线设置共用日志页。
  新增 baka_diagnostics ABI，已同步 C 头文件和 RunnerTests 静态链接符号清单。
- 主机验证：Flutter 相关回归 52 项通过，最终日志/导航调整后 8 项复跑通过；
  Rust 相关 18 项通过，baka-logging clippy 与 baka-ffi 构建通过；变更 Dart analyze
  无问题，ios_ffi.py check 验证 43 个生产符号。完整命令/边界见 docs/LOGGING.md。
- 待验证：在 Apple 主机重建包含新 ABI 的 XCFramework，验证 Release 静态链接、
  真机异常保留和 Files 导出；本次 Windows 检查不是 Apple/设备证据。
  其他 parity 与免费账户签名/续签限制继续按本文件原有记录保留。
