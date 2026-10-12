# 依赖升级与兼容边界（2026-10-11）

本轮检查项目直接/传递 pub 与 Cargo 依赖、两个保留补丁的音频插件、AndroidX、Gradle/AGP/Kotlin 和项目工具链。仅使用稳定发布，不使用 dependency_overrides、强制 Gradle resolutionStrategy 或删除原文件播放补丁来制造“全部最新”的结果。**全部已检查，但并非所有组件已迁移到最新大版本。**

## 已升级

- Media3 四个直接播放模块统一 1.11.1；实际 Android debugRuntimeClasspath 的 common/container/database/datasource/decoder/exoplayer/DASH/HLS/RTSP/SmoothStreaming/extractor 全部解析到 1.11.1，video_player 不再将部分播放链留在 1.9.2。保留观察 renderer、源确认、原 FD ALAC/大帧 FLAC 转换；不宣称此升级单独修复了设备 FLAC MediaCodec 输入缓冲问题。
- Android 主工程和两个音频插件 AGP 统一 9.4.1，Kotlin 工具版本 2.4.21；主 Gradle wrapper 9.8.1，audio_service 独立 wrapper 同步 9.8.1；发行包校验值来自官方分发端点，主 wrapper bootstrap 也重新生成并核对 JAR SHA-256 与官方元数据一致。音频插件 compileSdk 37，AndroidX media 1.8.0、core 1.19.1。应用 targetSdk/minSdk 和版本号 0.2.0+1 不因依赖升级改变。
- Flutter 验证 SDK 与 Apple CI 固定版本升级至 3.47.7（官方稳定发布 tag），Dart 最低版本 3.13.5；使用独立 SDK，不替换全局默认 Flutter 安装。image 4.12.0、archive 4.5.1，其他 pub 依赖重解并保持锁文件。Miuix 上游 HEAD 仍为已锁定完整 SHA，just_audio 0.10.6/audio_service 0.18.19 上游仍是当前版本，保留应用补丁而非覆盖整个目录。
- Rust 工具链与工作区最低版本统一为 1.99.0。三处原子 fetch_update 更新为 try_update，保留 Relaxed ordering、溢出检查与错误处理。更新可兼容的传递依赖；getrandom 0.4.3、base64 0.23.1、sha1 0.11.0、ogg 0.9.2、HLS AES 0.9.3/CBC 0.2.1、xml-rs 1.0.0、lofty 0.25.4、uuid 1.28.0。随机字节 API 改为 fill，HLS 迁移到新 BlockModeEncrypt/Decrypt API，SHA-1 与现有摘要统一同代 trait；未更改加密格式或原文件播放政策。

## 暂未升级的明确边界

- cupertino_icons 2.0.0、dynamic_color 2.1.0：固定 Miuix 上游约束尚不接受；cross_file 0.4.0：文件选择/相册插件约束尚不接受。material_color_utilities 0.13.1、test_api 0.7.15：Flutter 3.47.7 仍固定旧版。不能通过强制覆盖转嫁 UI/平台接口风险。
- pub 检查还发现传递 js 包已经 discontinued，由 audio_service 的既有 Web 实现引用；没有可直接升级的替代版本，需上游或独立 Web interop 迁移。未删除平台代码或宣称 Web 已迁移完成。
- rquickjs 已迁移到 0.14.0：sys 原生源码与绑定同代更新，保留 Android bindings 和 Apple 目标/SDK bindgen 修复。115 项主机插件回归与 Android 双 ABI 编译检查通过；Apple 编译/设备执行仍待验证，详细边界见 NATIVE_DEPENDENCY_MIGRATION.md。
- symphonia 已迁移到 0.6.1：FLAC vendor 和解码/格式接口同步，保留限定读取与 seek 修复；代理 33 项及实际原 FLAC 独立 PCM 哈希通过，移动构建/设备验证边界见 NATIVE_DEPENDENCY_MIGRATION.md。
- jni 已迁移到 0.22.4：原生入口改用 FFI-safe EnvUnowned、with_env、JNIString 和新版数组接口；完整 FFI Android 双 ABI 编译检查通过，未改变原文件读取导出或启用归档歌词 renderer，运行/打包边界见 NATIVE_DEPENDENCY_MIGRATION.md。
- reqwest 已迁移到 0.13.5：生产客户端显式使用 ring/WebPKI 公共根，保留证书/主机名验证和既有代理、重定向策略；不依赖尚未接线的平台验证器初始化。主机 TLS、FFI 与代理回归见 NATIVE_DEPENDENCY_MIGRATION.md，Android/Apple 设备网络仍待验证。
- cosmic-text 0.14.2 → 0.19.0：只属于已归档、默认关闭的 native-lyric-renderer。生产仍用 Flutter 字体布局，不借升级恢复纯 Rust 歌词渲染或扩展 P0。

