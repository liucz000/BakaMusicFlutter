# LX compatibility evidence

Reference: `D:/Github/Music/lx-lxwalnut-music-mobile`, commit
`ad1ecfed2c19ea88da2d06ba879c6ba7d6ff470e`. This is source comparison,
not proof of running the reference app or arbitrary remote sources.

Reference paths: `android/app/src/main/assets/script/user-api-preload.js`,
`src/core/init/userApi/request.js`, and
`android/app/src/main/java/com/lxwalnut/music/mobile/userApi/{Console,JsHandler,UtilsEvent}.java`.

## Repaired and host verified (2026-11-28)

| Boundary | Behavior |
| --- | --- |
| Environment | `lx.env=mobile`, matching the reference; `lx.version=2.0.0` remains the LX API version, distinct from original source display version. Global `env` retains saved settings. |
| Console | Grouping, inspection, table, assertions, counts and timing methods are callable. Circular objects cannot throw out of logging. Lines are bounded to 2,000 characters, forwarding to 20 messages/second, counters/timers to 256 labels each. No-op methods have no UI side effects. |
| Initialization | Readiness requires the source's `inited` and request handler. Invalid initialization rejects immediately. A 65s watchdog allows a 60s HTTP timeout to reach its callback; native initialization has a 70s budget. Two cancellable waits account for the shared timer's 60s per-wait cap. |
| Production restoration | Converted LX hosts complete the handshake before the production loader returns them ready. Deferred LX resolution adds a one-time startup budget while the target is pending. Ordinary V2/media budgets and workspace/phone cancellation remain. |
| HTTP | LX defaults restored: 13s timeout, JSON Accept header and reference User-Agent; explicit headers win. POST JSON string bodies follow reference serialization. Callback retains status, statusMessage, headers and parsed JSON/text or binary body. Standard status descriptions are normalized across HTTP versions; custom HTTP/1 reason phrases are not retained. |
| Media | String, direct object and nested `data.url` responses work. `ekey/eKey` from direct/nested/extra locations, format and quality/type metadata survive instead of discarding encryption information. |
| Installed wrappers | Runtime replaces only SHA-256-pinned historical bundled adapter prefixes. Export grammar, validated manifest and literal source/info JSON must match. Entire export suffix remains verbatim: identity, source, metadata and versions survive. Recognized wrappers need no reimport; unknown/modified V2 code remains unchanged. |
| Isolation | Original source is unchanged; dynamic global lookup stays inside its package context. Ordinary V2 has no LX/Buffer/window aliases or npm access. Nested LX utility objects are frozen. |

Real native regressions cover a stalled default-timeout update request during
both disposable conversion and fresh-host playback (13s each), and production
loading through a 31s stalled request beyond the ordinary 30s JS deadline.
These use real sockets and callback execution. Update URLs are never skipped or
classified by their names. Scripts must handle network errors and send `inited`;
the adapter never fabricates readiness.

AES ECB retains PKCS7: despite the constant name `ECB_128_NoPadding`, the
reference passes transformation `AES` to Java Cipher, whose normal default
uses padding. Existing native crypto/compression regressions remain valid.

## Further contract alignment (2026-11-28)

- Independent cancellation is implemented by reusable `sdk.http.start(options)`
  returning `{promise,abort}`. Rust registers cancellation before future polling;
  abort closes transport and rejects the promise. LX delivers exactly one
  `(error,null,null)` callback, matching the original fetch abort path. Real
  socket tests cover immediate abort, stalled headers/body and an unaffected
  concurrent request, including cancellation without a JS driver. Native IDs
  are canonical strings; stale guard cleanup cannot erase a successor.
- LX timers validate callbacks/nonnegative finite numeric delays, retain numeric
  IDs beginning at zero, use the original `parseInt` conversion and chain native
  waits for delays beyond 60s. Cancellation survives chunk boundaries. Tests
  observe the actual scheduled segments and callback arguments, including
  scientific-notation conversion; they do not wait multiple minutes.
