# Android / iOS 版本构建

## 2026-10-30: Direct GitHub Release package storage

This section supersedes the older mandatory Actions Artifact handoff below.
Installer packages now bypass Actions Artifact storage quotas. No external
storage account or additional upload secret is required; draft creation and
package uploads use the repository GITHUB_TOKEN with contents: write only on
jobs that need it. The version-check job remains read-only.

The combined workflow creates an unpublished `ci-mobile-RUN_ID` Release targeting
the exact source SHA. Android and iOS verify their exact expected package sets
and SHA-256 checksums before uploading to that draft. Platform checksum files
have distinct names (`android-SHA256SUMS`, `ios-SHA256SUMS`), preventing concurrent
uploads from overwriting each other. Small allowlisted `android-build.json` and
`ios-build.json` receipts record version, source SHA, workflow run/attempt and
Android signing status. They contain no signing material or device identifiers.

After BOTH platform jobs succeed, the final job downloads this run's packages,
validates receipt identities and every package checksum again, and publishes the
normal versioned Release. Final assets are the two APKs, unsigned IPA, combined
`SHA256SUMS` and the two build receipts. The final upload does not use Actions
artifacts. After successful publication the temporary draft is deleted. Existing
version/tag/source-commit protections and prerelease detection remain in effect.

A failed-jobs rerun can reuse a successful platform from an earlier attempt of
the SAME workflow run and source SHA. Receipts from another run, SHA, version or
future attempt are rejected. A failed platform/upload prevents final publication.
Standalone and single-platform manual builds leave their installer downloads in
the run-specific draft, visible to repository collaborators; they do not publish
an incomplete mobile Release. Failed/cancelled runs retain drafts for inspection;
maintainers may delete these unpublished drafts after collecting needed packages.

Private Android symbols and iOS build diagnostics remain optional Actions
artifacts for 14 days. Their upload steps use continue-on-error, so quota failure
produces a warning and diagnostics may be unavailable, but installer delivery
continues. Private diagnostics are never attached to public Releases.