这些是待迁移/受约束项目，不应表述为已经全部升级完成。SDK、JDK、NDK 与 Apple 系统工具不是可随意替换的应用库；本轮保留 JDK 21 和 Flutter/现有脚本选择的 NDK，不提交机器路径、缓存、签名配置或原生二进制。

## 验证结果与未关闭项

- Flutter 3.47.7 / Dart 3.13.5：pub get --enforce-lockfile 成功；flutter analyze --no-pub --no-fatal-infos 无错误/警告，保留 just_audio 7 条既有 use_super_parameters 提示。全项目串行测试 1551 通过、7 失败：library_workspace_test 5 项旧 PageStorageKey 查找、localization_test 1 项文案、lx_plugin_routing_test 1 项能力断言，与此前已记录失败相同。新增两项 Android 依赖一致性测试通过，三项导航回归文件包含在全量运行内。
- Rust 1.99.0：cargo test --workspace --locked --tests --no-fail-fast -- --test-threads=1 实际 574 通过、10 失败、7 ignored。失败涉及 plugin-host 的本地 HTTP、代理/源探测与网络验收；未宣称全量 Rust 通过。独立 detached 基线 db1d91d / Rust 1.93.1 / 原锁文件全量对照为 578 通过、6 失败、7 ignored，同样包含 HTTP/源探测失败，但这不能抵消升级分支的失败。定向重试中 axios_compat、kw_lyric_probe 成功，lib HTTP 失败名称随运行变化；诊断观察到本机 HTTP 超时。Tokio 1.53.1/1.53.2 对照未建立稳定因果，因此恢复最新兼容 1.53.2，未凭单次成功做版本归因。仍需在稳定网络/主机环境复验，不能据此宣称在线所有源零回归。
- 实际原 FLAC 独立验证：在 1.99.0 上重新显式运行 original_flac_matches_independent_pcm_decode，1 项通过；全曲 Rust PCM_s24le SHA-256 与 FFmpeg 独立解码一致。主机测试不作为扬声器或硬件 24-bit 输出证据。
- Rust Windows FFI 库、Android ARM64/x86_64 release 原生库构建成功；cargo fmt --check、Dart 格式、git diff --check 与 python scripts/ios_ffi.py check（41 个生产符号）通过。后续构建修复已替换三处 fetch_update 弃用调用；既有 video_download 测试辅助函数警告未作无关清理。

- Android debug Gradle 构建通过，最终 Flutter 3.47.7 双 ABI release APK 构建通过（240.3 秒，36.4 MB）。aapt 确认应用 0.2.0、构建号 2001、compileSdk/targetSdk 37、minSdk 24 和 ARM64/x86_64。2001 仅为覆盖已安装测试版本的构建命令参数，pubspec 的 0.2.0+1 未改动。初次下载曾遇 JVM TLS 握手失败，使用当前命令的代理参数重试成功；没有把代理/机器配置写入项目。
- 已在 2512BPNDAC、Android 17/API 37 上保留数据覆盖安装 release；实际运行日志确认 AndroidXMedia3/1.11.1。原报告 FLAC 播放后暂停测得 30749 ms，继续播放后暂停为 48203 ms；192000 Hz / 双声道 AudioTrack 正常工作，当前进程未发现原 Buffer too small / Playback error。保留 Rust 原 FD 大帧 FLAC 兼容路径，未证明系统 FLAC 解码器已被此升级修复。AudioTrack 仍为 PCM16，不宣称硬件 24-bit bit-perfect；未执行物理音频采集、拖动 seek 或完整 P0 设备矩阵。
- AndroidX media 1.8.0 会提示现有 MediaSessionCompat 等 API deprecated，AGP 提示旧 DSL/variant API 将来移除；编译成功不等于这些架构已迁移到新的 Media3 service API。Apple 构建/模拟器/设备未执行，Windows ABI 检查与 Android 证据不能替代 Apple 验证。

