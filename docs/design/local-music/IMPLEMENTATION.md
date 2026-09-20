# 本地音乐正式开发进度

更新：2026-09-20。产品定义见 [DESIGN.md](DESIGN.md)。本文件区分已落地模块与用户可用功能，不以设计原型替代实现。

## 切片 1：工作区策略与持久化基础

状态：模块实现完成，专项主机验证通过（this commit）。**尚未接入应用启动、导航壳层或实际网络传输；现有 App 行为保持不变。**

### 实现范围

- `baka-core::workspace`：默认本地、显式确认开启、自由切换、启动偏好、恢复纯本地。业务转移规则全部由 Rust 决定。
- Rust 引擎持有独立 `Mutex<Workspace>`；既有 `baka_call` 增加 `__workspace` 版本化协议。没有新增 C ABI 导出符号或启用归档歌词 renderer。
- 两阶段修改：`prepare` 只生成下一个状态；Dart 成功写入设备偏好后，使用旧 revision `commit`；过期 revision 不提交。相同状态不增加代际、不重复写盘。
- `WorkspaceService`：串行化操作、不可变快照、观察者通知、SharedPreferences 单键保存；读取错误类型/损坏 JSON/未知版本按本地关闭状态恢复。普通媒体备份没有恢复入口。
- 持久化失败不提交新 native 状态。提交响应丢失时读取 native 实际状态并协调偏好，避免错误回滚；协调也失败时标记服务故障，后续请求许可关闭，要求重新建立服务/引擎启动流程。
- 请求许可包含引擎会话、epoch 和能力类型；切回本地或重新锁定后旧许可失效，重新进入在线也不复活旧结果。修改启动偏好不打断当前许可。
- 能力分类：插件、封面、歌词、音频流、下载、更新、云曲库。许可不持久化、不进备份、不跨进程使用，不作为对抗伪造的安全令牌。

### 调用契约

```text
新引擎 → WorkspaceService.native(bridge) → await restore()
确认开启 → unlock(confirmed: true)           // 仍停在本地
进入在线 → switchMode(WorkspaceMode.online)
发出任务 → acquire(capability)
重试/发布结果前 → isCurrent(permit, capability)
回到本地 → switchMode(WorkspaceMode.local)   // 旧 epoch 失效
重新隐藏 → restoreLocalOnly()                // 不删除曲库/在线配置
```

后续接入时，每个引擎只允许一个持久化 owner。请求入口必须同时遵守 `operational` 与许可校验，不能只看 UI 的快照。冷启动完成策略恢复以前禁止初始化联网生产者；现在 `RustBridge.ensure` 仍恢复插件，所以当前 native factory **不是**完成的纯本地启动流程。

`isCurrent` 是准入/结果校验，不会中止已发出的 socket 或停止插件计时器。传输层还需要共享策略、取消句柄、重试闸门与结果写入协调；不把“有一个 policy 类”写成“全应用已零联网”。

这一切片采用严格本地规则，不实现「听完当前远程曲」「完成指定下载」的临时租约；租约实现前，生产切换仅允许先停止远程任务再进入本地。需要按任务 session 绑定，不能把整类网络能力继续开放。

### 验证记录

