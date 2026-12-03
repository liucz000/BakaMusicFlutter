<div align="center">

<img src="assets/branding/logo.png" alt="BakaMusic 标志" width="112" />

# BakaMusic

在线发现页支持插件每日推荐。QQ 插件 1.3.0 通过 LyraMesh 原域名 `/connect` 或 `https://qm.xww.ccwu.cc/connect` 扫码获取用户 ID。平台请求、连接变量、条数与刷新边界由插件负责，客户端仅展示。详见[通用插件协议](docs/plugin-daily-recommendations.md)。

### 收藏音乐，也收藏属于自己的聆听方式。

新增 **实时 PV** 播放页样式：以动态文字画面呈现歌词，保留逐字时间轴，进入播放器时横屏，退出后解除限制。在播放页外观中选择；[移植范围与歌词方案](docs/REALTIME_PV.md)。

以 Flutter 构建界面，以 Rust 驱动核心。
让本地收藏、流动歌词与可选的插件音乐发现，在同一款播放器中相遇。

[English](README.md) · **简体中文**

[下载发布版本](https://github.com/Zencok/BakaMusicFlutter/releases) ·
[反馈问题](https://github.com/Zencok/BakaMusicFlutter/issues) ·
[从源码构建](#从源码构建) · [许可说明](#许可说明)

![Flutter](https://img.shields.io/badge/Flutter-3.47.7-02569B?logo=flutter&logoColor=white)
![Rust](https://img.shields.io/badge/Rust-1.100.0-000000?logo=rust&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)
![License](https://img.shields.io/badge/license-source--available-6B7280)

</div>

---

BakaMusic 将 Flutter 聆听界面与 Rust 原生核心结合，用于音乐索引、插件执行、歌词处理和下载。
从设备中的音乐开始，整理自己的收藏，在逐字歌词与个性化外观中享受播放。

本项目采用**源码可见协议**：自有代码仅供查看与学习，并非按开源许可证发布。
第三方组件保留各自的许可证，详见[许可说明](#许可说明)。

## 目录

- [功能亮点](#功能亮点)
- [平台状态](#平台状态)
- [开始使用](#开始使用)
- [从源码构建](#从源码构建)
- [项目结构](#项目结构)
- [反馈与参与](#反馈与参与)
- [致谢](#致谢)
- [许可说明](#许可说明)

## 功能亮点

### 让音乐收藏井然有序

- 按歌曲、专辑、艺术家和文件夹浏览本地音乐，支持封面与 A–Z 字母定位。
- 在音乐库中管理喜欢、歌单、播放历史与聆听统计。
- 通过“我的歌单”右侧的管理图标调整顺序或批量删除歌单；长按歌单内任意歌曲进入多选并选中该歌曲，也可长按“歌曲列表”标题进入多选而不预选歌曲。点击卡片切换选中状态；分别左滑起点和终点，起点未选中时选中整段，已选中时取消整段。移除收藏条目不会删除原始音乐文件。
- Android 直接索引、播放原始本地文件，不将音频复制到应用存储；原文件和访问权限需要保持可用。
- 本地与在线工作区共用收藏详情和播放器，分别保存播放队列草稿。

### 跟随音乐展开的歌词

- 支持逐字高亮、翻译、音译以及对唱与背景人声布局，具体取决于歌词来源。
- 原生解析与解密覆盖受支持的歌词格式，包括 LRC、QRC、YRC，以及 TTML 兼容路径。
- 支持封面与歌词横向切换、横竖屏播放器；Android 可在授予悬浮窗权限后使用悬浮歌词。

### 按自己的喜好聆听

- 浅色与深色主题、自定义壁纸及应用内品牌图案。
- 在「设置 → 外观 → 显示布局」选择自动、标准或车载。车载布局在横屏时放大界面并集中侧栏导航；标准布局保留原有尺寸。
- 在「播放页外观 → 音乐可视化」选择或关闭动效：保留光点波浪，或使用 Android 随音乐变化的频谱、粒子、弦线、水波纹与封面频谱，并调整高度、不透明度或按需开启模糊。滑条在松手后应用，色彩柔和地跟随封面，封面频谱使用柔白高光。频谱样式需要音频权限，支持系统减少动画设置。
- 音质偏好、队列控制、睡眠定时和带系统媒体控制的后台播放。
- 在播放页中央或单曲菜单打开“音频效果”调节倍速；Android 还提供参数均衡器、耳机预设、空间与混响、压缩和响度平衡，支持 AutoEQ 文本与 JSON 预设导入导出。设备安装了系统均衡器时，可从同一面板打开。
- E-AC-3 优先使用系统解码；系统无法播放时，支持的 48 kHz 音源可回退到原生 PCM 解码，支持的 JOC 流可重建 7.1.4 声道输出。实际听音格式取决于设备和输出通路，原生回退时跳转播放位置可能需要更长时间。
- 数据备份与恢复，支持 WebDAV。

### 可选的在线音乐发现

在**设置 → 插件管理**导入兼容的音源插件，即可搜索歌曲，浏览插件提供的歌单、榜单和歌词，
并在音源支持时下载歌曲。Rust 插件宿主支持 MusicFree 风格插件和 LX 兼容适配，
JavaScript 用于保留插件执行契约。

下载设置中可选择嵌入原文、翻译和音译歌词，调整每句内的排列顺序，并选择是否保留原文或音译的逐字时间。设置用于之后新建的下载任务，独立保存的 LRC 文件保持原有输出；逐字高亮效果取决于播放应用。
首次使用下载功能时，默认按音译、原文、翻译的顺序嵌入歌词，开启原文和音译的逐字时间保留，关闭独立 LRC 文件保存。

音源可用性、搜索结果、音质与下载能力取决于插件及其上游服务，不同插件的兼容程度可能不同。
BakaMusic 不内置音乐曲库，也不授予第三方媒体的使用权。请仅导入可信插件，并使用有权访问的内容。

## 平台状态

| 平台 | 当前状态 |
| --- | --- |
| Android ARM64 | 主要目标平台，已具备原生集成与正式打包链路。 |
| Android ARMv7 | 已提供正式构建路径，设备验证覆盖较少。 |
| Android x86_64 | 可用于显式指定的本地开发与模拟器构建。 |
| iOS 15+ | 已包含 Xcode 工程、Rust XCFramework 集成与未签名 IPA 流水线；编译和打包检查曾通过，真机验收及 Android 功能对齐尚未完成。 |
| Windows、macOS、Linux | 仓库尚未包含完整桌面 Runner 或受支持的发布包。 |
| Web | 当前原生 FFI 与文件 I/O 架构不支持。 |

平台接入不代表已经验证所有文件提供者、音频格式或设备。实际安装包及其限制，请以对应版本的发布说明为准。

## 开始使用

在 [GitHub Releases](https://github.com/Zencok/BakaMusicFlutter/releases) 下载已有的发布包。
大多数 Android 手机请选择 `arm64-v8a` APK；兼容的 32 位设备才使用 `armeabi-v7a`。
若版本附有 `SHA256SUMS`，可据此核对下载文件。

1. 打开 BakaMusic。Android 首次安装默认进入本地音乐。
2. 通过本地音乐页的来源管理添加音乐目录，并按提示授予访问权限；请保留原始文件。
3. 浏览曲库并播放歌曲，打开播放器查看歌词和队列。

如需在线音乐，在**设置 → 关于**连续点击 BakaMusic 版本项五次并确认，再从**设置 → 工作区**卡片切换。
确认不会切换当前聆听会话；后续启动默认进入在线音乐，也可主动选择记住上次工作区。
使用在线音源前，需要导入兼容插件。

### iOS 安装

若发布版本提供未签名 IPA，需在自己的电脑上，使用自己的 Apple 账户及兼容签名工具签名后安装。
免费账户受 Apple 描述文件限制，需要定期续签。更新时请保持签名身份与 Bundle ID 一致，并提前备份数据。
未签名构建不是 App Store 发布版本，也不代表已完成真机测试。

## 从源码构建

以下命令说明项目的构建流程。构建、运行、修改或再分发项目自有代码，需按[源码可见协议](LICENSE)另行取得授权。
第三方代码的许可独立适用。

### 环境要求

| 工具 | 要求 |
| --- | --- |
| Flutter / Dart | Flutter **3.47.7**，内含 Dart **3.13.5**，与 CI 保持一致。 |
| Rust | **1.100.0**，由 [`rust/rust-toolchain.toml`](rust/rust-toolchain.toml) 固定。 |
| Android | JDK 17、Android SDK Platform 37、平台与构建工具，以及 Flutter 选择的 NDK。 |
| Android 正式构建脚本 | PowerShell 7、Python 3.11+。 |
| iOS | macOS、兼容的 Xcode 与 iOS SDK、CocoaPods、Python 3.11+、Rust；CI 选择 Xcode 26.3。 |

请保留仓库中的 Dart 和 Cargo 锁文件。修改过的音频插件和原生依赖已包含在 `third_party/` 与 `rust/vendor/`，
正常构建应用无需在相邻目录检出其他项目。

```sh
git clone https://github.com/Zencok/BakaMusicFlutter.git
cd BakaMusicFlutter
flutter doctor -v
flutter pub get --enforce-lockfile
```

### 在 Windows 开发 Android

先安装目标架构并编译 Rust 桥接库，再运行 Flutter。将 NDK 路径替换为实际安装位置：

```powershell
rustup target add aarch64-linux-android x86_64-linux-android --toolchain 1.100.0
pwsh ./scripts/build-plugin-android.ps1 -Ndk "C:/Android/Sdk/ndk/<version>"
flutter run -d <device-id>
```

原生脚本会编译优化后的 ARM64 和 x86_64 库，并复制到 Android `jniLibs` 目录。
Rust 代码变化后需要重新编译；Flutter 不会自动运行 Cargo。
普通构建请勿启用已归档的 `native-lyric-renderer` 特性，歌词渲染由 Flutter 负责。

### Android 正式构建

Android 构建使用固定版本的官方 Flutter stable 引擎，并显式关闭 HCPP。
默认渲染路径为 SurfaceView + Impeller Vulkan。

创建自己的签名密钥库，然后复制模板并填写签名配置：

```powershell
Copy-Item android/key.properties.example android/key.properties
rustup target add aarch64-linux-android armv7-linux-androideabi --toolchain 1.100.0
pwsh ./scripts/build-release.ps1 -Ndk "C:/Android/Sdk/ndk/<version>"
```

脚本会运行静态分析和测试、编译 Rust，并将 ARM64 与 ARMv7 APK、校验清单及单独保存的符号文件归档到
`artifacts/release/<version>-<timestamp>/`。签名密钥和本地属性文件不得提交到版本控制。

可通过 `-FlutterSdk` 或 `BAKA_FLUTTER_SDK` 指定 Flutter SDK；脚本也会读取已忽略的
`android/local.properties`，最后从 PATH 查找。CI 可通过 `BAKA_ANDROID_STORE_FILE`、
`BAKA_ANDROID_STORE_PASSWORD`、`BAKA_ANDROID_KEY_ALIAS` 与 `BAKA_ANDROID_KEY_PASSWORD` 提供签名配置。

### 在 macOS 构建 iOS

```sh
flutter pub get --enforce-lockfile
sh scripts/build-ios.sh
sh scripts/package-ios-unsigned.sh
```

构建会准备 Rust 真机与模拟器切片、生成 XCFramework、接入本地 CocoaPod，并编译未签名真机应用。
打包脚本会先审计应用再生成 IPA。可向 `build-ios.sh` 传入 `--plan` 查看计划，或传入
`--include-intel-simulator` 添加可选的 Intel 模拟器切片。签名与真机验证需单独完成。

### 检查与测试

```sh
flutter analyze
flutter test
```

请从 `rust/` 执行原生测试，让 Cargo 选择固定工具链：

```sh
cd rust
cargo test --workspace --locked
```

在仓库根目录运行构建与打包脚本测试：

```sh
python -m unittest discover -s scripts -p "test_*.py"
```

插件通过外部安装。仓库不再附带过时的平台脚本及其在线验收测试；主机测试不能替代目标设备验证。

## 项目结构

```text
lib/          Flutter 界面、导航、服务及 Dart FFI 桥接
rust/         原生库、插件宿主、歌词、加解密与下载逻辑
android/      Android 应用与平台集成
ios/          iOS 应用、CocoaPod 与原生集成
assets/       品牌与应用资源
shaders/      Flutter 视觉效果
test/         Flutter 回归测试与测试资源
scripts/      构建、打包、生成与验证工具
third_party/  修改过的依赖及保留的许可声明
```

Flutter 负责文字排版、绘制、布局和手势；Rust 负责原生数据处理、歌词时间线与数值计算。
目前丰富 AMLL 数据仍保留按需加载的 JavaScript 兼容解析器，尚未完成所有解析路径的原生迁移。

## 反馈与参与

欢迎通过 [Issues](https://github.com/Zencok/BakaMusicFlutter/issues) 提交问题、复现步骤、翻译建议和设计反馈。
请附应用版本、平台、操作步骤及预期结果；分享日志或截图前，请移除凭据、私人路径和个人媒体信息。

代码参与者需在修改或提交自有代码前取得维护者授权，并在发起 Pull Request 前约定贡献与分发条款。
能够查看源码不等于已经取得相应许可。已获授权的改动请保持主题集中，并附上相关验证结果。

## 致谢

感谢 Flutter、Rust 社区及以下项目和生态的工作：

- **BakaMusic 与 Apple Music-like Lyrics**：歌词与插件兼容相关工作。
- **MusicFree 与 LX Music**：插件生态与兼容约定。
- **flutter_miuix / compose-miuix-ui**：界面组件与适配的视觉元素。
- **just_audio / audio_service**：音频播放与后台媒体集成。
- **[baka-ac4](https://github.com/Zencok/baka-ac4)**：原生 AC-4 解码。
- **baka-dtsx**：原生 DTS UHD 解码与有界 PCM 流式播放，保留 5.1 / 5.1.4 独立声道；实际环绕播放取决于系统与输出设备。
- **QuickJS、Symphonia 与 OpenCC**：嵌入式运行时、音频与文本处理。

来源与许可位置见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 及各组件附带的声明。

## 许可说明

项目自有代码按 [BakaMusic 源码可见协议](LICENSE)提供，**仅允许查看与学习**；
其他使用、修改和再分发需另行授权。该协议不是 OSI 认可的开源许可证。

第三方及衍生代码保留原有许可，包括 AGPL-3.0、GPL-3.0、Apache-2.0、MIT 等适用许可证。
自有代码条款不限制第三方许可证已授予的权利，也不改变其授权。
详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)；整体应用的分发还须满足适用的上游 copyleft 义务。
