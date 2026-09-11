# Android plugin runtime packaging regression

Flutter's APK build packages `android/app/src/main/jniLibs`; it does not compile
the Rust plugin host. Rebuilding `baka_ffi.dll` for Flutter tests does not update
either Android ABI.

On 2026-09-11 the x86_64 library lacked the `[plugin-kind:auto]` runtime detection
marker, while ARM64 contained it. A downloaded LX source using destructuring of
`globalThis.lx` loaded successfully with the current Windows engine in both
`auto` and `lx` modes. An old host instead evaluates it as a native script.
No source credentials or downloaded scripts are included in this repository.

`preBuild` now verifies that every packaged Baka runtime contains runtime auto
detection. This is a minimum compatibility check, not a complete source/binary
freshness check. Rebuild both ABIs after Rust changes:

```powershell
./scripts/build-plugin-android.ps1
flutter build apk --debug --target-platform android-arm64,android-x64
```

Validation: the guard rejected the old x86_64 library before rebuilding.
The Rust regression fixture exercises destructured LX APIs and dynamic sources
without network calls. Actual Android-device import still needs device testing.
