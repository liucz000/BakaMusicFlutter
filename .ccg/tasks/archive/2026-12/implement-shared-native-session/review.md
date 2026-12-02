# Local review and verification

## Result

Full native session wire protocol is optional and explicitly plugin-activated.
Wire platform is android; installed version/build comes from PackageInfo through
the trusted bridge before plugin restore. Missing metadata fails session calls
without failing startup. No plugin override, startup handshake or idle renewal.
Native handles isolate runtime/config/account ownership; plugins close/reopen on
account changes. Session keys remain native and memory-only. Business mapping
remains in independently distributed protected adapters.

## Review

No external Claude calls per machine override. Local independent review found
one recovery warning: a consumed clock retry incorrectly blocked an unused
renewal when the next 401 contained both hints. Fixed and covered by the
clock-then-renew scenario. Handshake-clock and simultaneous flags are covered.
Shared transport caches clients by current proxy; redirects never forward
credentials. Request snapshots prevent old responses invalidating newer keys.
Actual socket tests cover abort/close, caller cancellation and retired catch,
host shutdown, workspace revocation and proxy replacement. Raw fixture response
sockets remain alive through consumption to avoid server-close/read races.

## Validation

- cargo test -p baka-plugin-host: 149 passed, 3 manual timing tests ignored.
- Native protocol vectors include all eight reference outputs; RFC crypto
  fixtures run through actual lean QuickJS.
- cargo check -p baka-ffi: passed.
- Installed-version Flutter tests: 3 passed using D:/flutter.
- Targeted Dart analysis: exit 0, 13 existing informational lints in bridge.dart.
- cargo clippy -p baka-plugin-host --lib --tests: exit 0; existing warnings in
  unrelated modules retained; two new collapsible-if suggestions corrected.
- Authoring real-host native suite: 13 passed. Node session fixtures are not
  represented as native or live-service verification.
- CCG JS security scanner: passed for supported JS files only. Its quality
  scanner does not support Rust (0 files); native review/Clippy provide Rust
  checks. Change analyzer passed; module README/current contract updated.

## Live acceptance and boundaries

User explicitly authorized direct service testing. Real credentials and raw
results stay in ignored local files; no credentials or signed URLs included here.
After supplied keyVer correction to 2, direct real-host requests passed handshake,
valid credential check, authenticated GET status, and QQ media URL plus ekey.
All five protected providers load in the lean host. Protected QQ resolves live;
protected Apple search returns rows, selected real song returns apple-hls with
/app/key, and public master-key callback returns nonempty ctx/state.
An example guide song no longer exists; tests used actual search results.
Host playlist fetch failed TLS validation; no audio playback or device proof.
Installed-metadata host tests are separate from probe version injected from the
current package manifest. No PC implementation, Apple build, push or deployment.
Existing iOS parity and free-account signing/renewal gates remain open; private
ignored IOS_STATUS is updated in place, with sanitized status captured here.

Final focused native session tests: 13 passed after the Clippy cleanup. Full
authoring suite with configured actual native probe: 51 passed, none skipped.
All real user credentials remain excluded from generated public artifact inputs;
only application proof configuration is concealed in protected output.


Final distribution validation: 627 passed, 36 optional-native tests skipped in
the normal offline suite; the affected optional native Apple business-mapping
fixture was separately enabled against the real probe: 57 passed, none skipped.
Its trusted plaintext remapping checks business mapping, not session cryptography.
Final protected artifact was regenerated and rechecked in the lean host and
real QQ/Apple callback paths; SHA256:
d87c5df5a681a7841ae295379148f8d795fd192366e563bb0da8073a7f023ecb.
Final independent local static review found no remaining Critical/P0/P1 issue.
Staged credential/path scans passed before commits; unrelated edits preserved.
