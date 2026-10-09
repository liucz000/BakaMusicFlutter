# BakaMusicFlutter 多平台构建指南

本文说明如何构建 BakaMusicFlutter 的 debug/release 包，以及当前各平台、各 CPU 架构的实际支持情况。命令默认在仓库根目录执行。

## 1. 当前支持矩阵

| 平台 | 架构 | 当前状态 | 可交付产物 |
| --- | --- | --- | --- |
| Android | ARM64 (`arm64-v8a`) | 已接通并验证 | APK、AAB |
| Android | x86_64 (`x86_64`) | 已接通并验证，主要用于模拟器 | APK、AAB |
| Android | ARMv7 (`armeabi-v7a`) | 不支持，缺少 Rust FFI `.so` | 无 |
| Android | x86 (`x86`) | 不支持，缺少 Rust FFI `.so` | 无 |
| Windows | x64 | Rust FFI 可编译，但仓库未提交 `windows/` 工程 | 需完成平台接入后才能生成 EXE 目录 |
| Windows | ARM64 | 未接入 | 无 |
| iOS | ARM64 / Simulator | 工程及 Rust XCFramework/pod 构建接线已实现，Apple 编译/运行待验证 | 无 Apple 产物；见 [iOS 接入说明](IOS_BUILD.md) |
| macOS | ARM64 / x64 | 未接入 | 无 |
| Linux | x64 / ARM64 | 未接入 | 无 |
| Web | JavaScript / WebAssembly | 不适用 | 无；项目依赖 `dart:ffi`、`dart:io` 和本机动态库 |

这里的“未接入”不是 Flutter SDK 不支持该平台，而是本项目尚缺对应 Flutter 平台工程、Rust 动态库构建/打包流程，Dart FFI 已统一为平台加载器（iOS 进程符号、Android/Linux `.so`、macOS `.dylib`、Windows `.dll`），但这不代表静态链接和平台运行已经验证。不要只运行 `flutter create --platforms=... .` 后就把该平台视为可用。

## 2. 通用环境准备

### 2.1 必需工具

- Flutter stable，当前项目使用 Flutter `3.47.2`、Dart `3.13.2`
- Rust `1.93.1`，由 `rust/rust-toolchain.toml` 固定
- Git
- Android 构建还需要 Android SDK Platform 37（permission_handler_android 14 要求）、Platform Tools、Build Tools、JDK 17 和 NDK；compileSdk/targetSdk 均为 37，minSdk 继续跟随当前 Flutter SDK
- Windows 构建还需要 Visual Studio 2022 的“使用 C++ 的桌面开发”工作负载和 Windows SDK

先检查环境：

```powershell
flutter doctor -v
flutter --version
rustc -V
cargo -V
```

UI 依赖固定到已回归的 Git 提交（无需仓库外的本机目录）：

```yaml
flutter_miuix:
  git:
    url: https://github.com/ChuxinNeko/flutter_miuix
    ref: 3c6f64d7f49753ce58d16ea6f9149459962fe916
```

提交中的 `pubspec.lock` 同时锁定解析结果；首次获取需要 Git 和 GitHub 网络访问。CI/发布使用 `flutter pub get --enforce-lockfile`，避免悄然更新版本。`audio_service` 保持仓库内 `third_party/audio_service` 路径，随项目获取。

本地联调 UI 库时，可在根目录创建已忽略的 `pubspec_overrides.yaml`（仅影响本机，发布验证前移走该文件并重新获取依赖）：

```yaml
dependency_overrides:
  flutter_miuix:
    path: /absolute/path/to/flutter_miuix
```

升级 UI 依赖时显式更新完整 SHA 和锁文件，并执行静态分析、Flutter 测试及 Android 构建回归；不要将本机覆盖文件提交。

2026-10-09：同步 flutter_miuix 1.3.0（上述固定提交），保留现有组件和主题；新增 OS4 玻璃组件为可选能力，本次不切换页面外观。同步升级音频会话、网络图片缓存、权限及可解析的传递依赖；Flutter SDK 与本地播放器插件来源不变，Android compileSdk/targetSdk 升至 37。剩余版本限制由固定 UI 库、文件选择器和 Flutter SDK 约束决定，不使用 dependency_overrides 强行升级。

获取依赖并做基础检查：

```powershell
flutter pub get --enforce-lockfile
flutter analyze
flutter test
cargo test --manifest-path rust/Cargo.toml --workspace
```

## 3. 构建模式的区别

