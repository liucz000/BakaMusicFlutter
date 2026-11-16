# Plugin Buffer compatibility

Pinned upstream JavaScript implementations used only for the third-party
plugin Node Buffer contract. Cryptographic primitives remain in Rust.

| Package | Version | Source SHA256 |
| --- | --- | --- |
| [buffer](https://www.npmjs.com/package/buffer/v/6.0.3) | 6.0.3 | `c25853fd31addfce188b01061fe85bfe667d5fb6c7a7bbb1c83d0ddfd8627acc` |
| [base64-js](https://www.npmjs.com/package/base64-js/v/1.5.1) | 1.5.1 | `829eadd8a1a441d25be0cb93b00e16a0d0c20fd294db95d8f2ed87e6954b7182` |
| [ieee754](https://www.npmjs.com/package/ieee754/v/1.2.1) | 1.2.1 | `fe3e2b20c1ebb57c3b390c8f685ad1e04e6f493517fa7e432f4351bb77a1a4d0` |

Sources are unmodified, and each accompanying LICENSE must be retained.
`compat.js` contains the local modern-Node adjustments for Uint8Array copy
targets and strict concat length validation; it does not edit upstream sources.
`buffer.rs` loads them in a private per-context CommonJS wrapper before the
other plugin shims. No npm runtime or access to native Node modules is added.

Coverage includes copy (including overlaps), shared ArrayBuffer/slice views,
integer and 64-bit BigInt endian I/O, IEEE754 floats, byteLength, write/fill,
encodings, byte search, comparison, swaps and JSON conversion.

This is the Node Buffer byte API, not the rest of Node: filesystem, process,
native module loading, Blob/File, and the full Node buffer module are outside
this wrapper. See the shim inventory for other module limits.

## Validation and Android packaging

`scripts/build_plugin_buffer_vectors.cjs` regenerates ten groups of desktop
Node vectors from `tests/fixtures/buffer_contract.js`. The unchanged fixture
runs in QuickJS in `tests/buffer_compat.rs`, including overlap copies, shared
views, 8/16/32/48/64-bit I/O, floats, encodings and error types. Existing host
tests also cover Buffer, Axios, crypto, exports, cancellation and lyrics.
An unmodified Soda 3.4.1 loaded in the real Rust host and returned 20 items
from an actual HTTPS search after this change.

Android packaging requires the `[plugin-buffer:node-6.0.3]` binary marker.
Rebuild the selected native ABIs before creating an APK; Flutter does not
compile Rust. For the default arm64 test device:

```powershell
./scripts/build-plugin-android.ps1 -Targets aarch64-linux-android
D:/flutter/bin/flutter.bat build apk --release --target-platform android-arm64 --split-per-abi
```
