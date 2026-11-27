# Phone plugin import review

## Scope and result

Temporary Rust LAN receiver, phone browser link handoff, immutable LX/V2 and
subscription preview, explicit receiving-device confirmations and atomic
registry publication. Flutter owns the sheet, QR code, focus and lifecycle.
No external Claude calls were made, per the machine-wide user override.

Independent final local review found no remaining Critical or Warning items.
Resolved findings: cancellation during preference persistence now compensates
the durable registry; compensation failure still attempts native rollback;
pre-publication cancellation does not initialize the previous registry again;
activation verifies the complete preview manifest, including the pending LX
binding continuation.

## Validation

- `flutter test test/phone_plugin_import_bridge_test.dart`: passed against the
  Windows release DLL. Exercises actual LAN handoff, no automatic fetch,
  retained confirmed bytes, disabled/settings preservation, subscription
  atomicity, stale preview rejection, manifest drift, held preference writes,
  cancelled socket bodies, workspace revocation and original LX display version.
- Combined plugin/UI/LX/content/workspace/localization/navigation regression:
  **112 passed, 1 private sample skipped**. Includes
  `app_page_transitions_test.dart`, `secondary_navigation_test.dart` and
  `adaptive_detail_workspace_transition_test.dart`.
- `flutter analyze --no-fatal-infos`: exit 0, **382 informational findings**,
  no errors or warnings.
- `flutter test --reporter expanded`: **2483 passed, 13 skipped, 4 failed**.
  Two `plugin_network_settings_test.dart` cases retain a pre-existing missing
  widget finder failure at line 83, reproduced before this feature. Two
  `player_landscape_test.dart` cases fail in the full run at line 1326; the
  complete player file passes independently (**60 passed**), matching the
  earlier baseline behavior. The full suite is not claimed as passing.
- `cargo test -p baka-ffi plugin --lib`: **54 passed, 1 live-provider smoke ignored**.
- `cargo test -p baka-ffi lx_v2_migration --lib`: **12 passed, 1 local-sample probe ignored**.
- Native receiver subset: **10 passed**, covering production HTTP-handler admission,
  malformed requests, origin/host/token/body/rate bounds, live HTTP GET/POST,
  occupied pending link, slow clients, port closure, replacement/expiry/stop/
  workspace revocation, registry cancellation and manifest equality.
- Embedded browser script: 12 language/status combinations passed with Node.
- `cargo build -p baka-ffi --release`: Windows release succeeded.
- Final Windows DLL bridge/panel/import rerun: **22 passed**.
- `scripts/build-plugin-android.ps1`: Android arm64 release succeeded; copied
  `libbaka_ffi.so` verified as ELF64 / AArch64. Generated native binaries are
  excluded from the commit; no APK/device run is claimed.
- `git diff --check`: passed before final staging.

## Security and evidence boundary

Only discovered eligible private IPv4 interfaces are bound. Fragment tokens
are removed from phone browser history, submissions use a header, and plugin
URLs stay out of user-facing errors and logs. Native session/workspace checks
guard download, inspection and publication. The README/DESIGN describe trusted
LAN HTTP, five-minute expiry, request/subscription bounds and lack of relay or
firewall changes.

The generic security skill scanner recognizes neither Dart nor Rust; its zero
recognized files are not a security pass. Manual protocol review, native
handler tests and real socket/bridge tests provide the relevant evidence.
This host intercepts/reframes some loopback HTTP responses, so malformed HTTP
and rate-limit assertions call the exact production handler in memory while
ordinary HTTP transport and cancellation retain real socket tests.

Synchronous plugin JavaScript retains the existing host 30-second CPU deadline;
session cancellation forbids late publication without replacing the VM interrupt
mechanism. Asynchronous HTTP/timer cancellation is separately covered.

Physical phone/car/TV scanning, network isolation/firewall behavior and remote
focus remain separate device acceptance work. Host tests and an Android build
do not establish physical-device behavior.
