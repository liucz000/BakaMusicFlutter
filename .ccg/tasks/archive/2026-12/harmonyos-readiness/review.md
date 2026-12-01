# Readiness assessment

Scope: preparation advice only; no platform implementation or SDK installation.

Repository findings:
- No ohos platform directory. pubspec.yaml requires Flutter >=3.50.1 and Dart ^3.14.0.
- Local just_audio and audio_service packages declare no OHOS platform implementation.
- NativeLibraryLoader has no OHOS case. Startup and local playback contain Android/iOS gates.
- Rust is pinned to 1.100.0; OHOS target and linker configuration are absent from the reviewed configuration.
- QuickJS C bindings, bundled SQLite, TLS/ring and custom codec dependencies need target compilation validation.
- Android playback contains custom Media3 renderers and native decoder integration; community plugin replacement cannot establish parity.

Upstream references checked:
- https://gitcode.com/CPF-Flutter advertises Flutter-OH 3.44.9 Release; its roadmap is explicitly estimated, not a compatibility guarantee.
- https://docs.flutter.dev/reference/supported-platforms does not list HarmonyOS as an upstream supported platform.
- https://doc.rust-lang.org/rustc/platform-support/openharmony.html documents aarch64-unknown-linux-ohos and native SDK linker setup.
- https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/avsession-background-scene/ requires media-session and long-running-task integration for background music.
- https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs-V2/faq-debugging-and-running-0000001166752005-V2 describes debug-device signature admission.

Recommended gates: signed blank app on target device; compatible Flutter/Dart dependency resolution; native FFI load and calls; authorized original-file playback; lock-screen/background playback with system media controls; then shared UI and full feature expansion.

Review: local static assessment only. No external Claude calls. No application code changed; builds, tests and device validation were not performed and compatibility remains unproven. Checked relevant dependency declarations and platform policies. No new coding convention identified for spec evolution.
