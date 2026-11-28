# Stable SDK and HCPP-off restoration

User reported frequent release-buffer callbacks during playback with the main SDK experiment and explicitly requested restoring stable Flutter and the HCPP-disabled device build.

Shared D:\flutter is back on stable ae9b586f34a8443573f82ef57c3bf914a908cbf7 (Flutter 3.50.1, Dart 3.14.0). Pre-existing SDK pubspec.lock edits restored from stash 6de3042d1b6 and compared against the stashed content. The backup stash remains available. flutter pub get --enforce-lockfile passed for the application, restoring stable tool metadata without changing the tracked application lockfile.

Restored the previously verified local stable HCPP-off control APK without clearing device data. Installed SHA-256 105839c341e883e8713cadbf841840c2c23e99300f084c39d8c5e067c7c66620 matched the preserved control. Its libflutter.so hash is f84eed4d7f44fd61f23228c6c65ee69ca23e882e83233f9537978595a85794dd, matching the original stable engine. This control predates the explicit manifest false entry: it has no HCPP metadata and uses the stable default disabled path. Actual device verification confirmed Vulkan logs and zero ImpellerSurface layers, with zero missing-release callback errors during the captured 10-second cold start. Playback was not started as part of this rollback check.

A named copy is saved in ignored artifacts/android-stable-hcpp-off. Development HCPP-on test APK is retained separately with its explicit experimental filename.

No application source or CI pin changed during restoration. CI remains pinned to stable 3.50.1. Before the subsequent user-authorized push, fetched origin/main was 683966b3748c10cf3bf3daf6c92c7ea15404ac71 and did not include 247d600 (the explicit HCPP=false fix). Local release scripts do not pass --enable-hcpp; the explicit opt-in was limited to the manual development build. User then explicitly requested pushing local main.

Validation: SDK version and locked dependency resolution passed, installed hash/engine hash checked, cold-start logs and surface inventory checked. Existing stable application regression evidence is recorded in prior tasks; no new code behavior was added. Raw diagnostics remain outside Git. External Claude calls were not executed.
