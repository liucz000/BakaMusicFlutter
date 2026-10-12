# rquickjs-sys 0.14.0 platform bindings

Upstream source: crates.io rquickjs-sys 0.14.0 (MIT), archive SHA-256
cee271d0eeba64f0915b846cb7ae02e16faf3dfdffdca91731101d9d30fe3423.
QuickJS source and existing license headers are retained.
Only the native source distribution is needed here; upstream WASM libc archives
and unrelated engine examples are not imported. WASM is not a supported build
target for this vendored package.

Android ARM64/x86_64 bindings are copied from this version's matching Linux-musl
LP64 bindings, not from 0.9.0. The ABI structs contain no libc objects. Both
Android targets must compile against the updated engine before release.

Apple builds retain target-specific bindgen with cc's actual Clang arguments,
SDK and deployment target. Host include discovery is disabled for iOS; bundled
host bindings still follow the upstream host/cross-compilation guard. Windows
checks are not evidence of an Apple build.
