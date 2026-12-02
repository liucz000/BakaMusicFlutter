# Requirements

Implement the full shared session protocol in Rust. No automatic requests at
startup/import/configuration: plugins explicitly activate/use the SDK. Wire
platform is android on this application; appVer comes from installed app metadata.
Keep business mapping in plugins, and all real secrets in ignored local config.
Preserve unrelated navigation work and existing plugin compatibility. No Claude,
no PC implementation, no push. Complete previous native crypto work as needed.

# Plan and ownership

1. Protocol worker owns session_protocol.rs and its tests: complete cryptographic
wire client, lazy sessions, bounded recovery, isolated configuration and transport.
2. Identity worker owns app_identity.rs, Dart/FFI version metadata wiring and
related tests; installed version must arrive before plugin execution, without I/O.
3. Lead owns SDK shim/v2.js integration, host wiring, actual QuickJS regressions,
private provider integration and portable authoring contract as applicable.
4. Lead reviews combined diff/security/lifecycle, runs meaningful native and Dart
checks, updates affected current specs and iOS status, then commits coherent work
and archives. No external Claude calls per explicit machine override.
