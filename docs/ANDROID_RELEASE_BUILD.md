# Android 正式版构建指南

## 启动 JNI 回归（2026-10-19）

P0：已安装的 0.3.0 正式包可复现持续停在原生 logo 页。设备日志报告
`SharedPreferencesApiRegistrar.getAll` 的 `NoSuchMethodError`。R8 mapping
显示 registrar 和方法名仍在，但参数类型 `kotlin.coroutines.Continuation`
被重命名；Dart JNI 绑定按原始 JVM descriptor 查找，无法匹配。
`jni 1.1.0/lib/src/kotlin.dart` 另外按名称查找 `CoroutineSingletons`、
`IntrinsicsKt`、`Result` / `Result$Failure` 和 `Unit`；其 consumer rules
只保留自己的 Java 包，未覆盖这些 Kotlin 运行时契约。

本次在应用 ProGuard 规则中保留两种 preferences registrar 的 descriptor
类型及上述 Kotlin 桥接类型、字段和方法，继续启用 R8 和资源裁剪。
同时将日志、文件入口、语言/品牌恢复、系统栏等首帧前准备纳入 `main()`
现有异常处理，失败时展示错误页，避免未捕获异常将原生启动画面永久留住。
本次不更改设置格式、不清理用户数据，也不通过默认设置覆盖读取失败的偏好。

连接单台 adb 设备，安装带启动追踪的 **release** APK 后运行：

```powershell
flutter build apk --release --target-platform android-arm64 --split-per-abi --dart-define=BAKA_STARTUP_TRACE=true
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
./scripts/test-android-startup.ps1 -Attempts 10
flutter test --no-pub test/startup_failure_test.dart test/startup_tasks_test.dart test/app_startup_logo_test.dart
```

脚本每轮 force-stop 后冷启动，只读取本轮进程日志，以 `appRunApp` 为成功
条件，并拒绝启动错误/未捕获异常。该时间从 Dart `main()` 开始计算，
不是原生进程启动或首帧上屏耗时。脚本不替代页面截图和实际交互检查；
不要用 debug 构建证明 release 的混淆契约正确。

本次验证：Windows 共享 Flutter 3.47.7 SDK，保留现有 Rust Android 库；
Android 17 / API 37、型号 2512BPNDAC 实机，保留数据覆盖安装正式签名、
R8 裁剪的 arm64 APK。连续 10 次冷启动完成，`appRunApp` 为 332–420 ms；
另检查截图和 UI hierarchy，确认进入在线首页、显示原有队列/壁纸，
不是仅通过 Activity 启动或仍留在 logo 页。首帧前偏好读取异常回归、
启动任务/图标测试合计 12 项通过；工作区启动及蓝牙歌词相关测试 7 项通过。
修改 Dart 文件的静态分析通过。此证据限定本次连接设备与已保存启动偏好，
不表示所有设备/全新安装路径均已实机验证。设备日志、截图、SDK 本地配置
和 APK 留在忽略的构建/诊断目录，不提交。

## 已启用的发布优化

正式版构建链同时处理 Flutter、Android 和 Rust 三层：

| 层级 | 发布配置 |
| --- | --- |
| Dart / Flutter | AOT、图标树摇、`--obfuscate`、`--split-debug-info` |
| Android | R8 代码裁剪/优化/混淆、资源裁剪、优化版 ProGuard 默认规则 |
| APK 压缩 | SO/DEX 使用压缩打包；release APK 全条目 DEFLATE level 9，保留必要 STORE 例外 |
| Rust | `opt-level=3`、fat LTO、单 codegen unit、`panic=abort`、关闭增量编译 |
| Native | 仅交付 `arm64-v8a` 与 `x86_64`，APK 按 ABI 拆分，保留独立符号文件 |
| 构建 | Gradle 并行执行、构建缓存、文件系统监听 |
| 归档 | AAB/APK、Dart/R8/Rust/native 符号、构建清单、SHA-256 校验清单 |

`armeabi-v7a` 和 `x86` 不在发布 ABI 中，因为应用依赖的 `libbaka_ffi.so` 只构建
64 位版本。构建脚本会同时生成两个完整 ABI 的 Rust 库，避免产物声明了某个 ABI、
运行时却缺少 Rust FFI 的情况。

## 全包压缩

`android/app/build.gradle.kts` 在 `packageRelease` 末尾执行全包重压缩，覆盖
SO、DEX、PNG/WebP 等图片、字体、Flutter assets、XML 和普通资源，而不仅是原生库。
裸 `flutter build apk --release`、arm64 批处理和正式发布脚本都经过同一流程。
压缩发生在 Flutter 复制成品、发布脚本归档及计算 SHA-256 之前。

以下条目有意保留 STORE：`resources.arsc`（Android 11+ 安装要求），
`assets/dexopt/baseline.prof` 和 `baseline.profm`（ART profile 直接读取），以及目录条目。
签名元数据由签名器生成，不强制重压缩。已压缩图片再压缩的收益通常很小。

流程：DEFLATE 9 → zipalign 4 字节对齐 → 使用原 release key 重新签名
（v1/v2/v3/v4）→ 签名/对齐/条目压缩方式校验 → 替换成品。
凭据缺失时保留未签名状态；此类包仅用于检查，不是可安装发布包。
SO 安装时解压，安装后存储占用可能增加。AAB 不经过 APK 重压缩流程。

