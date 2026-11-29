# Official engine restored; experiment archived

The selected release scheme is the pinned official Flutter stable engine,
explicit EnableHcpp=false, and SurfaceView with Impeller Vulkan. Custom engine
substitution, startup JNI policy and the experimental engine CI are removed.
The two READMEs document the selected policy. The existing manifest already
contains the required false setting; no new manifest behavior was needed.

## Recoverable private archive

- Path: D:/Backups/BakaMusicFlutter/hcpp-engine-20261129.zip
- Size: 223,497,531 bytes (213 MiB).
- SHA256: 5f882d4afc26a8188a57719f05d6ea2902461997fa3d50cedcfbfd050acda643
- All 68 ZIP members were checked against the archive manifest; CRC checks passed.
- Contains both completed arm64 engine JARs, native tests, symbols, the actually
  tested unstripped patched APK, integration snapshots, exact patch/build pins
  and selected findings. Downloaded dependencies and object files are excluded.
- Upstream issue: https://github.com/flutter/flutter/issues/197561

This archive preserves an experiment, not a maintained release dependency.
The later stripped APK was never completed/device-tested. Its old verifier
rejects the upstream symbols ZIP's additional LICENSE.android_symbols.md entry.
The historical stock control lacks explicit HCPP metadata; use the newly built
and verified package below when an explicit-off artifact is needed.

## Storage actually recovered

All byte figures are measured; GiB means 2^30 bytes. Windows free space varies
slightly while other applications run.

| Location | Before | After | Result |
| --- | ---: | ---: | --- |
| Ubuntu custom checkout and ignored dependencies | 16,703,131,648 | 240,676,864 | Git ignored-only cleanup; tracked patched checkout retained |
| Native output on D: | 1,816,863,503 | 77,776,440 | Ninja cleaned 8,137 files; generated directory errors left small metadata |
| Ubuntu VHDX on C: | 32,020,365,312 | 16,623,075,328 | 15,397,289,984 bytes / 14.34 GiB reclaimed on the host |
| C: free around successful compaction | 12,537,933,824 | 27,958,423,552 | Actual Windows free-space increase, independently observed |
| D: free at task start / final cleanup | 36,458,975,232 | 47,805,886,464 | Net increase 10.57 GiB after preserving the archive and fresh APK |

Flutter clean removed the original project build cache (about 7.39 GiB).
After building and saving the fresh APK, Flutter clean ran again successfully;
both build/ and .dart_tool/ are absent. D:/flutter and shared SDK/toolchain caches
were preserved. WSL's final remaining files include pre-existing unrelated
environments and a shared vpython cache; those were not treated as disposable
project output.

Linux fstrim completed before compaction. Its advertised trimmed range is not
counted as recovered storage. The first elevated Optimize-VHD attempt failed
with sharing violation 0x80070020: terminating Ubuntu left the WSL VM holding the
disk. After all distributions were confirmed stopped, wsl --shutdown released
it, an exclusive-open check passed, and elevated Optimize-VHD completed. The
helper and before/after result are stored beside the private archive. This uses
Microsoft's documented offline/read-only prerequisite:
https://learn.microsoft.com/en-us/powershell/module/hyper-v/optimize-vhd

## Verified official APK

Artifact: artifacts/android-stable-hcpp-off/BakaMusic-0.5.6+5006-official-hcpp-disabled-20261129-arm64-v8a-release.apk

- Size: 25,998,173 bytes.
- APK SHA256: 4fd7b4a58cecf4b7c8fb4346ab9b2952d53abcbbb260c909b513aa46b5b04f30
- Packaged libflutter.so SHA256: f84eed4d7f44fd61f23228c6c65ee69ca23e882e83233f9537978595a85794dd
- Exactly one packaged EnableHcpp metadata entry was found and asserted false.
- All five native libraries belong to arm64-v8a; ZIP CRC check passed.
- Gradle's merged engine equals the pinned official release JAR byte for byte;
  the APK engine equals Gradle's stripped native output. Comparing the APK
  directly to the unstripped JAR is inappropriate because Gradle removes debug
  symbols. Official engine revision: 4d35714800b9266b6693a58e1225ecd7e9e45ed7.
- Built with the shared D:/flutter stable 3.50.1 SDK. This cleanup task did not
  install the APK: the currently connected ADB device differs from the experiment
  device. Build verification is not new device or long-duration playback proof.

Validation: pub get --enforce-lockfile and release APK build passed (141.4 s),
using --target-platform android-arm64 --split-per-abi --no-pub. The 31 mobile CI
script tests passed; release PowerShell syntax, manifest/source policy checks
and git diff --check passed. External Claude review was not invoked.

## Remaining cleanup limits

The tool policy rejected recursive deletion twice, including a narrowed attempt.
No alternate shell or deletion implementation was used to bypass those rejects.
Safer standard Flutter, Git and Ninja clean operations reclaimed the large
outputs above. Remaining experiment-related storage is explicitly not reported
as deleted:

- C: nine diagnostic directories in the user temp folder: 380,657,176 bytes
  (363 MiB). The private task inventory records their exact paths and sizes.
- D: raw engine artifacts (159,991,685 bytes), redundant uncompressed archive
  staging (250,603,163 bytes), and native build metadata (77,776,440 bytes):
  465.7 MiB combined.
- Ubuntu: the tracked patched checkout (240,676,864 bytes, about 230 MiB).

Ninja returned exit 1 for two generated-directory removals despite removing
8,137 files. This is a partial native clean, not an entirely removed output
tree. The primary C: space problem was resolved by actual VHDX compaction; the
remaining small directories are retained with the above limitations.

## Follow-up: manual deletion staging

At the user's request, the remaining directories above and the small Python
engine cache were subsequently moved into C:/HCPP-DELETE-ME-20261129,
D:/HCPP-DELETE-ME-20261129 and Ubuntu's /home/zako/HCPP-DELETE-ME-20261129.
The original paths are now absent. Contents were verified after the moves;
deletion and its space recovery are left to the user. See the sibling archived
stage-hcpp-cleanup-for-manual-delete task report for the inventory and results.