## 构建入口 SDK 修复（2026-10-11）

- 根因：新版 SDK 只用于上一轮显式构建，原 ARM64 批处理仍调用 PATH 中的 Flutter 3.47.2 / Dart 3.13.2，与 pubspec 的 3.47.7 / 3.13.5 最低约束冲突。
- 修复：两份 Windows Android 构建脚本共用 resolve-flutter.ps1，按显式参数（正式版脚本）、BAKA_FLUTTER_SDK、local.properties、PATH 的顺序选择 SDK，并在 Rust 编译前读取实际机器版本、校验最低版本和 Dart 主版本。不接受 prerelease、不静默回退不存在的指定 SDK；所有 analyze/test/clean/build 命令使用同一绝对路径。NDK 自动检测也依据选中的 Flutter，不再混用旧 SDK。锁文件 SDK 范围同步 pubspec，不降级依赖，不覆盖全局 Flutter 安装。
- 主机回归：SDK 选择 6 项与 Android 音频依赖一致性 2 项共 8 项通过，覆盖带空格路径、配置优先级、旧 SDK 在 Rust 编译前退出、Dart 不匹配和 prerelease 拒绝。Rust core 63、local-library 67、FFI 290 项共 420 项通过；新增弃用提示消失，既有测试辅助函数 dead_code 警告保留。Dart 定向静态分析、Rust 格式、差异检查、41 个 iOS FFI 符号检查通过。
- 原入口实测：scripts/build-arm64-v8a.bat release 自动选中已配置 Flutter 3.47.7，ARM64 Rust release 构建 1m52s，无本次三处弃用警告；assembleRelease 147.5s 成功，输出 app-arm64-v8a-release.apk（20.1 MB）。未安装该包、不覆盖当前设备测试数据；不新增设备播放或 Apple 证明。上一轮全量失败边界不因定向回归而关闭。

## 本机 SDK 统一（2026-10-12）

- 按用户要求，Windows 开发、验证与构建统一使用本机共享 Flutter SDK，不再默认使用临时独立 SDK。本机默认安装从 Flutter 3.47.2 / Dart 3.13.2 升级到官方最新稳定版 Flutter 3.47.7 / Dart 3.13.5；版本依据官方 Windows 发布元数据的 current_release.stable，不使用 beta 或预发布版本。
- 本地 `android/local.properties` 的 flutter.sdk 指向共享安装，保持该文件被 Git 忽略；共享构建脚本继续保留参数、环境变量、本地配置、PATH 的选择顺序，不将机器路径硬编码到脚本。项目最低版本、依赖锁文件和 Apple CI 版本不因此改变。
- 验证：`flutter upgrade` 完成，默认命令与 `scripts/resolve-flutter.ps1` 选中同一共享安装；`flutter pub get --enforce-lockfile` 成功，生成的 package_config.flutterRoot 已切换到共享安装，依赖锁文件未改变；`flutter test --no-pub test/flutter_build_sdk_test.dart` 6 项通过。升级后的 doctor 仅提示部分 Android SDK 许可尚未接受，本次未代替用户接受许可，也未重新打包应用。
- 用户追加要求删除临时目录；确认无程序从该目录运行后，递归删除命令仍被执行策略拒绝，目录尚在。SDK 统一已经完成，不将目录清理未完成表述为已删除。

## pub 直接依赖快照


SDK/path/git 依赖另见上文与 pubspec.yaml；完整传递依赖以 pubspec.lock 为准，未列出的传递项亦执行 pub outdated --show-all 检查。

