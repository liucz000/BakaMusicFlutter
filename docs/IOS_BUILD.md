# iOS 工程与 Rust 静态构建

## 当前边界（2026-10-19）

**真实 Apple Release 构建、链接和 IPA 审计已通过；用户签名及设备验证待完成。**
首次成功产物来自 [run 39230145750](https://github.com/Zencok/BakaMusicFlutter/actions/runs/39230145750)，
源码 `df512e9`，版本 `0.3.0+1`。包括设备/模拟器 Rust 库、静态 XCFramework、
Flutter/Swift 插件和自定义桥接，以及最终 Runner 的 43 项活动 ABI 与 dyld exports。
本机 IPA、校验和来源清单位于 `build/ios-unsigned/`，详细环境与 SHA256 见
[持续状态](IOS_STATUS.md)。尚无 Swift XCTest、模拟器/真机运行或免费账户签名通过记录。

GitHub Actions 手动构建与未签名 IPA 打包器已完成上述真实运行，主仓库为
私有 [Zencok/BakaMusicFlutter](https://github.com/Zencok/BakaMusicFlutter)。用户无需
自备 Mac，可在 GitHub macOS runner 构建后自行签名测试；构建不需要 Apple 凭据。

`ios/` 基于 Flutter 3.47.2（`d3b14c8769`），采用 Swift SceneDelegate 和自动
插件注册；标识基值 `cc.baka.music`，显示名 BakaMusic，版本来自 pubspec。
RunnerTests 是测试 target，不随 App 打包为扩展。未设置个人开发团队、证书或 profile。

最低系统暂定 **iOS 15.0**，最终范围待 Xcode、插件、Rust Apple target 和设备
验证。保留 iPhone/iPad 布局配置不等于 iPad 已验收。

## 主机检查（Windows/macOS）

需要 Python **3.11+**。下面的计划预览不执行 Apple 工具、不生成构建产物：

```powershell
python scripts/ios_build.py --plan
python scripts/ios_ffi.py check
python -m unittest discover -s scripts -p "test_ios_*.py" -v
flutter pub get --enforce-lockfile
flutter analyze --no-pub
```

Python 覆盖生产 Dart 导入图、Rust C 签名、生成清单漂移、SDK/target 选择、逐切片
符号判定、暂存发布/失败回滚及原有 plist/图标配置。构建流程测试使用合成命令响应，
**不是 Xcode/podspec 语义检查、Apple 链接或设备证明**。

## 无本地 Mac：GitHub Actions

1. 将完整项目源码放入自己的 GitHub 仓库，保留 `rust/vendor`、`third_party`、锁文件及
   `.github/workflows/ios-unsigned.yml`。先审查待上传内容：本机配置、签名资料、构建物、
   对话记录和诊断文件留在本机；CI 使用已提交内容，不包含本地未提交修改。
2. 工作流文件进入默认分支后，在 **Actions → iOS unsigned IPA → Run workflow**
   手动选择分支运行。首次保留 Intel simulator 选项关闭；只有明确需要时再启用。
3. 成功后下载 `ios-unsigned-<version>-<run>-<attempt>` artifact，解开外层 ZIP 后才是 IPA。
   包内同时包含 `SHA256SUMS`、`manifest.json`、`README.txt`，按
   [自签与测试指引](IOS_SELF_SIGNING.md) 校验、自签和回报。
4. 失败时先查看 Actions 失败步骤；若已有诊断文件，下载
   `ios-build-diagnostics-<run>-<attempt>`，其中保留已生成的工具版本、构建/检查日志、
   Rust 来源信息、Release app 收据及实际 Pod/SPM 锁文件。失败不会上传旧 IPA 冒充本次成功产物。

工作流支持手动运行，也由双平台版本入口调用；版本触发和缓存见 [CI 说明](CI.md)。
工作流使用 `contents: read`、checkout 不持久化凭据；无需配置 Apple Secrets，
不签名、不自动发布 GitHub Release，也不自动回写仓库。Artifacts 保留 14 天，及时保存
需要测试的 IPA、校验和来源清单。公开/私有仓库的 runner 可用性、额度及费用按 GitHub
当前方案核对；这不要求开发者自备 Mac，也不使用 Windows runner 编译 Apple 产物。

当前固定 `macos-15`（标准 ARM64 runner）、Xcode **26.3**、Flutter **3.47.7** 及完整
revision `abaf9c523780a608bd46686fd5e53740a07077f8`；Rust 读取仓库的 **1.99.0** pin，
Python 使用 3.13 系列。官方 Actions 均固定完整 commit SHA。Xcode SDK、CocoaPods、
Python patch 和 runner image 实际版本写入日志；镜像更新不视为 bit-for-bit 可复现。
若固定 Xcode 被镜像移除，更新固定值并重新验收，而非静默切到预览 Xcode。

2026-09-13 已核对 [官方 runner 标签](https://github.com/actions/runner-images#available-images)
与 [macOS 15 ARM64 软件清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-15-arm64-Readme.md)
中的 Xcode 26.3，并核对 Flutter/Actions 的远程 Git refs；这些是配置依据，非项目构建证据。

默认流程：主机契约/路径测试 → 锁定依赖和分析 → Rust 双切片 → 未签名设备 Release →
ABI/IPA 检查 → artifact。**目前不执行模拟器 XCTest 或真机测试**，也不以主机测试替代
完整 Flutter/Rust 回归。首次远程成功后审查 artifact 中的真实 Podfile.lock/Package.resolved，
再提交锁文件并增加模拟器运行门禁；分发性质保持为用户自签的开发测试包。

## Mac 构建

### 1. 工具链与依赖

安装完整 Xcode、Python 3.11+、Flutter 3.47.7、Rust/rustup、CocoaPods；选择所用
Xcode 并完成其首次初始化。Rust 版本由 `rust/rust-toolchain.toml` 固定为 1.99.0，
Cargo 必须在 `rust/` 工作目录执行，确保读取该 pin。记录以下输出：

```bash
python3 --version
flutter --version
(cd rust && rustc -V)
xcode-select -p
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcrun --sdk iphonesimulator --show-sdk-version
pod --version
```

Xcode/SDK/CocoaPods 的项目实测版本尚待记录，不将 Windows 的工具版本作为替代。
保持 pubspec.lock 和 Cargo.lock；移除本机 `pubspec_overrides.yaml` 后再构建。
构建脚本对自定义 Rust/C/bindgen flags 显式报错，避免 Android/macOS 参数污染 Apple
切片；保留 PATH 与 DEVELOPER_DIR，按每个 SDK 设置编译器、sysroot 和匹配的 libclang。

### 2. 构建 Rust / XCFramework

从仓库根目录执行：

```bash
# 默认必做：真机 arm64 + Apple Silicon 模拟器 arm64。
bash scripts/build-ios.sh --rust-only

# 需要 Intel 模拟器时显式加入；只合并两个模拟器架构。
bash scripts/build-ios.sh --rust-only --include-intel-simulator
```

脚本安装所需 Rust targets，以 Release、`--locked`、`--no-default-features`、
`--crate-type staticlib` 构建 `baka-ffi`；不改变 Android 的 cdylib/host lib 声明，
不启用 `native-lyric-renderer`。**真机和模拟器的 arm64 库始终是独立切片**，
只将可选的 arm64/x86_64 模拟器库用 lipo 合并，再调用 `xcodebuild -create-xcframework`。

QuickJS 上游没有 iOS 预生成 bindings。iOS 专属 Cargo 依赖启用 `rquickjs/bindgen`，
vendor build.rs 将 `cc` 给实际 C 编译选择的完整 target/部署版本/SDK 参数交给 bindgen，
关闭主机头文件探测；不复制 Android/macOS 布局。Android/Windows 保持原 bindings。
这项配置仍需 Apple 编译及 QuickJS 运行验收。

生成目录均不进 Git：

| 路径 | 内容 |
| --- | --- |
| `build/ios-rust/cargo/` | 固定位置的分 target Cargo 缓存/静态库 |
| `build/ios-rust/logs/` | 各 target 的 Cargo 输出；失败输出保留供诊断 |
| `build/ios-rust/app-build.json` | 未签名 Release 成功后的 app 全树 hash 与 Rust 来源文件 hash 收据 |
| `build/ios-unsigned/` | IPA、SHA256SUMS、manifest.json、自签说明；只在所有封装检查通过后发布 |
| `build/ios-ci/` | GitHub 工作流中的工具版本与各阶段日志 |
| `ios/Rust/Frameworks/BakaFfi.xcframework/` | 通过结构/逐架构 ABI 检查后的静态库与头 |
| `ios/Rust/Frameworks/build.json` | 来源 commit/dirty 标记、实际工具版本、库 SHA-256、头 SHA-256、ABI 清单、系统链接依赖 |

系统库/框架来自 Rust 的 `--print native-static-libs` 实际输出，交由本地 pod 链接；
出现新的未知链接参数时中止并要求审查。两类切片均通过后才发布到 Frameworks，失败
保留此前生成物；仅覆盖带本脚本标记的目录。不要同时启动两个向该目录发布的构建。

### 3. Runner 接线与未签名 Release

```bash
# 重建 Rust，获取固定 Dart 依赖，再调用 Flutter 的混合 SPM/CocoaPods 构建。
bash scripts/build-ios.sh

# 对已有设备 Release .app 单独复查活动 ABI。
bash scripts/check-ios-ffi.sh app build/ios/iphoneos/Runner.app

# 校验刚构建的设备 Release 并封装供用户自签的 IPA。
bash scripts/package-ios-unsigned.sh
```

- Rust **仅走** `ios/Rust/BakaFfi.podspec` 本地 pod；Podfile 显式引用。
  Flutter 第三方插件继续使用模板 SPM/CocoaPods fallback，不再给 Rust 添加第二份 SPM
  binary target，也不手工重复注册已有插件。
- 首次 `pod install` 之前先生成 XCFramework；缺产物、ABI 清单或头文件 hash 不匹配
  时 podspec 会提示重建。默认脚本先用 Flutter `--config-only` 准备配置，再显式执行
  `pod install`，避免 Flutter 的增量指纹遗漏本地 podspec/链接依赖变化。修改 Rust
  源码/依赖后，先重跑 `--rust-only` 并执行 `(cd ios && pod install)` 再直接用 Xcode。
- 本地 pod 对 **25 个当前活动符号**逐个添加 `-u` 链接根；`BakaFfi.xcconfig` 在
  Debug/Release（Profile 复用 Release）保留外部符号。没有全局 `-all_load`，也不设置
  可能隐藏其他插件导出的全应用 exported-symbol whitelist。
- 每个静态库架构使用固定 Rust 工具链的 `llvm-nm` 独立检查；脚本自动安装
  `llvm-tools-preview` 并记录版本，以读取 Rust compiler_builtins 的新版 bitcode。
  Xcode 26.3 nm 不能读取 Rust 1.99 的 LLVM 23 bitcode，不能忽略该错误后继续。
  设备 Release 使用 Xcode nm 额外核对 Runner 的 arm64
  架构、定义符号和 **dyld export trie**。仅在未链接 `.a` 中找到符号不算通过，合并
  两个架构的符号集合也不算通过；归档 renderer 符号出现即报错。
- `build-ios.sh` 本身产出并检查 `build/ios/iphoneos/Runner.app`，写入 Release 收据；
  随后运行 `package-ios-unsigned.sh` 生成 IPA。完整 entitlement/隐私/许可证审计仍是
  后续正式发行门槛，不把当前基础封装检查当作完整发行验收。
- Mac 首次解析后审查真实 Podfile.lock/Package.resolved 并提交，记录插件解析变化；
  当前没有伪造这些锁文件。

封装会核对 Release 收据、完整 app 内容/权限/链接目标 hash、Rust ABI/来源、设备
Info.plist、App AOT/Flutter engine、每个 Mach-O 的 arm64/iOS 平台及最低版本、主程序
活动导出；排除 `.appex`、Debug kernel、根 App 签名目录、私钥/profile 和越界/失效链接。
保留可执行权限和内部相对符号链接，生成 `Payload/Runner.app/` ZIP、SHA-256 和来源清单。
普通大小条目使用标准 ZIP，只在文件大小需要时启用 ZIP64；真实自签工具兼容性仍待测试。
应用在构建后或封装期间变化会停止封装；只覆盖带生成标记的输出目录。发布失败先回滚，
若回滚也失败则保留恢复目录并在错误中给出路径，不清除上一份产物。

仅接受仓库 `build/` 内的 App 和输出目录。Windows 可预览流程但不执行 Apple 工具：

```powershell
python scripts/ios_package.py --plan
```

### 4. 模拟器与 XCTest 探针（待实际执行）

```bash
flutter pub get --enforce-lockfile
flutter build ios --simulator --debug --config-only --no-pub
(cd ios && pod install)
flutter build ios --simulator --debug --no-pub
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -showdestinations
# 在 Xcode 中选择已安装的模拟器，Product > Test；或使用其实际 destination：
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner \
  -configuration Debug -destination 'platform=iOS Simulator,name=SIMULATOR_NAME' test
```

RunnerTests 动态 `dlopen`/`dlsym` 核对全部活动符号、排除归档 renderer，再运行无网络
QuickJS async/UTF-8 fixture、JSON 返回值、字符串释放及线程局部错误消费。测试刻意
不直接导入 C 函数，避免测试自身的链接引用掩盖 Runner 丢失符号。Swift 测试代码
已加入，但尚未 Apple 编译/执行。还需真实 Flutter 主 isolate/worker isolate 调用、
歌词/文件/代理等业务探针；XCTest 不代替这些门槛。

### 5. Files 与系统分享桥接

`ios/Runner/DocumentsPlugin.swift` 注册 `cc.baka.music/documents`：备份 JSON 使用
`UIDocumentPickerViewController` 导入/导出，插件支持多选并逐文件返回错误；读取外部
URL 时短暂开启 security-scoped access，插件单文件上限 5 MiB，导出临时文件在完成、
取消或弹窗关闭后删除。`downloadStorageInfo` 仅返回沙盒 Documents 信息，
`pickDownloadDirectory` 不声称获得真实外部路径。

`ios/Runner/SharePlugin.swift` 注册 `cc.baka.music/share`，以
`UIActivityViewController` 提供系统分享；iPad 设置无箭头 popover 锚点。分享面板
关闭仍视为已打开，Dart 侧只在通道失败时回退剪贴板。以上代码和契约检查可在
Windows 主机验证，必须在 Mac 模拟器/真机复查 UIKit 生命周期、Files 权限、冷/热启动
文件打开和实际分享目标；不把主机测试视为 Apple 证明。

### 6. Keychain 凭据

`ios/Runner/KeychainPlugin.swift` 注册 `cc.baka.music/keychain`，使用固定
`cc.baka.music` service 和 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` 保存
小型秘密值。`lib/services/keychain_storage.dart` 仅在 iOS 调用该通道；设置页会把旧的
`backup.webdav.password` 从 SharedPreferences 一次性迁移到 Keychain，成功后删除旧值。
URL、用户名和备份正文仍由现有 Dart/Rust 层处理。

Keychain service 固定不随 Bundle ID 改签而变化，但真实可用性取决于设备 Keychain
访问组和覆盖安装生命周期。必须在 Mac/真机验证 Security.framework 链接、首次解锁前后
读取、改 Bundle ID 覆盖安装、卸载重装及迁移失败回退；Windows 单测只验证通道契约。

### 7. 外部文件冷/热启动

`SceneDelegate` 将 `connectionOptions.urlContexts`（冷启动）和
`openURLContexts`（运行中）统一交给 `DocumentsPlugin.enqueueExternalURLs`。插件在
security-scoped 有效期内复制到 Application Support/Inbox，随后通过
`cc.baka.music/documents/events` EventChannel 发送 `{name, path, error}`。Dart 的
`ExternalDocumentInbox` 在主入口尽早订阅，队列由备份/插件页面按业务消费并删除已处理文件。

Inbox 复制限制单文件 20 MiB，原始 URL 不会越过原生回调生命周期；当前仅完成接收和
缓存，尚未自动判断备份/插件类型或弹出导入确认。Mac/真机需验证场景回调顺序、冷启动
首帧前后的事件保留、重复打开、取消及系统清理行为。

启动订阅前会调用 `cleanupInbox`，按文件修改时间清理超过 7 天的 Inbox 普通文件；
这是维护操作，失败时忽略，不影响文件事件或应用启动。

在本机选择自己的 Team 和可用 Bundle ID，安装 Release 并验证脱离调试启动。账户、
证书、profile 和设备标识留在本机。免费账户签名周期、覆盖安装与更换身份的数据
风险、真实 7 天到期/续签继续按 [工作计划](IOS_WORK_PLAN.md) 验收。

### 8. 下载沙盒目录

iOS 默认下载位置为系统 `getApplicationSupportDirectory()` 返回目录下的
`Music/BakaMusic/`，即当前容器的 `Library/Application Support/Music/BakaMusic/`。
每次查询默认值都重新定位系统目录，只固定子目录名称，不从 Documents 向上推导容器，
也不把容器绝对路径缓存为默认值。系统目录查询失败会向调用方报错，不转用其他根目录。

Android 保持原生 `downloadStorageInfo.music/BakaMusic`，Windows/macOS/Linux 保持
Documents 同级的 `Music/BakaMusic`。路径单测在 Windows 上模拟各平台的目录提供者，
使用对应平台的分隔符；目录创建和可写性探测仍由已有 Rust
`baka_prepare_download_directory` 执行。iOS 默认路径不依赖 Android 存储权限或文档选择器。

这只修正**未保存自定义路径时及恢复默认操作的目录选择**：现有 `download.directory`
偏好与 `download.tasks.v1.filePath` 仍保存绝对路径，本轮不移动旧文件、不改写既有任务。
旧目录迁移、相对资源标识、覆盖安装后的任务重定位属于后续 M3/M4 工作；查询到新容器
默认值不等于已恢复旧任务。下载内容保持私有，显式 Files 导出、设备备份范围和低空间写入仍待验收。
URLSession 后台下载的桥接、generation 账本、隐藏暂存文件、响应/魔数校验与失败清理已接线并通过
Windows host 契约；锁屏网络、系统回收、冷启动恢复和真实文件系统行为仍待 Apple 编译/设备验收，
普通缓存清理不应删除离线下载。

主机回归入口（不代表 Apple 构建或真机文件验证）：

```bash
flutter test --no-pub --concurrency=1 test/download_directory_path_test.dart test/download_directory_picker_test.dart
```

### 9. 音频路由与中断（2026-09-17）

`ios/Runner/AudioRoutePlugin.swift` 仅观察 AVAudioSession 路由通知，不修改 category 或激活会话。
在通知线程读取系统 `previousRoute` 与当前 outputs，再在主线程通过
`cc.baka.music/audio_route/events` 发送两个布尔值：`hadExternalOutput` / `hasExternalOutput`。
不发送设备名称/标识或输入端口，取消订阅时移除 observer，并隔离旧订阅已排队的事件。

选择原生快照而非 audio_session 0.1.25 的 `devicesChangedEventStream`，是因为后者首次通知
没有先前路由缓存时会产生空差量。检查**全部当前输出**还可保留外部输出替换或多输出剩余设备的播放意图。
iOS `MixingAudioPlayer` 关闭 just_audio 默认中断监听，避免与应用重复暂停/恢复；Android 保留既有行为。

路由回落到内置输出或空输出时，立即取消源加载/会话激活中的播放意图和中断自动恢复；MV 自身仍处理
noisy/中断暂停，音乐保存的 MV 返回恢复意图也因路由丢失失效。中断恢复不等待整首播放 Future，
后续中断仍可处理；解析中的歌曲在中断期间加载完成也不自动出声。Rust 队列/解析/歌词规则保持原样。

主机回归命令（Windows FFI 测试需将 `rust/target/debug` 加入 PATH）：

```bash
flutter test --no-pub --concurrency=1 test/audio_route_policy_test.dart test/ios_audio_route_test.dart test/ios_player_audio_events_test.dart test/audio_interruption_policy_test.dart test/audio_mixing_settings_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/playback_restore_test.dart test/playback_switch_diagnosis_test.dart test/playback_state_persistence_test.dart test/mv_media_session_test.dart test/mv_playback_controller_test.dart test/mv_options_test.dart test/mv_player_surface_test.dart test/player_queue_test.dart
flutter analyze --no-pub lib test
python -m unittest discover -s scripts -p "test_ios_*.py" -v
python scripts/ios_ffi.py check
```

Windows 主机结果为 75 项 Flutter、79 项 Python、24 个活动 ABI 通过，应用分析零问题；全项目分析
另报告未修改的 `third_party/just_audio` 中 7 条 `use_super_parameters` info。主机测试使用模拟系统事件，
不是 Apple 运行证明。新增 `RunnerTests.testAudioRouteOutputSnapshots` 尚待按上方 XCTest 步骤实际编译执行。
设备必须复查：启动前已插耳机后的首次拔出、蓝牙/AirPlay/USB 切换、输入设备变化、断连与来电结束竞态、
源加载/会话激活期间断连、MV 返回及锁屏长播。保留免费账户签名/续签与其他平台 parity 待办。

### 10. 后台下载准入（2026-09-18）

`baka_ios_background_download_policy` 接受 `{url, headers}` JSON，返回 `{eligible, reason}`；Rust 使用已有
URL/HTTP 类型规范化地址和请求头，结果与错误不含原始 URL 或头值。Dart 在 worker isolate 评估并释放 FFI 字符串，
在 `IosBackgroundDownload.start` 调平台前再检查取消；发给 Swift 的请求头与评估时快照相同。

| 初始请求 | 当前处理 |
| --- | --- |
| HTTPS、非显式本机/LAN 地址、无特殊头 | 允许提交系统后台传输 |
| User-Agent / Accept / Accept-Language、identity 编码及无凭据/query/fragment 的 HTTPS Referer | 允许媒体常见请求头 |
| loopback、localhost/local、私网/链路本地/IPv6 映射地址 | 留在应用内，避免系统后台依赖本机 Rust 代理 |
| 非 HTTPS、URL userinfo、Cookie/Authorization、未知头或 Host/Range 覆盖 | 留在既有应用内传输链路 |
| 无效 URL/头或非 HTTP 协议 | 不提交 URLSession；既有下载器决定后续错误，不表示增加了协议支持 |

Swift 禁用 session 的 Cookie storage、自动设置 Cookie 和 credential storage，并设置
`request.httpShouldHandleCookies = false`，避免未审查的系统认证状态自动进入后台请求。请求回退和通道故障回退
均复用已解析音源，不再次调用插件或更换音质/generation。应用内链路仍依赖进程执行机会，现有瞬时
`waitingForForeground` 尚未构成持久化生命周期等待功能。

这只是**提交前请求形状门槛**：不做 DNS 查询，不检查系统自动重定向目标，不推算 CDN query 签名有效期；带签名 query
的 HTTPS 仍可入选。完整后台资格、DNS/LAN/重定向行为、短时效重试、加密后处理及实际挂起/恢复还需分项实施与设备验收。

主机检查（从仓库根执行；Cargo 切换到 rust 目录以读取版本 pin）：

```powershell
Push-Location rust
cargo test -p baka-ffi download --lib --locked -j 1 -- --test-threads=1
cargo build -p baka-ffi --locked -j 1
Pop-Location
python scripts/ios_ffi.py check
python -m unittest discover -s scripts -p "test_ios_*.py" -v
flutter test --no-pub --concurrency=1 test/background_download_policy_test.dart test/ios_download_submission_test.dart test/ios_background_download_test.dart test/download_quality_policy_test.dart test/download_service_test.dart test/download_integrity_test.dart test/download_postprocess_test.dart test/download_directory_path_test.dart test/download_directory_picker_test.dart test/download_tags_ffi_test.dart test/download_lyric_ffi_test.dart test/quality_download_ffi_test.dart
flutter analyze --no-pub lib test
scripts\build-arm64-v8a.bat debug
```

Windows 测试按名称查找 DLL；若仓库根有旧 `baka_ffi.dll`，它优先于 PATH。先备份本地旧文件，再更新为本轮
`rust/target/debug/baka_ffi.dll`，两者均为忽略的构建物。Apple 需重建 XCFramework 并 `pod install`，旧库缺少新增符号。
当前主机证据：Rust 下载 45 项、Flutter 86 项、Python 80 项通过；Android native/APK 构建及包内 25 个 ABI 导出通过。
应用分析零问题，全项目仍有 third_party/just_audio 7 条既有 info。Swift 新探针
`testRustBackgroundDownloadSubmissionPolicy`、后台 Cookie/凭据隔离及系统传输尚待 Apple 编译/真机验证。

## ABI 维护

```bash
python3 scripts/ios_ffi.py generate
python3 scripts/ios_ffi.py check
```

从 `lib/main.dart` 的生产 import/export/part 图提取实际查找符号，对照带 unmangled
标记的 Rust C 函数签名，生成 `ios/Rust/Headers/baka_ffi.h` 和 RunnerTests 的清单。
新增 FFI 类型需显式补入映射并审查；新增符号后更新测试与 XCFramework。归档 renderer
不是遍历根，若生产再次引入其入口，检查会报错而非悄悄把归档功能恢复到 iOS。

## 保持的系统配置边界

- 后台模式仅 `audio`；AVAudioSession 基础配置、中断意图恢复和媒体控制已接入共用播放层，
  代理、锁屏换曲、路由切换和真实系统事件仍属 M2 Apple/设备验收。
- 不全局放开 ATS，不暴露整个 Documents；loopback/LAN/WebDAV 留待网络专项。
- 仅保留现有用户主动选图的照片用途声明；不预先添加麦克风、相机、通讯录或照片写入权限。
- 品牌资源继续由 `dart run scripts/generate_ios_branding.dart` 生成，AppIcon 为无 alpha RGB。
- Generated.xcconfig、插件注册产物、Pods、SPM 临时目录、签名资料和构建产物不进仓库。

M0/M1 尚未整体完成；主机检查、Apple 构建、模拟器、真机及签名续签分别记账。