| 模式 | 用途 | Flutter 命令参数 | 特点 |
| --- | --- | --- | --- |
| Debug | 日常开发、断点、热重载 | `--debug` | 体积大、性能较低，可连接调试器 |
| Profile | 真机性能分析 | `--profile` | 接近 release 性能，保留性能分析能力 |
| Release | 分发、性能/体积验收 | `--release` | AOT、优化、去除调试能力 |

当前 Android 脚本无论最终 Flutter 包是哪种模式，都会以 Cargo `--release` 编译 Rust FFI。这样可以避免 QuickJS 等原生依赖在 debug 编译下过慢；Flutter 层仍然遵循所选模式。

## 4. Android

只需构建 ARM64 APK 时，可直接运行一键脚本（默认 release）：

```powershell
./scripts/build-arm64-v8a.bat
```

也可指定模式和 NDK 路径：

```powershell
./scripts/build-arm64-v8a.bat debug
./scripts/build-arm64-v8a.bat release "D:/Android/SDK/ndk/29.0.14206865"
```

### 4.1 安装 Rust Android targets

```powershell
rustup target add aarch64-linux-android x86_64-linux-android --toolchain 1.93.1
```

项目脚本默认使用：

```text
D:/Android/SDK/ndk/29.0.14206865
```

若 NDK 在其他位置，将实际路径传给 PowerShell 脚本：

```powershell
./scripts/build-plugin-android.ps1 -Ndk "C:/Users/<你>/AppData/Local/Android/Sdk/ndk/29.0.14206865"
```

该脚本会构建并复制：

```text
rust/target/aarch64-linux-android/release/libbaka_ffi.so
  -> android/app/src/main/jniLibs/arm64-v8a/libbaka_ffi.so

rust/target/x86_64-linux-android/release/libbaka_ffi.so
  -> android/app/src/main/jniLibs/x86_64/libbaka_ffi.so
```

每次 Rust 代码变化后，都必须先重新运行该脚本，再构建 Flutter 包。只修改 Dart/UI 时可复用现有 `.so`。

### 4.2 Debug APK

构建包含两个已支持 ABI 的通用 APK：

```powershell
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build apk --debug --target-platform android-arm64,android-x64
```

产物：

```text
build/app/outputs/flutter-apk/app-debug.apk
```

安装到已连接设备：

```powershell
adb devices
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

开发时也可直接运行：

```powershell
flutter run --debug -d <设备 ID>
```

### 4.3 Profile APK

```powershell
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build apk --profile --target-platform android-arm64,android-x64
```

产物通常位于：

```text
build/app/outputs/flutter-apk/app-profile.apk
```

### 4.4 Release 通用 APK

```powershell
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build apk --release --target-platform android-arm64,android-x64
```

产物：

```text
build/app/outputs/flutter-apk/app-release.apk
```

通用 APK 同时携带 ARM64 和 x86_64 原生库，方便统一分发，但文件更大。

### 4.5 Release 分架构 APK

```powershell
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64
```

产物：

```text
build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
build/app/outputs/flutter-apk/app-x86_64-release.apk
```

- 真机通常安装 `app-arm64-v8a-release.apk`
- x86_64 Android 模拟器安装 `app-x86_64-release.apk`
- 不要加入 `android-arm`，项目当前没有 `armeabi-v7a/libbaka_ffi.so`

### 4.6 Release AAB（Google Play）

```powershell
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build appbundle --release --target-platform android-arm64,android-x64
```

产物：

```text
build/app/outputs/bundle/release/app-release.aab
```

AAB 由应用商店按设备拆分，不需要也不支持 `--split-per-abi`。

### 4.7 正式签名

仓库当前的 `android/app/build.gradle.kts` 明确让 release 使用 debug 签名，只适合本地测试，不能作为正式商店发布配置。正式发布前应创建自己的 keystore，将密码放入不提交 Git 的属性文件或环境变量，并在 Gradle 中增加 release `signingConfig`。

生成 keystore 的示例：

```powershell
keytool -genkeypair -v -keystore "$env:USERPROFILE/baka-upload-keystore.jks" -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

切换正式签名后，用以下命令核验 APK：

```powershell
apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
```

版本号来自 `pubspec.yaml`：

```yaml
version: 0.1.0+1
```

也可以在构建时覆盖：

```powershell
flutter build apk --release --build-name 0.1.1 --build-number 2 --target-platform android-arm64,android-x64
```

## 5. Windows x64（当前为接入说明）