Local verification: `test_mobile_ci.py` (27 tests), all `test_ios_*.py` (82 tests),
and actionlint 1.7.7 pass. New handoff tests simulate upload/download, checksum
corruption, missing platforms, wrong source/run/version, future attempts,
successful-platform reuse after a failed-jobs rerun, draft creation races and
private-file exclusion. This is host evidence; the new remote handoff still
requires remote execution. Commit 34a5941 was pushed and combined run
[41080458991](https://github.com/Zencok/BakaMusicFlutter/actions/runs/41080458991)
was dispatched, but GitHub blocked the version job before any runner steps:
recent account payments failed or the spending limit needs to be increased.
Resolve the account Billing & plans block before retrying; no new package upload
has been verified. Rerunning the original 41013267313 alone uses its old
workflow revision and cannot activate these changes. Its hosted runner files
are not recoverable after the job ends, so installer packages must be rebuilt.

## Earlier CI implementation notes

入口为 `.github/workflows/mobile-release.yml`，Android 和 iOS 子工作流也支持独立手动运行。

- 推送到 `main` 且 `pubspec.yaml` 的 `version` 相对 push 前实际变化时，自动构建两个平台。只修改依赖而不改版本会跳过构建。
- 推送 `v*` 标签时必须匹配 pubspec，例如 `version: 0.3.0+1` 对应 `v0.3.0` 或 `v0.3.0+1`；不匹配会报错。
- Actions → Android and iOS release → Run workflow 可选择 all / android / ios。Intel iOS simulator Rust 切片默认关闭。
- 双平台全部成功后自动发布 GitHub Release；单平台手动构建仅上传 Actions artifacts。main 版本变更或手动运行使用 `v完整版本` 标签（含 build number），标签触发使用原标签；不自动递增版本。同一版本应保持相同源码提交，重跑可更新附件；已指向其他提交的标签会拒绝发布。避免为同一版本混用含/不含 build number 的标签。

```powershell
gh workflow run mobile-release.yml --ref main -f platform=all
# 发布版本时先修改并提交 pubspec.yaml，再创建与之匹配的标签，例如：
git tag v0.3.0+1
git push origin v0.3.0+1
```

## 产物和签名

Release 附件固定为下列文件，`VERSION` 包含 build number（例如 `0.3.5+2`）：

```text
BakaMusic-VERSION-arm64-v8a-release.apk
BakaMusic-VERSION-armeabi-v7a-release.apk
BakaMusic-VERSION-unsigned.ipa
SHA256SUMS
```

没有 AAB、通用 APK 或其他架构包。发布前校验两端原始 SHA256SUMS，严格检查三包齐全、无重复和多余文件，再合并为同目录校验清单。新 Release 先创建 draft，附件全部上传成功后公开；预发布版本（例如 beta）标记 prerelease。发布 job 单独获得 `contents: write`，构建 job 继续只读；使用内置 GITHUB_TOKEN，无需额外发布 Secret。仓库/组织须允许工作流写入 Releases。

Actions artifacts 保留 14 天：Android 包 artifact 只有两 APK 和 SHA256SUMS；iOS 包 artifact 只有 IPA 和 SHA256SUMS。Android 构建清单与符号放入 android-symbols，iOS 清单/自签说明与日志放入 ios-build-diagnostics；这些开发资料不作为 Release 附件。下载 artifact 后解压，在含包的目录校验 SHA256SUMS。iOS 按 [自签说明](IOS_SELF_SIGNING.md) 由用户签名安装。

Android 本地归档为 `artifacts/release/VERSION-TIMESTAMP/`，`packages/` 下包含规范命名的两个 APK 和 SHA256SUMS，其余目录保留符号和构建清单。iOS 本地封装仍在 `build/ios-unsigned/`，CI 按上述规则筛选上传。发布任务临时目录为 `artifacts/publish/input/{android,ios}/` 与扁平的 `artifacts/publish/assets/`。

Android 仓库 Secrets 可选配置以下四项，必须全部提供或全部留空：

| Secret | 内容 |
| --- | --- |
| BAKA_ANDROID_KEYSTORE_BASE64 | release keystore 的 Base64 |
| BAKA_ANDROID_STORE_PASSWORD | keystore 密码 |
| BAKA_ANDROID_KEY_ALIAS | 签名别名 |
| BAKA_ANDROID_KEY_PASSWORD | 别名密码 |

未配置时明确输出 unsigned 包，不能直接安装。部分配置会失败，不降级。密钥仅解码到 runner 临时目录，结束时删除，不上传、不缓存。iOS 无需 Apple 账号或签名 Secrets。

2026-10-19：已按用户要求，将本机 `android/key.properties` 当前引用的项目签名同步到 `Zencok/BakaMusicFlutter` 上述四项 Actions Secrets。同步前通过 keystore/私钥密码验证及签名验签，之后确认四项仓库 Secret 均存在。证书 SHA256 为 `14:93:18:E7:14:89:E6:B6:E2:77:AC:FE:F5:59:15:27:13:B1:84:26:1F:B2:2E:B3:45:85:5E:13:7D:44:DC:87`。密码和 keystore 内容通过进程标准输入提交，不进入命令行、日志或 Git。按用户资源要求未触发构建，云端签名产物仍待下次构建验证；此前 unsigned 产物保持原样。

## 缓存与失效

| 层 | 隔离及失效条件 |
| --- | --- |
| Flutter SDK | 系统、架构、平台、完整 Flutter revision；恢复后核对 HEAD |
| Pub 下载 | 系统、架构、Flutter revision、pubspec.lock；允许恢复同 SDK 旧下载缓存，始终 enforce-lockfile |
| Cargo 下载及编译 | 系统、架构、Rust 实际版本、NDK/Apple SDK/clang、Cargo 清单和 lock；iOS 另隔离 Intel simulator 选项 |
| Android 原生库 | 完整受 Git 跟踪的 Rust 源码（含 vendor/JS）、构建脚本/工作流、工具链身份；仅精确命中，复用前验证双 ABI ELF 和 SHA256 |
| Gradle | 官方 setup-gradle 缓存；关闭配置缓存，排除本地 properties/init.d |
| CocoaPods / SwiftPM | 系统、架构、Apple 工具链、依赖锁；只缓存下载目录 |

Cargo 编译路径每次运行保存独立快照，恢复最近兼容快照，后续 App 构建失败时也保存编译进度。Android 新增精确原生库缓存：只改 Flutter 界面或应用版本时，可复用相同 Rust 输入的两份 `libbaka_ffi.so`，跳过 Cargo 及大体积 target 缓存的恢复/保存；Rust 输入、构建方式或工具链变化时重新编译。缓存携带源码/工具链身份和双 ABI 文件校验和，缺失、损坏、架构不符或身份不符均回退重编译；`-Clean` 强制重编译。首次未命中需先构建并填充缓存。每次仍执行 Flutter/Gradle 构建、签名、压缩及平台审计。不缓存最终 APK、IPA、Pods 集成工程或 DerivedData。

2026-10-21 排查基线：GitHub Actions `39450970084` 的 Android job 约 20 分 51 秒，其中双 ABI Rust 冷编译 9 分 43 秒（Cargo 缓存未命中），Gradle assembleRelease 356.4 秒。新增缓存仅优化相同原生输入的后续构建；未测得优化后 CI 时长，不把冷构建与暖缓存构建直接当作同条件提速比例。`build-release.ps1` 输出各命令实际耗时，并将 Cargo `--timings` 报告保存在 Android 调试 artifact 中。保留 fat LTO、codegen-units、R8、混淆和双 ABI 发布配置。

同日 `0.4.1+4` 的 Actions `39522787885`：Android job 13 分 39 秒，Cargo 命中已有依赖/target 快照后仍重编译 3 分 01 秒，Gradle assembleRelease 361.7 秒；iOS job 7 分 54 秒。这是新增精确原生库缓存之前的暖缓存基线，不是本次优化后的实测结果。

Android 在 GitHub 托管 runner 上先清理不用的 .NET/Haskell/CodeQL、系统镜像及 Docker 镜像，并要求至少 25 GiB 可用空间，避免双 ABI 编译、Gradle 合并和缓存压缩争用磁盘。该清理仅在临时托管 runner 执行。

缓存有仓库容量和 GitHub 淘汰限制，miss 属于正常情况；删除对应缓存即可强制冷构建。首次运行填充缓存，第二次相同工具链运行检查恢复日志。命中缓存不代表已通过签名或设备验证。

## 本地验证

```powershell
python -m unittest discover -s scripts -p 'test_mobile_ci.py' -v
python -m unittest discover -s scripts -p 'test_ios_*.py' -q
actionlint -shellcheck=
```

Windows 使用共享 `D:\flutter`；云端使用核对 revision 的固定 SDK。Android/Linux 由 build-release.ps1 明确配置 NDK Rust linker，不依赖被忽略的本机 Cargo 配置。

## Android 发布架构（2026-10-30）

GitHub Actions 仅构建 ARM32（`armeabi-v7a`）与 ARM64（`arm64-v8a`）拆分 APK；不再提供 x86/x86_64。Rust 目标、NDK 编译器、原生库缓存及 ELF32/ELF64 校验、Flutter 打包和 Release 附件白名单同步使用这两个 ARM ABI。x86_64 仅保留显式本地模拟器开发入口。

本次本地验证：`python -m unittest discover -s scripts -p test_mobile_ci.py -q`（21 项通过）；工作流 YAML 解析、发布 PowerShell 语法检查通过；Rust 1.99.0 / NDK 29.0.14206865 下 `cargo +1.99.0 check --manifest-path rust/Cargo.toml -p baka-ffi --locked --target armv7-linux-androideabi` 通过（含重新生成的 QuickJS 绑定）。未触发远端 Actions，未执行完整 APK 打包或 ARM32 设备运行验证。