独立检查 ZIP 完整性和压缩覆盖：

```powershell
python scripts/check-apk-compression.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

## 配置发布签名

应用包名与 namespace 为 `cc.baka.music`，debug/release 共用本机正式签名。
本机已生成 RSA 4096 位密钥，别名 `baka`，证书 `CN=BakaMusic, O=BakaMusic, C=CN`，
有效期约 30 年。密钥位于 `signing/baka-release.jks`，密码在 `android/key.properties`，
公开证书位于 `signing/baka-release-certificate.pem`。这些文件均排除出 Git。
请将密钥及密码配置备份到独立的加密离线存储；不要重新生成密钥替代现有发布身份。
换包名后系统视为独立应用，旧包数据不会自动迁移。

其他开发机配置：

```powershell
Copy-Item android/key.properties.example android/key.properties
```

编辑 `android/key.properties`：

```properties
storeFile=../signing/baka-release.jks
storePassword=YOUR_STORE_PASSWORD
keyAlias=baka
keyPassword=YOUR_KEY_PASSWORD
```

`android/key.properties`、`*.jks` 和 `*.keystore` 已被 Git 忽略。Gradle 不再使用
debug key 签正式包；缺少发布凭据时只生成供本地检查的未签名产物。

CI 可直接设置以下变量：

- `BAKA_ANDROID_STORE_FILE`
- `BAKA_ANDROID_STORE_PASSWORD`
- `BAKA_ANDROID_KEY_ALIAS`
- `BAKA_ANDROID_KEY_PASSWORD`

`BAKA_ANDROID_STORE_FILE` 相对 `android/` 目录解析，也可以使用绝对路径。

## 一键构建

生成 AAB 与按 ABI 拆分的 APK：

```powershell
pwsh ./scripts/build-release.ps1
```

常用选项：

```powershell
# 只生成 Play / 应用商店 AAB
pwsh ./scripts/build-release.ps1 -Format AppBundle

# 只生成两个独立 APK
pwsh ./scripts/build-release.ps1 -Format Apk

# 全量清理后构建
pwsh ./scripts/build-release.ps1 -Clean

# 本地验证打包链，不执行 Flutter/Rust 测试且允许未签名
pwsh ./scripts/build-release.ps1 -Format Apk -SkipChecks -AllowUnsigned
```

默认流程依次执行：

1. 校验发布签名与 NDK；
2. `flutter analyze`、`flutter test`、`cargo test --workspace --locked`；
3. 使用与 Flutter 工程一致的 NDK 构建两种 ABI 的 Rust FFI；
4. 生成混淆 AAB 和拆分 APK；
5. 将包、符号、清单统一归档。

## 产物与符号

每次构建写入独立目录：

```text
artifacts/release/VERSION-TIMESTAMP/
├─ packages/                  # AAB / ABI APK
├─ dart-symbols/              # flutter symbolize 使用
├─ symbols/
│  ├─ r8/                     # mapping.txt、usage.txt、seeds.txt 等
│  └─ android-native/         # AGP 生成的 native symbols（含 Rust）
├─ SHA256SUMS
└─ build-manifest.json
```

这些符号必须和对应版本一起保留：

- Dart 堆栈：`flutter symbolize -i STACKTRACE -d dart-symbols/APP_SYMBOLS`
- Java/Kotlin 堆栈：使用同一次构建的 `symbols/r8/mapping.txt`
- Rust/native 堆栈：使用或上传 `symbols/android-native/native-debug-symbols.zip`

## 发布前检查

1. 更新 `pubspec.yaml` 中的 `version` 和 build number；
2. 确认 `build-manifest.json` 中 `signed = true`、`r8Minified = true`、`resourcesShrunk = true`；
3. 对 `packages/` 执行 `apksigner verify --verbose --print-certs`；
4. 在 arm64 真机和 x86_64 模拟器分别做启动、播放、后台通知、插件和歌词回归；
5. 保留该版本的 `SHA256SUMS` 及全部符号目录。

## 兼容性说明

2026-10-08：`package_info_plus` 升级到 10.2.2（平台接口 4.1.0），启用
`android.builtInKotlin=true`。`settings.gradle.kts` 保留 Kotlin 2.4.0 的
`apply false` 声明以固定编译工具链版本，避免 AGP 默认 2.2.10 低于本机 Flutter
要求的 2.2.20；它不向应用或插件应用 KGP。`android.newDsl=false` 仍保留，
新 AGP DSL 的全量迁移不属于此修复。原 R8、资源裁剪和签名配置不变。

官方更新记录：https://pub.dev/packages/package_info_plus/changelog
Flutter 迁移说明：https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers

验证：Flutter 3.47.2 / Dart 3.13.2 / AGP 9.1.0 的普通 x64 debug APK4038
构建成功，完整构建日志未出现 KGP 兼容警告；关于页、版本解锁和本地入口 22 项
主机测试通过，相关 Dart 分析无问题。日志位于忽略目录
`artifacts/local-p0-runtime/kgp-*`。本次未验证 release/R8 或 Apple 构建。