- `lx.utils.buffer` now retains CESU-8 encoding, the original permissive decoder,
  input-view identity for binary formatting, odd/invalid hex pair behavior,
  case-sensitive encodings and Android Base64 rules. Base64 skips nonalphabet
  characters and ignores unused pad bits while rejecting partial padding.
  The [AOSP decoder](https://android.googlesource.com/platform/frameworks/base/+/master/core/java/android/util/Base64.java)
  independently confirms the decoder states. Fixed vectors cover emoji,
  isolated surrogates, malformed bytes, punctuation, padding and rejected inputs.
  Ordinary V2 and the extra Buffer global retain standard byte semantics.
- Crypto strings use Java UTF-8; byte arrays use LX's decoder-to-base64 path.
  MD5 requires strings and bounds the percent-encoded argument. Native helper
  string limits, request packet and normalized musicUrl response message limits
  are enforced. Nonempty CBC IVs are zero-padded/truncated to 16 bytes; empty IV
  uses a generated IV, as the Java no-IV overload does. Cipher/key failures
  produce empty buffers. Native encryption and hashing remain Rust primitives.
- Source qualities use the original ordered per-source allowlists. Prepared
  `git` and `local` musicUrl contexts now execute in the actual converted host;
  local URL resolution does not require a quality. New imports advertise the
  initialized protocols. Old wrappers preserve their exported manifests; an
  explicit source update/reimport is needed to advertise newly supported
  protocols absent from their old manifests. This does not establish a complete
  provider installation/binding or local-player UI journey.
- Full 60s request timeout and real 65s never-inited watchdog now execute in
  native regressions. The production loader remains under the independent 70s
  startup budget; media call budgets still exclude only initialization time.

## Remaining parity boundaries

These differences prevent claiming universal or 100% LX parity:

- Prepared musicUrl transport covers `kw/kg/tx/wy/mg/git/local`. Real git/local
  provider/binding journeys still need product evidence. Local lyric/pic need
  explicit architecture work: current resolver bindings preserve provider-owned
  lyrics and cover capabilities. They are not advertised as resolver callbacks.
- Background intervals still follow the call lifecycle.
- Update announcements/configuration views have no V2 UI callback. A source
  that never sends `inited` still fails honestly.
- Compatibility extensions remain: missing source type/qualities spelling alias
  accepted, malformed neighbors skipped, sources without playable musicUrl
  omitted (except local), dynamic globals/intervals/Buffer/zlib supplied. NaN
  and Infinity delays reject rather than relying on unverified JNI conversions.
  Native randomBytes retains its resource limit. These are deliberate deviations.
- No Android device run verifies malformed Base64, generated CBC IV behavior or
  native JNI exceptional values. Host vectors prove the implemented contract,
  not remote service availability or actual listening. No APK/device evidence.

## Validation

- Earlier repair: FFI 496 passed/17 ignored; host 105 passed/2 ignored. Further
  alignment validation is recorded in the archived align-lx-contracts review.
- Further alignment: `cargo test -p baka-ffi --lib --quiet -- --test-threads=4`
  passed 502 tests/17 explicit ignores; full host suite passed 110/2 ignores.
  Default-concurrency FFI first reported two audio resume fixture failures
  (missing If-Range); both passed isolated and the controlled full rerun passed.
  Cause remains unconfirmed; no download implementation was changed.
- Updated Windows DLL and the same Flutter suite passed 9 tests/1 private-source
  probe skip. Authoring contract tests passed 5 and fixture checker smoke passed.
- Current Windows DLL: `cargo rustc -p baka-ffi --lib --crate-type cdylib -- -C link-arg=/DEBUG:NONE`.
- `D:/flutter/bin/flutter.bat test --no-pub test/plugin_lx_import_test.dart test/plugin_lx_upgrade_test.dart test/plugin_v2_bridge_test.dart test/lazy_plugin_bridge_test.dart test/plugins/plugin_binding_policy_test.dart`: 9 passed, 1 private-source probe skipped.
- Local independent analysis/review. No external Claude calls.