- Windows host / Rust 1.93.1 / Flutter 3.47.2 / Dart 3.13.2。
- `cargo test -p baka-core --manifest-path rust/Cargo.toml`：22 项通过，其中 workspace 新增 15 项。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过。
- 更新主机测试 DLL（旧文件备份到忽略目录），运行实际 C ABI / Rust 状态机的 Flutter 服务测试，不以 Dart mock 复制状态机。
- `flutter test --no-pub test/workspace_service_test.dart test/workspace_native_bridge_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：24 项通过，包含新增 22 项与既有桥接 2 项。覆盖实际 C ABI、worker isolate、设备偏好写入、损坏设置、串行操作、提交失败及响应丢失协调。
- `flutter analyze --no-pub lib/services/workspace_service.dart test/workspace_service_test.dart test/workspace_native_bridge_test.dart`：零问题。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：133 项通过，1 项既有在线服务 smoke test 按其原始 ignore 标记跳过；没有新增 ignore。
- 首次默认并行的 FFI 全量测试在 `playback_tests::concurrent_ffi_results_remain_isolated_across_threads` 长时间未结束，手动终止后该用例单独重跑通过（0.03 秒），串行全量也通过。并行运行的挂起原因仍待排查，不把串行结果写成并行稳定性证明。
- 首轮 Rust 测试发现 serde 对带额外字段的 unit variant 未按预期拒绝；改为显式空结构 variant 后全部重跑通过。Dart 首次静态分析的 5 项样式提示已修正后重跑通过。
- `git diff --check` 通过；未变更导航/主题，未执行导航专项；没有 Android/iOS 设备证明。

### 下一片已定位的接线点（不代表已隔离）

- `lib/main.dart`：`loadScriptSources`、`RustBridge.ensure`、`startLxUpdates`、播放/下载恢复。
- `lib/rust/bridge.dart`：插件 URL 下载和引擎注册表恢复。
- `rust/crates/baka-plugin-host/src/shim/http.rs`：插件 HTTP 客户端创建与 `perform`，需要 native 共享策略与取消。
- `lib/player/artwork_network.dart`、`lib/features/library/library_page.dart` 的 `CachedNetworkImage`：封面请求存在不经过插件的路径。
- `lib/download/download_service.dart`、`download_postprocess.dart`：Dart 独立 HTTP 路径。
- `rust/crates/baka-ffi/src/video_request.rs`：Rust 媒体探测独立请求。
- 后续仍须覆盖现有 WebDAV、媒体代理、系统下载与播放器内部传输；以上是初步代码定位，不是穷尽式网络审计。

## 尚未完成的产品切片

| 切片 | 状态 / 下一步 |
|---|---|
| 全请求链隔离与惰性启动 | 待接线：插件初始化/定时器、Dart HTTP、Rust HTTP、音频播放器、系统下载、封面、备份、分享深链全部盘点 |
| 本地资产库与导入 | 待实现：Rust 独立数据库、稳定 ID、平台文件授权、分批扫描与取消 |
| 最短播放闭环 | 待实现：LocalMediaResolver、实际本地播放、收藏/重启恢复、侧车歌词 |
| 本地壳层与隐藏入口 | 待实现：共享组件的听听/曲库/歌单/设置、关于页七次激活、分段切换与留栈 |
| 日用交互 | 待实现：本地搜索、专辑/艺术家/文件夹、失联恢复、导入收件箱 |
| 差异化体验 | 待实现：唱片书签、听一会、可解释重逢、智能歌单、整理撤销 |
| 跨平台验收 | 待执行：网络观测、导航帧、规模/性能、无障碍、Android/iOS 真机 |

不提前将 `main` 切为纯本地壳，避免在资产库和播放闭环尚缺失时交付空界面。后续启动/导航变更必须运行项目规定的三个转场专项测试。本切片未修改 iOS 平台代码、链接清单或签名流程；Apple 构建、真机及续签状态不作新增完成声明。

## 切片 2：工作区优先的空引擎启动入口

状态：模块已实现、主机验证通过（this commit）；**生产 `main` 待接线，全应用请求隔离尚未完成**。

- 新增 `RustBridge.ensureCore()`：只在 worker isolate 创建空 native 引擎，不读取插件注册表、旧 LX 网络配置，不执行脚本、不启动更新定时器，不写回/清理在线配置。
- 新增 `WorkspaceService.open()`：共享一个偏好 owner，合并并发打开，先建空引擎再恢复 Rust 工作区策略。即便 remember-last 恢复在线，也不自动初始化联网生产者，留给下一阶段显式生命周期接线。
- 同一进程混用 legacy `ensure` 与 core 启动时明确报错，避免复用一个已经执行过插件的引擎并误称本地冷启动。现有 legacy 路径保留，以免在全请求链、资产库和壳层未完成时改变现有 App 行为。
- `WorkspaceService.native` 仍是底层注入入口；生产工作区入口应使用 `open` 的单 owner，不另外建立持久化 owner。
- 新增实际 C ABI 启动测试：损坏设备策略、异常类型的 LX 设置、含顶层 HTTP/异常的保存插件、并发 owner、记住在线、混用启动模式、在线配置字节保持不变。空 native runtime catalog 与本机 HTTP 接收数为 0 一并断言；这不是系统级零联网观测证明。

验证：

- `flutter analyze --no-pub lib/rust/bridge.dart lib/services/workspace_service.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart`：零问题。
- `flutter test --no-pub test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/workspace_service_test.dart test/workspace_native_bridge_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：49 项通过，包括三个规定转场专项。
- 首轮新增测试把 native 策略错误误预期为 Dart StateError；修正为实际 RustBridgeException 后重跑通过，无产品逻辑绕过。
- 未修改 Rust 二进制；使用现有工作区 host DLL。没有 Android/iOS 真机、Apple 构建或网络抓包证明。

下一步：优先接入 native 插件真实 HTTP 的共享策略、取消与过期结果屏障，再覆盖 Dart 下载/图片、音频、云库等独立通道；全部关键生产者闭合后才将 `main` 改用工作区入口。本地导入/索引/播放闭环仍待实现。