| 组件 | 锁定版本 | 注册表最新稳定版 |
| --- | --- | --- |
| analyzer | 14.5.0 | 14.5.0 |
| audio_service | 0.18.19 | 0.18.19 |
| audio_session | 0.2.4 | 0.2.4 |
| cached_network_image | 4.0.4 | 4.0.4 |
| characters | 1.4.1 | 1.4.1 |
| cupertino_icons | 1.0.9 | 2.0.0 |
| dynamic_color | 1.9.0 | 2.1.0 |
| ffi | 2.2.0 | 2.2.0 |
| file_selector | 1.1.0 | 1.1.0 |
| flutter | 0.0.0 | 0.0.0 |
| flutter_lints | 6.0.0 | 6.0.0 |
| flutter_localizations | 0.0.0 | 0.0.0 |
| flutter_miuix | 1.3.0 | 1.3.0 |
| flutter_test | 0.0.0 | 0.0.0 |
| image | 4.12.0 | 4.12.0 |
| image_picker | 1.2.4 | 1.2.4 |
| image_picker_android | 0.8.13+25 | 0.8.13+25 |
| image_picker_platform_interface | 2.11.2 | 2.11.2 |
| just_audio | 0.10.6 | 0.10.6 |
| package_info_plus | 10.2.2 | 10.2.2 |
| path | 1.9.1 | 1.9.1 |
| path_provider | 2.1.6 | 2.1.6 |
| permission_handler | 13.0.2 | 13.0.2 |
| scroll_to_index | 3.0.1 | 3.0.1 |
| shared_preferences | 2.5.6 | 2.5.6 |
| sqflite | 2.4.4+1 | 2.4.4+1 |
| sqflite_common_ffi | 2.4.3 | 2.4.3 |
| url_launcher | 6.3.3 | 6.3.3 |
| video_player | 2.14.1 | 2.14.1 |
| video_player_platform_interface | 6.9.0 | 6.9.0 |

## Cargo 直接组件与传递同名版本快照

多个版本表示同名传递依赖仍被上游需要，不通过强制覆盖删除；完整图见 Cargo.lock。注册表版本核对于本轮，内部 baka crate 不属于第三方版本。

| 组件 | 锁文件版本（含同名传递项） | 注册表最新稳定版 |
| --- | --- | --- |
| aes | 0.9.3 | 0.9.3 |
| async-stream | 0.3.6 | 0.3.6 |
| axum | 0.8.9 | 0.8.9 |
| base64 | 0.22.1, 0.23.1 | 0.23.1 |
| cbc | 0.2.1 | 0.2.1 |
| cosmic-text | 0.14.2 | 0.19.0 |
| encoding_rs | 0.8.42 | 0.8.42 |
| flate2 | 1.1.10 | 1.1.10 |
| futures-core | 0.3.34 | 0.3.34 |
| futures-timer | 3.0.4 | 3.0.4 |
| futures-util | 0.3.34 | 0.3.34 |
| getrandom | 0.2.17, 0.4.3 | 0.4.3 |
| hex | 0.4.3 | 0.4.3 |
| hmac | 0.13.0 | 0.13.0 |
| html-escape | 0.2.15 | 0.2.15 |
| image | 0.25.10 | 0.25.10 |
| jni | 0.22.4 | 0.22.4 |
| lewton | 0.10.2 | 0.10.2 |
| libc | 0.2.190 | 0.2.190 |
| lofty | 0.25.4 | 0.25.4 |
| m3u8-rs | 6.0.1 | 6.0.1 |
| md-5 | 0.11.0 | 0.11.0 |
| ogg | 0.8.0, 0.9.2 | 0.9.2 |
| pinyin | 0.11.0 | 0.11.0 |
| regex | 1.13.1 | 1.13.1 |
| reqwest | 0.13.5 | 0.13.5 |
| rquickjs | 0.14.0 | 0.14.0 |
| rusqlite | 0.40.2 | 0.40.2 |
| serde | 1.0.229 | 1.0.229 |
| serde_json | 1.0.153 | 1.0.153 |
| sha1 | 0.11.0 | 0.11.0 |
| sha2 | 0.11.0 | 0.11.0 |
| symphonia | 0.6.1 | 0.6.1 |
| tempfile | 3.27.0 | 3.27.0 |
| thiserror | 1.0.69, 2.0.21 | 2.0.21 |
| tokio | 1.53.2 | 1.53.2 |
| unicode-normalization | 0.1.25 | 0.1.25 |
| unicode-script | 0.5.8 | 0.5.8 |
| unicode-segmentation | 1.13.3 | 1.13.3 |
| url | 2.5.8 | 2.5.8 |
| uuid | 1.28.0 | 1.28.0 |
| xml-rs | 1.0.0 | 1.0.0 |
