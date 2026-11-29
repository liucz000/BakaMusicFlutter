# CI HCPP policy and publication audit

Current CI source explicitly disables HCPP. The shared main Android manifest
contains exactly one application metadata entry named
io.flutter.embedding.android.EnableHcpp with value false. No debug/profile
manifest overrides it. The Surface ARM32/ARM64 and Texture ARM64 packages use
that same manifest through scripts/build-release.ps1.

The Android workflow restores official Flutter stable 3.50.1 at framework
ae9b586f34a8443573f82ef57c3bf914a908cbf7. No custom engine repository, archived
engine script or HcppRuntimePolicy startup wiring remains in the CI build path.
The build script passes no explicit --enable-hcpp override. The pinned Flutter
Gradle helper supplies its HCPP default only when manifest metadata is absent;
the existing false value therefore survives host feature defaults. An explicit
CLI enable flag would override it, but this pipeline does not pass one.

## Existing Release is from before the policy fix

The published v0.5.6+5006 Android receipt names source
116cc01b481c60bc308ec0f0d08ad1e4ed862ff3, run 46174598714, attempt 1.
That source predates 247d600, which pins HCPP off. All three actual published
APKs were downloaded and inspected; each contains EnableHcpp=true:

| APK variant | Published APK SHA256 | EnableHcpp |
| --- | --- | --- |
| Surface arm64-v8a | e0d90808ab441d7fe85043b85686300a3f971b008c8101badee3ef135ab72d20 | true |
| Texture arm64-v8a | d55ae37d4609b5f478c6c0e316e71b7ce13e1bb759cd203212ea28ce3c0e88f6 | true |
| Surface armeabi-v7a | ff8850afeec82787ee21a66f3c9ef9b42ab24eb645e3de9bfe4202253d25a07b | true |

All APK hashes match the published SHA256SUMS; ABI and ZIP CRC checks passed.
The temporary downloads were deleted after inspection. The currently preserved
local official APK is a separate explicit-off build, verified during restoration
with SHA256 4fd7b4a58cecf4b7c8fb4346ab9b2952d53abcbbb260c909b513aa46b5b04f30.

Release: https://github.com/Zencok/BakaMusicFlutter/releases/tag/v0.5.6%2B5006
Previous successful CI: https://github.com/Zencok/BakaMusicFlutter/actions/runs/46174598714

The mobile workflow's main-branch push filter watches pubspec.yaml. The six
completed local commits and this audit change documentation/task records only;
pushing them does not automatically rebuild or replace that existing Release.
No version change or release replacement is part of this audit.

## Validation and delivery scope

- All 31 mobile CI script tests passed in 2.632 seconds.
- Release PowerShell syntax and current manifest/pipeline policy checks passed.
- The official SDK helper files examined have no local diff.
- The three published APK metadata values were checked independently of source.
- git diff --check passed; no app rebuild or new CI run is claimed.
- Push scope is main's six completed local commits plus this archived audit.
  Binary archives, device diagnostics and one-off local helpers stay outside Git.
- External Claude calls remain disabled by the user override.
