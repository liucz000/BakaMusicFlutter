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

## Remaining parity boundaries

These differences prevent claiming universal or 100% LX parity:

- Current resolver routes cover `kw/kg/tx/wy/mg` musicUrl. The reference also
  declares `git`, and `local` with musicUrl/lyric/pic. Those need real
  product/protocol integration, not fabricated manifest capabilities.
- Individual abort suppresses callbacks; native transport abort follows host
  call/workspace cancellation. There is no independent SDK socket cancellation
  primitive. Background intervals follow the call lifecycle.
- Update announcements/configuration views have no V2 UI callback. A source
  that never sends `inited` still fails honestly.
- Buffer helpers retain standard UTF-8/base64 and broader byte inputs. Reference
  UTF-16-code-unit encoding, unusual binary/base64 behavior and malformed/emoji
  byte parity are not established. Its binary formatter returns the input view;
  the adapter returns a string.
- Qualities remain permissive rather than using exact source-specific ordered
  allowlists. Script timer coercion/60s clamp, native argument-size guards,
  strict MD5 input rejection and CBC short/long-IV normalization still differ.
- Full 60s startup timeout and 65s never-inited rejection are not wall-clock
  tested; 31s and 13s paths are tested. No APK/device/live remote-service evidence.

## Validation

- `cargo test -p baka-ffi --lib`: 496 passed, 17 explicitly ignored.
- `cargo test -p baka-plugin-host`: 105 passed, 2 explicitly ignored.
- Current Windows DLL: `cargo rustc -p baka-ffi --lib --crate-type cdylib -- -C link-arg=/DEBUG:NONE`.
- `D:/flutter/bin/flutter.bat test --no-pub test/plugin_lx_import_test.dart test/plugin_lx_upgrade_test.dart test/plugin_v2_bridge_test.dart test/lazy_plugin_bridge_test.dart test/plugins/plugin_binding_policy_test.dart`: 9 passed, 1 private-source probe skipped.
- Local independent analysis/review. No external Claude calls.