仓库目前没有 `windows/` 目录，因此下面不是现成的发布流程。只有在决定正式接入 Windows 后才执行平台生成，以免一次性产生大量未审核文件：

```powershell
flutter config --enable-windows-desktop
flutter create --platforms=windows .
```

构建 Rust x64 DLL：

```powershell
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --target x86_64-pc-windows-msvc
Copy-Item rust/target/x86_64-pc-windows-msvc/debug/baka_ffi.dll baka_ffi.dll -Force
```

当前 Dart 代码从进程工作目录打开 `baka_ffi.dll`。开发运行前，仓库根目录需要有该 DLL；可靠的正式接入还应把 DLL 作为 CMake 构建产物依赖自动复制到 Runner 输出目录。

Debug 运行/构建命令：

```powershell
flutter run -d windows --debug
flutter build windows --debug
```

Release DLL 与 Flutter 构建：

```powershell
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --release --target x86_64-pc-windows-msvc
flutter build windows --release
Copy-Item rust/target/x86_64-pc-windows-msvc/release/baka_ffi.dll build/windows/x64/runner/Release/baka_ffi.dll -Force
```

Release 输出目录：

```text
build/windows/x64/runner/Release/
```

Windows 交付时必须分发整个 `Release` 目录，不能只复制 `.exe`。在宣称 Windows 支持前，还需验证所有 Flutter 插件的平台实现、文件选择/备份行为、音频后台能力和安装打包（MSIX/Inno Setup 等）。

Windows ARM64 当前没有 Rust target、Flutter Runner 配置或 CI 验证，不能按 x64 命令直接交叉发布。

## 6. iOS、macOS、Linux 与 Web

这些平台均未完成可运行包的发布验收，当前边界包括：

- iOS 已有 Flutter/Xcode 工程及 `scripts/build-ios.sh`：Release 双 target staticlib、XCFramework、本地 pod 和活动 ABI 门禁；Apple 实际编译/运行待验证。见 [iOS 接入说明](IOS_BUILD.md)
- macOS、Linux、Web 尚无平台工程；对应产物打包和平台行为仍待接入
- FFI 已统一使用 `lib/rust/native_library.dart`；iOS 进程符号通过本地 pod 定向保留，设备 Release 检查 nm 和 dyld exports。脚本和 host 产物不代表 Apple 链接通过；IPA 打包与完整产物审计仍待后续阶段
- 部分业务代码存在 Android 专用分支，需要逐平台验证或实现
- Web 无法直接加载当前 C ABI 动态库；需要单独设计 Wasm 边界，并替换 `dart:io` 等本机 API

新增原生平台时，至少应按以下顺序完成：生成平台工程、添加 Rust target、实现对应动态库名称/加载方式、把原生库接入平台构建系统、审计 Flutter 插件兼容性、补齐平台行为、在真实设备和 release 模式验收。仅生成平台目录不等于移植完成。

## 7. 清理与排错

完整清理后重建：

```powershell
flutter clean
cargo clean --manifest-path rust/Cargo.toml
flutter pub get
./scripts/build-plugin-android.ps1 -Ndk "<NDK 路径>"
flutter build apk --debug --target-platform android-arm64,android-x64
```

常见错误：

- `NDK toolchain missing`：传入正确的 NDK 根目录，并确认其中存在 `toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-ar.exe`
- `target may not be installed`：执行第 4.1 节的 `rustup target add`
- `Failed to load dynamic library 'libbaka_ffi.so'`：目标 ABI 的 `.so` 未构建、未复制或 APK 未包含它
- `Failed to load dynamic library 'baka_ffi.dll'`：Windows DLL 不在进程可搜索目录，或 DLL 架构与应用不一致
- `No pubspec.yaml file found`：命令没有在仓库根目录执行
- `flutter_miuix` Git 获取失败：检查 Git/GitHub 网络访问；保留固定 SHA，恢复网络后重试 `flutter pub get --enforce-lockfile`。如使用本机覆盖，检查 `pubspec_overrides.yaml` 路径并在发布验证前移走该文件
- release 能构建但不能上架：当前仍是 debug 签名，先完成第 4.7 节的正式签名配置

检查 APK 实际包含的 ABI：

```powershell
apkanalyzer files list build/app/outputs/flutter-apk/app-release.apk | Select-String "libbaka_ffi.so"
```

预期能看到：

```text
lib/arm64-v8a/libbaka_ffi.so
lib/x86_64/libbaka_ffi.so
```
