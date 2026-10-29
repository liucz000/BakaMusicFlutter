# iOS 端完整工作计划：免费账户自签发行

## 2026-10-29: Picker completion and failure diagnostics

Request-owned completion now protects accepted selections from dismissal and old
controller callbacks. Allowlisted native/Dart stage diagnostics distinguish picker,
grant and scan failures without private paths. The next gate is the added native
XCTest and a self-signed build repeating the recorded local-folder journey, followed
by provider folders, cancellation/retry and relaunch. Host checks do not establish
the user-reported root cause or close device acceptance; see IOS_STATUS.md.

## 2026-10-26: Directory relocation and scope lifecycle

Implementation is complete for OS-resolved directory relocation and consumer-owned
security-scope release. Rust schema v12 records authorized roots and atomically
rebases locators/directory/album indexes while preserving track/asset identities,
favorites and playlists. Stale scans are invalidated; repeated restore is
idempotent. Native URL registration stays out of Dart; exact grant/path binding
is checked by Rust. Idle scopes release immediately; installed player and Range
workers retain separate pins. The store permits 256 saved grants and at most
32 scopes active at once, without evicting running consumers.

Host regression results and evidence boundaries are in IOS_STATUS.md. Full Apple
application/XCFramework linking, native XCTest and real provider/device acceptance
remain the next gates, including bookmark move resolution, permission revoke/
restore, pause/seek/source removal, relaunch/reboot and background playback.
Moves the OS cannot resolve are not guessed. Parent/folder route keys remain
path-derived; physical moves during an active file read may still require reload.
Existing cloud marker/provider limitations and free-account signing/renewal
requirements remain. Older plan entries below are point-in-time records.

## 2026-10-26: Current provider boundary

Readable iCloud/ubiquitous roots now use the same security-scoped coordinated
read path. Provider materialization is attempted on logical URLs; failures,
remaining dataless entries or legacy `.icloud` markers fail safely without
completing missing-file reconciliation. Universal provider compatibility is not
claimed. Existing native XCTest/full Apple build and provider/device acceptance
are the immediate release gates. Root relocation preserving indexed identity
and active scope eviction remain implementation limits, not verified features.
Do not expand the local-music frozen P0 acceptance scope into optional lifecycle
refinements before its existing device/product acceptance matrix closes.

## 2026-10-26: Provider waits

Pending Foundation coordination now has a 30-second cancellation watchdog and
64-wait bound. Local encoded/AC-4 response cancellation also interrupts pending
coordination. Host state tests and production ARM64 iOS strict Clippy pass;
actual Foundation/File Provider timing still needs Apple execution. Executing
blocking filesystem reads are not forcibly cancellable. Cloud placeholder
admission, root relocation and safe scope eviction remain next implementation work.

## 2026-10-26: Coordinated original reads

Implemented Rust Foundation read coordination for directory steps, metadata,
artwork/lyrics, encoded original playback ranges and local AC-4 decoding. iOS
system playback receives original encoded bytes over loopback; it still attempts
the system decoder before the retained lazy Rust AC-4 fallback. Installed source
leases survive proxy expiry and release after replacement. No audio file copy.

Host regressions and the coordinator crate's ARM64 iOS type-check are verified;
full Apple linking, native tests and device behavior remain pending. The existing
ubiquitous-root rejection, placeholder guard and 32 active scope cap remain.
Provider-wait cancellation, explicit root relocation and safe scope eviction need
separate implementation; cloud providers must not be advertised as complete.

## 2026-10-26: Files original-directory implementation

Rust iOS directory scans now reject known placeholders/dataless entries and
surface admission I/O failures instead of completing an incomplete rescan.
Host DB/collection preservation and reappearance are tested; the Darwin helper
type-checks for iOS ARM64. This is a protective materialized-file boundary,
not coordinated provider downloads/reads or Apple device evidence.

Persistent bookmark cleanup now follows committed source removal and complete
startup database reconciliation. Concurrent pick/import operations defer cleanup;
active playback/scan scopes remain with the native owner. Finer scope eviction
still needs a proven player/decoder quiescence boundary and Apple verification.

Shared local runtime, persistent native directory bookmarks and Rust original-file scanning/resolution are implemented; Apple build and device acceptance remain pending. The first path adapter rejects ubiquitous iCloud roots. Next: File Provider coordinated hydration/reads, bookmark cleanup and playback-aware eviction, root relocation, real relaunch/reboot/background playback. See [Files design](design/local-music/IOS_FILES_DESIGN.md) and the living status. Existing free-account signing/renewal limits remain open.

计划制定日期：2026-09-12。制定时状态：**计划与仓库审计完成，iOS 实现尚未开始**。

实时进度、验证结果、阻碍与下一步统一维护在 [iOS 开发状态](IOS_STATUS.md)；每次开展 iOS 工作时同步更新。

2026-09-13 实施对照：工程骨架、固定 UI 依赖和统一加载器已落地；本轮接入
`build-ios.sh`、本地 BakaFfi pod/XCFramework、iOS 专属 QuickJS bindings 生成及
Release ABI 门禁。Apple 编译/模拟器/真机仍待验证；本计划的初始审计表保留历史
时点，当前可用命令及边界以 [IOS_BUILD.md](IOS_BUILD.md) 和状态账本为准。

2026-09-13 M3 接线：`ios/Runner/DocumentsPlugin.swift` 与 `SharePlugin.swift` 已加入
单 Runner 工程，覆盖 Files 备份/插件导入导出、安全作用域读取及系统分享 popover；
主机契约通过，Apple 编译、冷/热启动文件打开和真机投递仍按第 6 节门槛验收。

2026-09-13 M3 凭据：新增 iOS Keychain 桥接，WebDAV 密码从旧 SharedPreferences
迁移到固定 service；主机单测通过，Security.framework、改 Bundle ID 覆盖安装和真机
Keychain 生命周期仍待第 6 节验收。

2026-09-13 M3 文件生命周期：SceneDelegate 已接入冷/热启动 URL，原生复制到 Inbox 后
通过 EventChannel 暂存到 Dart 队列；页面按文件类型消费和导入确认尚待实现及真机验收。

2026-09-13 M3 页面消费：设置页和插件页已按 JSON/JS 扩展名消费 Inbox，显示导入确认，
成功后清理沙盒副本，失败保留源文件；未知扩展名与真机回调时序继续留待验收。

2026-09-14 M3 文件导出：备份、封面和歌词的 `BackupFileService` 在 iOS/Android 共用
`DocumentsPlugin` 系统 Files 通道；桌面平台保留本地 Documents 兜底。主机契约和 Flutter
回归通过，Apple `UIDocumentPicker` UI、真机导入导出及外部文件提供器生命周期仍待验收。

2026-09-14 M3 下载导出：已完成任务通过 `saveFile` 直接复制到 Files 临时导出目录，原生校验
Application Support/Documents 范围并拒绝符号链接越界；下载页仅在 iOS 显示导出入口，主机
专项通过，真实大文件和系统选择器行为待 Apple/设备验收。

2026-09-14 M4 状态规则：Rust 新增无副作用下载状态机，覆盖前台/后台传输阶段、generation
和终态规则；7 项单元测试通过。当前 Flutter 账本仍使用既有五态，URLSession 桥接与账本接入
另行实施，避免把规则基础误标为后台下载完成。

2026-09-14 M5 续签记录：iOS 设置页新增共享卡片，保存用户主动记录的最近续签日期，拒绝用安装时间
推算 profile 有效期；主机设置/本地化回归通过，通知提醒、签名工具读取和真实续签周期待设备验收。

2026-09-14 M4 任务代际：Flutter `DownloadTask` 持久化 generation，重试/替换失败任务递增，旧账本
按 0 兼容；主机回归通过。Rust 状态快照、URLSession 回调映射和后台恢复另行实施。

2026-09-14 M4 状态 FFI：Rust 下载状态机新增 `baka_download_state_transition` JSON C ABI，Flutter
 提供 worker-isolate 薄封装，iOS 头文件和 Runner 符号清单同步为 24 个活动 ABI。未知字段/事件、旧
generation 和字符串所有权均有主机测试；账本映射、URLSession 后台回调、Apple/设备验证待后续实施。

2026-09-14 M4 账本 phase：`DownloadTask` 持久化 `nativePhase`，在前台下载解析、传输、后处理和终态
更新，旧任务按五态回退；中断任务恢复为 queued，终态文件缺失同步标记失败。本轮不直接调用新 FFI，
待 URLSession 桥接和 native 库重建后接入乱序回调验证。

2026-09-14 M4 URLSession 桥接：新增 iOS `BackgroundDownloadPlugin` 与 Dart 通道封装，接入后台 session
 唤醒、任务元数据、进度/完成/失败/取消事件及沙盒目标校验；当前仅为桥接骨架，账本事件提交、Swift 编译和
 真机后台恢复仍待后续验证。

2026-09-14 M4 后台事件路由：`IosBackgroundDownloadCoordinator` 将 URLSession 事件转换为 Rust 状态事件，
 旧 generation 在调用 FFI 前隔离，completed 暂停在 postprocessing；下一步接入 DownloadService 的目标文件
 校验、后处理和持久化。

2026-09-14 M4 账本接入：`DownloadService.handleIosBackgroundEvent` 已接收后台事件，完成文件先做媒体签名校验
 再执行现有后处理并写入 completed；失败/取消和 generation 变化均有明确分支。真实 URLSession 生命周期与
 Apple/设备验证待 macOS runner。

2026-09-14 M4 启动恢复：后台插件任务列表现在携带 taskIdentifier/URLSession 状态，DownloadService 启动时
订阅事件并按 generation 对账运行任务；旧回调隔离和测试关闭时释放订阅已接线，真实 session 重建仍待 macOS runner。

2026-09-14 M4 队列启动：iOS `_pump` 已在音源解析后调用 `IosBackgroundDownload.start`，桌面和 Android 保持
 原有 Dart 下载流程；后台提交失败沿用任务失败/重试状态。真实 URLSession 提交和设备行为待 Apple runner。

2026-09-14 M4 后台去重：Swift `start` 查询同 taskId 任务，复用相同 generation，取消旧 generation 后再创建；
 取消事件、任务列表补充 generation/taskIdentifier/URLSession 状态，避免重启和重复点击造成并行任务。真实时序待 Apple runner。

2026-09-14 M4 前台回退：后台提交遇到原生通道异常时，任务保留 generation 并标记
 `waitingForForeground`，复用现有 Dart 可恢复下载链路完成；正常 URLSession 事件不受影响。真实故障注入和
 有限失败重试待 Apple runner。

2026-09-14 M4 瞬时失败重试：URLSession 失败事件携带 NSError code；Dart 对有限网络暂态错误最多自动重试 2 次，
 每次递增 generation，其他错误保持 failed 并交给用户手动 retry。真实网络中断和取消竞态待 Apple runner。

2026-09-14 M4 取消竞态：iOS 取消同步调用原生 URLSession cancel，并递增 generation 隔离迟到事件；
 真实取消后完成、重复取消和设备时序待 Apple runner。

2026-09-14 M4 孤儿任务恢复：启动对账发现本地 downloading 但 URLSession 任务已消失时，递增 generation 并重新排队；
 活动任务仍按原 generation 恢复。系统回收和冷启动重排待 Apple runner。

2026-09-14 M4 session 回调收尾：未知 background URLSession identifier 立即完成系统回调，已知下载 session 继续缓存完成处理；
 多 session 和冷启动时序待 Apple runner。

2026-09-15 M4 后台落盘一致性：URLSession 使用按 taskId/generation 隔离的隐藏暂存文件；完成事件带 HTTP 状态、
 Content-Type 与字节数，由 Dart 复用媒体完整性/魔数识别和唯一文件名逻辑后原子改名。失败、取消和陈旧完成回调清理
 暂存文件，并拒绝与预期路径不匹配的事件。Windows 主机专项通过；Swift 编译、后台恢复、锁屏网络和真机文件系统待
 macOS runner/设备验收。

2026-09-16 M2 音频中断恢复：`PlayerService` 订阅 `audio_session` 系统中断，暂停并记录中断前播放意图，
 仅对系统声明可恢复的结束事件自动恢复；用户暂停/停止优先级更高，事件串行化且重复 begin 幂等。MV 保持独立
 中断暂停策略。Windows 主机专项通过；AVAudioSession、来电/Siri、路由切换、锁屏长时播放和真机恢复待 Apple 验收。

2026-09-17 M2 音频路由：`AudioRoutePlugin` 从 AVAudioSession 通知读取前后输出快照，覆盖首次断连与仍有外部输出的替换；
不依赖 audio_session 0.1.25 的首次设备差量。iOS 音乐关闭 just_audio 默认中断监听，由 PlayerService 统一处理；Android
保留原 noisy/播放器路径。路由丢失立即暂停并取消加载/激活、中断及 MV 返回的自动恢复意图。系统中断结束仅等待播放命令
发出，避免整个播放 Future 阻塞后续中断；加载期间中断也保持静音。Windows 主机 75 项播放回归、79 项 Python 契约通过；
应用分析零问题，第三方既有 7 条 info 单列。Apple 编译、新增 XCTest、真实来电/输出路由与锁屏仍待 macOS runner/设备验收。

2026-09-18 M4 后台准入：Rust 增加 URL/请求头分类 JSON ABI，生产清单现为 25 个符号；Dart 提交前调用并复查取消，
不将 loopback/LAN、非 HTTPS、凭据或特殊请求头资源交给 URLSession。回退复用解析结果和音质；Swift 禁用共享 Cookie/
凭据状态。Rust 下载 45 项（含准入 6 项）、Flutter 86 项、Python 80 项及 Android ARM64 构建通过；应用分析零问题。
本项只验证提交前请求形状，不验证 DNS/重定向与 URL 有效期；完整前后台等待/恢复、MV 系统传输和 Apple/设备验证仍待办。

2026-09-13 M3/M4 沙盒准备：iOS 默认下载目录调整为 Application Support 下的
`Music/BakaMusic`，保持私有沙盒下载后显式导出的方向；不再从 Documents 父目录推导。
本轮只修正默认路径，已有绝对路径偏好/任务、旧文件迁移及后台传输仍待后续实现。

2026-09-13 构建方式确认：用户本地无 Mac，准备建立 GitHub 仓库。新增手动 GitHub
Actions macOS 构建与未签名 IPA 封装，交由用户自行签名和真机测试；不向仓库/CI 提供
Apple 账户或签名资料。首轮先验证 Apple 构建，路径迁移继续独立推进；当前没有远程运行
或设备结果，操作步骤见 [构建说明](IOS_BUILD.md) 与 [自签测试](IOS_SELF_SIGNING.md)。

## 1. 目标与交付边界

把现有 Android 音乐体验迁移到 iPhone/iPad，开发者不购买 Apple Developer Program 会员；用户通过自己的免费 Apple Account 签名安装。交付源码、供重签的未签名 IPA、校验清单、安装/续签/备份手册，而非共用开发者证书。

“不购买证书”不等于“不签名”：真机安装仍需用户账户生成的证书和 provisioning profile。免费账户方案需要周期性续签。开发构建需要 macOS + Xcode；普通用户使用已发布 IPA 时无需安装 Flutter/Rust，也无需自己拥有 Mac，可选择有 Windows 客户端的签名工具。Mac 硬件、托管构建时长可能产生费用，与会员费用分开计算。

首发采用单个主 App，优先保证音乐、歌词、插件、下载、数据迁移和续签闭环。后台策略遵循 iOS 生命周期；不以静音播放、永久运行计时器维持进程。Android 继续作为回归平台。

### 固定架构原则

- Rust：歌词解密/解析、Baka 修复、翻译/音译、对唱/背景人声规则、时间轴和数值运动计算；播放队列、音源解析、加解密、下载业务规则与新备份业务逻辑。
- Flutter：排版、绘制、合成、页面状态、手势和 UI 状态适配。保留封面/歌词横向分页及状态。
- Swift/Apple API：音频会话与系统事件、文件选择/分享、后台传输、Keychain、安装信息等操作系统接口；不复制 Rust 业务规则。
- QuickJS：仅运行现有 MusicFree/LX 第三方插件合同，保持解释执行，不增加 JIT 依赖或下载本机动态库。
- `native-lyric-renderer` 保持非默认归档，iOS 生产构建禁止启用；音频解码/输出继续通过 just_audio 的 Apple 实现，不宣称全 Rust 音频栈。
- 所有设置项均在现有共享设置容器内，统一间距、圆角、分隔；iOS 条件隐藏后仍逐段检查容器完整性。

## 2. 现状审计与差距

以下为当前源码可确认的事实，不代表 Apple 真机验证结果。

| 模块 | 当前依据 | iOS 工作 |
| --- | --- | --- |
| 工程/构建 | 仓库无 `ios/`，`docs/BUILD.md` 标记未接入；现有发布脚本偏 Android/PowerShell | 新增 Xcode 工程、Mac 构建、模拟器/真机产物、无签名发布链路 |
| Rust 产物 | `rust/crates/baka-ffi/Cargo.toml` 只有 `cdylib`、`lib` | 增加静态库产物，XCFramework 与 Release 符号保留 |
| FFI | `lib/rust/bridge.dart`、`webdav.dart`、`download_quality.dart`、`collection_order.dart`、`lib/download/download_directory.dart`、`lib/lyric/native_lyric_{timeline,text}.dart` 等以 Android/Windows 二选一；`download_tags.dart` 另有桌面分支 | 收敛统一平台加载器；iOS 静态链接使用 `DynamicLibrary.process()`；逐 isolate 验证 |
| 播放 | `lib/services/player_service.dart`、`lib/main.dart` 已接 just_audio/audio_service/audio_session | 验证 AVPlayer、AVAudioSession、锁屏、耳机、后台换曲、系统中断 |
| 通知 | `lib/services/media_notification.dart` 为 Android 五按钮设计；`third_party/audio_service/BAKA_PATCHES.md` 说明 Darwin 实现未改 | 独立 iOS Now Playing 控件集合，别照搬桌面歌词按钮和 compact indices |
| 音源与代理 | `baka-plugin-host` 使用 rquickjs；vendor 原有补丁针对 Android；`baka-proxy` 监听 `127.0.0.1:0` | 验证 Apple target bindings、C 编译/ABI、锁屏代理存活、Range、HTTP 头与编码兼容 |
| 文件系统 | `DownloadDirectory.supportsPicker` 仅 Android；默认其他平台取 Documents 的父目录再拼 Music；文档通道在 Android 实现 | 明确 iOS 沙盒目录，不照搬现有路径；接 UIDocumentPicker 和外部文件访问生命周期 |
| 下载 | `lib/download/download_service.dart` 仍用 Dart HttpClient、任务持久化和 `.part`；音质/标签部分已有 Rust | 前台先接通，后台由 URLSession 传输，新增调度/恢复/校验业务优先放 Rust |
| 备份 | `backup_file_service.dart` 非 Android 走目录兜底；`docs/webdav-backup.md`：v3 不是全量备份，凭据在 SharedPreferences | iOS 导入导出、完整迁移包、Keychain、跨 Bundle ID 恢复 |
| 分享/插件文件导入 | `track_share_service.dart` 调 `cc.baka.music/share`；`plugins_page.dart` 调 documents，存在 Android 条件入口 | 系统分享与文档导入，iPad popover、冷/热启动打开文件 |
| 桌面歌词/保活 | `desktop_lyric_service.dart`、`background_playback.dart` 为 Android 专属 | iOS 隐藏悬浮窗、忽略电池优化、通知渠道等入口，保留应用内歌词 |
| 依赖可复现 | `pubspec.yaml` 的 flutter_miuix 指向 `../../flutter_miuix`；audio_service 为仓库内依赖 | 固定兼容提交和获取方式，避免 Mac/CI 依赖开发者本机目录 |

还需按首发版本逐项验证 home/search/library/collections/queue/comments/mv/plugins/downloads/settings；已有页面不等于系统功能已经跨平台。

## 3. 免费签名能力与发行决策

### 3.1 账户限制（发布前再次核对）

Apple 官方会员比较页当前列出 Personal Team：最多 10 个 App ID、最多 3 台设备、每台设备最多 3 个应用，相关 ID/设备登记和安装描述文件具有 7 天期限。具体占额与实际安装错误以 Xcode/签名工具、账户及设备结果为准。

- 通常每 7 天内续签一次，建议第 5～6 天提醒；失效后用户先通过电脑工具续签，再打开应用。
- 免费账户发行不走 App Store/TestFlight，也不使用团队统一分发证书、企业证书或证书租赁。
- 不承诺应用自身离线永久续签或任意设备点击网页直接安装。
- 安装器自身可能占用应用名额（如 AltStore Classic）；文档要展示“签名工具 + BakaMusic”的总占额。
- iOS 16 及以上的开发签名安装按系统要求开启 Developer Mode，另处理电脑信任、开发者信任和必要的账户验证。
- 自签不取消 iOS 沙盒、后台调度、权限和 entitlement 限制。以当前免费账户 capability 和真机签名结果为准。

### 3.2 首发能力矩阵

| 功能 | 首发策略 | 限制/验证 |
| --- | --- | --- |
| 本地/在线播放、逐字歌词、插件、歌单/收藏/搜索/评论/MV | 必做 | 依赖源协议、解码能力及测试插件；不依赖付费会员 |
| 锁屏/控制中心/耳机媒体控制 | 必做 | Background Audio 配置 + audio_service；布局由系统决定 |
| 锁屏持续播放及自动下一首 | 必做 | 同时验证 Rust 解析、代理、网络和会话；暂停/强退另行处理 |
| 前台下载、恢复任务、标签/歌词后处理 | 必做 | 沙盒空间、网络错误和文件完整性明确反馈 |
| 后台下载 | 分级实现 | 直连资源交 URLSession；动态插件/本地解密链路按第 6 节执行 |
| Files 导入导出、分享、WebDAV | 必做 | Files 的 iCloud Drive 选择器访问不等于自有 iCloud/CloudKit 容器 |
| 本地续签提醒 | 可选且不影响播放 | 通知授权可拒绝；不保证到期后还能展示或打开 |
| AirPlay/蓝牙输出 | P1 | 系统音频路由验证；不等同 CarPlay 应用接入 |
| Android 悬浮桌面歌词/五按钮通知/电池豁免 | iOS 不暴露 | 首发用应用内歌词与系统媒体面板；不宣称跨应用悬浮歌词等价 |
| APNs、CloudKit、自有 iCloud 容器、CarPlay entitlement | 首发排除 | 不作为免费账户必要条件；未来另做 capability 与会员评估 |
| Widget/Share Extension/Live Activities/灵动岛歌词/Watch App | 后续探索，不随首发打包 | 涉及额外 targets/App IDs、签名及可能的共享容器限制；不把全部能力笼统归为收费 |
| 应用内检查版本 | 必做 | 提示并获取 IPA/打开下载页；安装更新仍交用户签名工具 |

### 3.3 安装路径与支持等级

1. **Windows/macOS + Sideloadly：首发优先验证路径。** 获取发行 IPA → 校验 SHA-256 → 连接/信任设备 → 用户在工具内完成 Apple 账户签名 → 安装 → 按需开启开发者模式/信任 → 打开 BakaMusic。工具自动刷新取决于电脑运行、配对和网络条件，不承诺无人值守成功。
2. **Mac + Xcode Personal Team：开发/排障基准路径。** 拉取固定版本依赖 → 构建 Rust/iOS → 在本机选择自己的 Team 和唯一 Bundle ID → 安装 Release 到设备；签名配置保持本地，不提交团队信息。
3. **AltStore Classic + AltServer：第二条待验收路径。** 使用其官方安装/刷新流程，记录 app 名额和网络条件；不与 AltStore PAL/地区分发机制混淆。验证后才标记“支持”。

各路径都录制从全新环境安装到第 2 次续签的流程，记录客户端版本、iOS 版本、Bundle ID 重写行为。BakaMusic 不接收 Apple ID、密码、验证码、签名私钥或完整 provisioning profile。

## 4. 工程、FFI 与系统接口设计

### 4.1 工程基线

- 暂定最低 iOS 15.0；M0 以当前锁定 Flutter、Xcode/SDK、插件最低部署要求确认，若依赖要求更高则统一提高并记录支持范围。不在尚未编译时承诺老系统。
- 真机 `aarch64-apple-ios`；Apple Silicon 模拟器 `aarch64-apple-ios-sim` 必做；Intel 模拟器 `x86_64-apple-ios` 按可用 runner 决定并明确标注。
- 固定 Flutter/Rust/Xcode/SDK/CocoaPods 或实际采用的包集成版本；生成 iOS 工程时审查 `.metadata`，避免重写 Android 定制。
- 主 Bundle ID 使用稳定项目基值，用户签名工具可按账户调整；业务 ID、数据库主键和备份格式不依赖 Team ID/Bundle ID。
- 保留当前 UI 视觉系统，不另启整体 UI 重做；新增 iOS 系统交互适配。

### 4.2 Rust 静态链接

增加 `staticlib`，保留现有 Android `cdylib` 和测试 `lib`。分别构建真机和模拟器切片，用 XCFramework 承载静态库和 C ABI 头；通过薄本地 Flutter 插件/podspec 集成 Runner，实施时固定一种方式。

拟新增 `lib/rust/native_library.dart`，所有活动 FFI 入口统一调用；iOS 用 `DynamicLibrary.process()`，Android/Linux/macOS/Windows 保留各自正确加载路径。Archive 下配置静态对象链接和导出符号保留，使用 `nm` 核对 Dart 查找的全部符号，防止 dead stripping/LTO 导致 Debug 可用而 Release 失败。仅在需要的库使用定向 force-load/符号保留，避免全局粗放链接。

验证 QuickJS、getrandom、rustls、Tokio、symphonia/FLAC 本地补丁和标签写入的 Apple 兼容性；若缺 bindings，针对 Apple SDK 正确生成并验证 ABI，别复用 Android 布局假设。检查 C ABI 异常、字符串所有权、回调线程与 isolate 生命周期。

### 4.3 平台接口

新增能力描述（例如 `PlatformCapabilities`），统一决定文件选择、系统分享、外部目录、后台传输、桌面歌词和通知设置入口，避免散落 `Platform.isAndroid` 默认落到 Windows。

Swift 提供 Documents/Share/BackgroundTransfer/CredentialStore/InstallInfo 接口；沿用现有 MethodChannel 的兼容方法名，新增结构化结果 `success/cancelled/unavailable/error`。系统文档取消属于正常结束；通道缺失和平台不适用不导致启动失败。

权限按使用时请求：Files 选择器授权、本地通知、局域网（仅访问 LAN WebDAV 等触发条件需要时）。默认不请求麦克风、相册、通讯录、全盘存储或系统音乐库权限；导入系统媒体库另行立项。

## 5. 播放、网络与歌词

### 5.1 音频状态与生命周期

- 使用 `AVAudioSession` playback 类别和 `UIBackgroundModes=audio`，通过现有插件配置优先接入；路由/中断行为保持一个控制源。
- UI、锁屏和耳机事件统一进入 Rust 队列决策，再由平台播放器执行，避免各端独立“下一首”。
- Now Playing 同步标题、歌手、专辑、封面、时长、速率、位置；封面鉴权头、取消过期加载及内存上限保持一致。
- iOS 使用播放/暂停、前后曲与 seek 等系统支持指令；收藏命令按平台可用性单独验证，不承诺固定五按钮。
- 来电/Siri/闹钟等中断先记录用户意图；只有系统允许且此前在播放才恢复。拔出耳机、蓝牙断连默认暂停；路由切换避免意外外放。
- 区分后台正在播放、长暂停导致挂起、系统回收、用户划掉强退、设备重启。保存队列/进度，重新启动默认恢复界面而非突然出声；强退后由用户重新启动。
- 计时停止/睡眠定时器沿用 Rust 数值与状态设计，前台/后台实际触发能力单独测试，不将 Dart 定时器视为精确定时保证。

### 5.2 流媒体专项

建立资源样本矩阵：HTTPS 直连、自定义 Referer/User-Agent/Cookie、重定向、Range/seek、URL 到期、QMC/CENC、FLAC/AAC/MP3 及项目实际返回容器。对 AVPlayer 的请求头支持和插件实现逐项实测，不将 Android 表现直接视为 Apple 支持。

优先 HTTPS；ATS 对 Apple 网络栈的影响与 Rust rustls 的行为分别检查。为确实需要的本地 HTTP 代理定义最小配置并真机验证，不全局放开 ATS。未知 HTTP 插件源给出明确诊断与兼容策略。

Rust 代理继续仅绑定 loopback，保留会话令牌、资源释放与 Range 校验。长时间锁屏在线换曲必须覆盖“代理播放 + QuickJS 解析下一首”；停止播放后进程可能挂起，不假设 loopback 服务永久在线。AirPlay 远端拉取本机 loopback URL 的兼容性单列验证项。

MV 与音乐切换互斥，验证返回时的进度/播放意图、旋转、全屏、安全区域及音频会话恢复；PiP 作为后续系统能力，不占首发关键路径。

### 5.3 歌词/UI 验收

对照 BakaMusic AMLL 行为而非只检查格式：逐字、高亮时间、翻译/音译、对唱、背景人声、空行、长行、标点、seek 和歌词偏移。Rust 输出时间/数值，Flutter 完成渲染。

验证刘海/Home Indicator、窄屏、iPad 分屏、动态文字大小、VoiceOver、横向分页状态和返回手势。60 Hz/120 Hz 设备分别采集 UI/raster 帧时间、内存、热量与耗电，避免“模拟器流畅”代替硬件结论。

## 6. 下载与文件设计

### 6.1 存储布局

| 位置 | 用途 | 规则 |
| --- | --- | --- |
| Application Support | 数据库、设置、插件、任务账本 | 使用相对资源标识，避免持久化容器绝对路径 |
| Application Support/Music/BakaMusic | 用户明确下载的歌曲/歌词 | 2026-09-13 调整为私有沙盒默认目录，由系统定位；通过用户主动导出访问，不直接暴露整个目录 |
| Documents/Exports | 用户主动生成的备份/导出 | 分享或另存到 Files，展示卸载丢失风险 |
| Library/Caches | 封面、可重建流缓存 | 标记排除系统备份，可清理 |
| tmp/受控 staging | 导入、下载与后处理临时文件 | 启动清理遗留，完成后原子发布 |
| Keychain | WebDAV 等凭据 | 不写日志，不依赖跨签名团队保留 |

用户主动离线下载不随普通缓存清理删除；是否纳入系统设备备份单独决定并说明空间成本。`UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace`、文件类型声明按实际暴露需求配置。插件/私密配置不放在对外共享目录。

默认流程为沙盒下载后导出。外部文件先使用 security-scoped URL 读取/复制；长驻外部目录是后续能力，需验证 bookmark、文件提供器离线、撤销访问和重启恢复。别把 Android SAF URI 或选择器返回路径当永久可写路径。

默认目录策略已接入；`download.directory` 和任务 `filePath` 当前仍为绝对路径。
后续先实现相对标识、旧目录/任务的显式迁移和容器变化恢复，再验收跨安装身份的数据
生命周期。本轮不搬移或清理已有下载；设备备份包含范围和 Files 导出继续单独验证。

### 6.2 后台传输分级

**A级：稳定可直连的 HTTP(S) 资源。** Rust 生成任务计划，Swift 后台 URLSession 执行下载，采用稳定 session identifier、任务标识与持久化映射。iOS 挂起后由系统传输；回调及时搬走临时文件，先记录事件，再在允许执行时间内交 Rust 校验/标签/解密。超出执行窗口则标记待后处理，下次运行继续。

**B级：需插件解析、短时效 URL、QMC/CENC 或 loopback 代理的资源。** 优先在前台解析真实上游地址，评估“后台下载原始加密文件 → Rust 离线后处理”的可行性；若协议依赖应用持续运行，则仅前台/实际音频后台执行期间推进，挂起时显示“等待应用恢复”。后台 URLSession 不依赖可能挂起的本机 Rust HTTP 服务。

**重要传输差异：** Apple 后台 URLSession 自动跟随重定向，应用重定向 delegate 不接收对应回调。带敏感凭据、要求禁止重定向的 WebDAV/插件请求不直接复用这条链路；保持现有 Rust WebDAV 的拒绝重定向语义。评估 CDN 跳转、认证头转发和过期重试后，才给任务授予后台资格。

拟定任务状态：`queued/resolving/transferring/waitingForForeground/postprocessing/completed/failed/cancelled`；用稳定 task ID、generation 和原子状态转换抵御重复回调、取消后完成、重启重入。Rust 负责状态规则和错误映射，Swift 仅保留系统任务账本与事件收据，Flutter 展示状态。

Range/resume data 是可用优化而非成功保证；校验 ETag/Last-Modified、内容长度、Content-Range 和文件签名，检测失效后重新下载。低空间、断网、蜂窝开关、低数据模式、锁屏文件保护、后处理失败须有可恢复状态；签名到期后的执行不作保证。

用户强退与系统回收分开测试；系统回调不承诺即时到达。验收不仅看文件存在，还检查音质真实性、标签、封面、歌词、时长及损坏文件处置。

## 7. 插件、数据迁移与凭据

### 7.1 插件保持兼容

保留普通插件/LX 音源分工、订阅、排序、重复导入、删除与加载隔离、私有 ID 原始 JSON 类型。文件导入支持 Files/系统“用 BakaMusic 打开”，处理冷启动队列、取消和导入大小上限；URL 导入维持现有协议。

不预装音源。插件视为有网络访问能力的用户脚本：明确来源与更新确认，设置执行时间/内存/并发预算，限制宿主文件访问，日志隐藏 Cookie、Token、订阅密钥。插件故障不拖垮播放 UI。

### 7.2 两种备份，不混淆

1. **兼容歌单备份**：维持现有 v3 与旧版本导入语义，JSON 歌曲 ID 类型、插件资料和收藏不变。
2. **完整迁移包（拟新增独立版本格式）**：歌单/收藏、队列与位置、设置、插件脚本/配置、下载索引、可选音频/歌词文件。显示包含项、体积和敏感信息提示，默认不导出凭据。

新迁移包编解码、校验、路径归一化、合并规则优先放 Rust；数据库适配暂沿用现有 Dart 层，另记录未迁移逻辑。导入使用版本校验、大小限制、路径穿越检查、临时目录、预览和事务；失败保持原数据库可用。未知新版本明确报错，备份插件导入后不静默执行。

### 7.3 续签与数据身份

- 同一签名身份/Bundle ID 下覆盖安装以保留沙盒为目标，必须实测；避免先删除旧 App。
- 更换 Apple 账户/Team/Bundle ID 可能成为新 App 或触发访问变化，先导出迁移包；旧应用已过期时先尝试以原方式续签后导出。
- 卸载会删除应用沙盒；WebDAV/Files 外部备份是恢复依靠。Keychain 的保留和可访问性不作为迁移承诺。
- 容器路径变化时重新定位相对资源；已有绝对路径任务做显式迁移。备份恢复后失效的 security-scoped bookmark 要重新选取。
- WebDAV 密码由 Swift Keychain 存储，Rust 请求时短期使用；从 SharedPreferences 迁移成功并验证后清理旧值。accessibility 考虑首次解锁后的后台需求，不使用跨应用共享 access group。
- 备份的订阅 URL/插件配置可能含密钥；可选加密迁移包采用成熟认证加密和口令派生库，另列测试，不自造加密算法。

## 8. 自签用户体验与更新

设置页新增以下共享卡片，保留现有设置模式：

1. **安装与续签**：版本/build、Bundle ID、安装渠道、自签帮助、上次用户确认的续签时间、可选提醒。
2. **播放与系统控制**：后台播放说明、中断恢复、可用路由入口；隐藏 Android 通知渠道/电池优化。
3. **下载与文件**：默认沙盒目录、Files 导出、蜂窝下载、空间/缓存、后台任务状态。
4. **备份与迁移**：歌单备份、完整迁移、WebDAV、备份时间、更换账户/卸载前提示。
5. **版本与诊断**：检查更新、发行说明、下载页、脱敏日志导出。

签名有效期属于“尽力读取”：先验证系统可用信息与重签工具输出；若能可靠读取 profile 的 ExpirationDate，则本地显示；若信息缺失显示“未知”，允许用户记录日期，估算值明确标注。不以固定安装时间 + 7 天冒充真实有效期，不承诺枚举系统所有已安装自签 App。

本地提醒按用户授权安排，并在每次启动/续签后刷新。过期恢复说明应位于仓库/网页，独立于已过期 App；应用通知不承担唯一续签通道。

更新元数据包含版本、最低系统、格式兼容性、IPA 大小、SHA-256、release URL 与变更说明。HTTPS 获取，校验资产来源；如增加发布清单签名，使用与 Apple 安装签名独立的项目发布密钥。允许关闭检查，不静默安装。建议“先备份 → 下载 → 原账户/原 Bundle ID 覆盖重签 → 验证数据”，数据库升级做版本门控，不承诺任意降级兼容。

## 9. 构建、发布与诊断

规划交付脚本：`scripts/build-ios.sh`、`scripts/package-ios-unsigned.sh`、`scripts/check-ios-artifact.sh`；文档包括 `docs/IOS_BUILD.md`、`docs/IOS_SELF_SIGNING.md`、`docs/IOS_TEST_MATRIX.md`、`docs/IOS_RELEASE_CHECKLIST.md`。各项按对应阶段实施，当前状态如下。

实施进度：`build-ios.sh`、`check-ios-ffi.sh` 和 `IOS_BUILD.md` 已实现。本提交接入
`.github/workflows/ios-unsigned.yml`、`package-ios-unsigned.sh`/`ios_package.py`、Release
app hash 收据及 `IOS_SELF_SIGNING.md`。当前 CI 只产出用户测试 artifact，不自动发布
Release；首轮 GitHub Apple 构建及用户自签仍待执行。完整 entitlement/隐私/许可证审计、
模拟器运行门禁、完整设备矩阵和正式发布清单继续待办，不把基础封装检查当作全量发行验收。

Mac 构建骨架（集成完成后的预期命令，不代表当前仓库可执行）：

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --release --locked --target aarch64-apple-ios
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --release --locked --target aarch64-apple-ios-sim
# 构建脚本生成/集成静态 XCFramework 后：
flutter build ios --release --no-codesign
# 打包脚本将实际 Runner.app 置于 Payload/<App>.app，生成供用户重签的 IPA。
```

无签名 IPA 不是可直接安装的成品签名包，也不假设 `xcodebuild -exportArchive` 能在没有分发配置时导出正式分发包。以脚本组装并经真实重签安装验证的 IPA 为准。

构建流水线：固定依赖 → Rust 单测/Flutter 检查 → Apple 双 target 构建 → 模拟器集成 → Release 无签名构建 → IPA 结构/符号/entitlement 审计 → SHA-256/许可证 → 手动真机安装门禁 → 发布。

- 不在公共 CI 放用户 Apple 账户、p12、私钥和设备描述文件；个人签名步骤留在用户设备。
- 审查嵌套 framework、架构/最低系统、Info.plist、隐私清单及所用 required-reason APIs；禁用 Debug JIT 依赖，IPA 使用 Release AOT。
- 首发无额外 `.appex`，审计意外引入的付费 capability、开发团队硬编码和测试服务器地址。
- 保存构建来源 commit、依赖版本、Rust/Flutter 符号与 dSYM、体积和构建日志；验证脱离 Xcode/电脑也能启动 Release。
- 诊断区分安装签名失败、FFI 缺符号、启动失败、网络源故障、解码失败和系统挂起。导出日志先脱敏，原始 profile/凭据不进日志。

## 10. 分期执行与完成门槛

估算按熟悉项目的单名开发者、Mac/真机及时可用计算；为范围估算而非承诺日期。每个阶段拆分原子提交，完成后相关检查、审查 staged diff、提交且不自动 push。进入下一阶段不等于前阶段所有系统限制已经消失。

| 阶段 | 预计工作日 | 主要工作/涉及范围 | 完成门槛 |
| --- | --- | --- | --- |
| M0 基线与签名可行性 | 2–3 | 工具链、最低系统、依赖可复现；先用最小 Release 工程验证免费签名、音频后台所需配置；锁定支持工具版本 | 免费账户真机脱离调试启动；明确账户/系统限制；留存非敏感实验记录 |
| M1 iOS 工程与 Rust/FFI | 3–5 | `ios/`、Cargo staticlib、QuickJS Apple 构建、统一 FFI、XCFramework、构建脚本 | 真机 + ARM 模拟器启动，Release 全部活动 ABI 符号可调用，无 renderer feature；Android 构建回归 |
| M2 播放与歌词闭环 | 4–6 | 播放会话、Now Playing、媒体控制、代理、MV、歌词性能 | 本地/直连/解密源至少各一次 30 分钟锁屏与换曲；中断/路由/seek 通过；歌词行为矩阵 |
| M3 文件、插件与迁移 | 3–5 | documents/share、沙盒、插件导入、Keychain、兼容备份与完整迁移包 | Files 导入导出，Android→iOS 备份兼容，改 Bundle ID 后导入恢复，取消/失败无数据破坏 |
| M4 下载生命周期 | 4–7 | URLSession、Rust 状态规则、任务账本、分级后台资格、解密后处理 | 挂起/回收/强退/恢复用例区分通过；直连后台任务可完成，受限任务真实显示等待；文件完整性通过 |
| M5 设置与 iOS 体验 | 2–4 | 能力开关、设置卡片、签名信息/提醒、iPad、安全区/手势/无障碍、更新检查 | 无 Android 专属失效入口；未知签名期限正确展示；系统弹窗取消不报崩溃 |
| M6 自签发行验收 | 3–5 + 日历等待 | 两种工具安装/续签、覆盖升级、数据保留、发布脚本/文档、崩溃符号 | 至少一个真实 7 天周期观察，过期→续签→打开恢复通过；首发必做矩阵全部关闭 |

合计约 **21–35 个开发工作日**；真实签名到期观察至少跨 7 个日历日，可从 M0 开始持续进行。没有 Mac 或真机时可继续共用代码/文档工作，但 Apple 编译、签名和生命周期验证保持待办，不以 Windows 测试结果代替。

关键依赖：M0 → M1 → M2；M1 → M3 → M4；M2/M3/M4 → M5 → M6。若下载或迁移范围延后，发布命名为预览版并公开待办，而不是把部分迁移称为完成。

### 推荐原子提交序列

1. iOS shell 与固定依赖接入；2. Rust Apple 静态库/统一加载器及测试；3. iOS 音频会话/系统控制；4. 流媒体兼容修复；5. Files/分享；6. 沙盒路径迁移；7. Keychain；8. 完整备份格式及兼容测试；9. 后台传输桥；10. Rust 下载状态机及恢复测试；11. iOS 设置/续签提示；12. IPA 发布与安装手册。实际根据共享接口和测试边界调整，避免提交尚未通过的半套变更。

## 11. 验证矩阵与发布门禁

### 自动化

- `cargo test --manifest-path rust/Cargo.toml --workspace --locked`；Apple target 编译/ABI/Release 符号测试；QuickJS 插件、代理 Range、解密与下载后处理测试。
- `flutter analyze`、`flutter test`；沿用 `backup_v3_test.dart`、`download_service_test.dart`、`download_integrity_test.dart`、`download_postprocess_test.dart`、`download_directory_picker_test.dart`、`download_tags_ffi_test.dart`、`lazy_plugin_bridge_test.dart` 等，先建立真实基线，新增失败与既有失败分开登记。
- 新增平台加载器、能力矩阵、iOS 无 Android 入口、MethodChannel 取消/异常、签名有效期未知、相对路径迁移和新备份格式测试。
- Swift 后台 delegate/任务恢复单测，模拟重复/乱序事件、后台唤醒时 Flutter 尚未就绪、后处理被中断。
- Android 至少保留构建与现有播放/歌词/下载/备份回归，公共代码修改必须双端检查。

### 真机必测

| 维度 | 最小覆盖 |
| --- | --- |
| 设备/系统 | 实际最低支持版本、当前稳定版；至少一台较旧 iPhone、一台高刷新 iPhone；iPad 若首发宣称支持则真机覆盖 |
| 安装身份 | 首装、同账户续签、同 Bundle ID 升级、更换 ID 的迁移、卸载后恢复；脱离调试器运行 |
| 期限 | 第 5～6 天提示、真实 profile 到期、续签失败排障、过期后电脑续签恢复；不是仅修改设备时钟 |
| 播放 | 本地/HTTP(S)/带鉴权/解密流，锁屏 30 分钟和 2 小时长测、自动换曲、暂停后恢复、MV 互斥 |
| 系统事件 | 来电/Siri/耳机插拔/蓝牙断连、Home、锁屏、低电量、内存回收、用户强退、重启后首次解锁 |
| 网络 | Wi-Fi↔蜂窝、离线、弱网、URL 过期、LAN WebDAV、TLS 失败、代理 Range、CDN 重定向 |
| 下载 | 直连后台、加密后处理、空间不足、权限撤销、重复回调、取消、挂起/重启恢复、标签与歌词校验 |
| 文件与数据 | Files/iCloud Drive 提供器、外部文件离线、iPad 分享、损坏/超大备份、v1/v2/v3、完整包、敏感信息排除 |
| UX | 大字体/VoiceOver、深浅色、手势分页保持状态、首启无多余权限、拒绝通知后核心功能照常使用 |

每条记录 build/commit、设备/OS、签名工具、步骤、预期/实测、脱敏日志/截图、通过或待解决。首发需：必做项通过、无数据损坏缺陷、续签/更新可复现、限制在 UI 与文档一致、产物可以由新用户独立签名安装。

性能门槛在 M0/M2 收集硬件基线后数值化：冷启动、首声 p50/p95、歌词帧时间、内存增长、长播电量、IPA 大小。不把 Android 历史文档或模拟器数字当 iOS 实测。

## 12. 风险与开工清单

| 风险 | 应对与决策点 |
| --- | --- |
| 缺 Mac/真机、工具链最低系统变化 | M0 确认可用环境；托管 Mac 只解决构建，不替代硬件验收 |
| QuickJS/C ABI 或静态符号问题 | M1 先最小 FFI + 插件调用探针，再搬全链路；Release 测试前置 |
| 免费 profile/capability 或工具策略改变 | 每次发布重新核对；首发仅主 App，保留 Xcode 基准路径 |
| 用户忘记续签导致过期 | 第 5～6 天可选提醒 + 站外手册 + 覆盖续签；不让到期 App 承担恢复引导 |
| 背景挂起导致代理/下载中断 | 音频场景真机验证；URLSession 仅接适格直连任务；受限任务持久化等待 |
| 重签改 ID/卸载导致资料丢失 | 完整备份、路径相对化、覆盖安装说明，M3/M6 专项验证 |
| 私密信息外泄 | Keychain、脱敏日志、备份敏感项提示，CI/IPA 凭据扫描 |
| Android 回归/迁移范围失控 | 共用接口测试、按原子提交推进；性能/功能未验收项持续列账 |

开工默认值：单 App、iPhone 优先兼容 iPad、最低系统暂定 15.0、Sideloadly 首选/Xcode 基准、无签名 Release IPA、无音源预装、原视觉系统、前台下载先通再分级后台。

2026-09-13 已确认无本地 Mac，计划采用 GitHub 托管 macOS 构建；M0 继续确认仓库与首跑
实际工具版本、iPhone/iPad 型号与系统、Intel 模拟器需求、签名工具版本及后续发布资产位置。

## 13. 来源与本次验证说明

2026-09-12 查阅：

1. [Apple：会员比较与 Personal Team 限制](https://developer.apple.com/support/compare-memberships/) — 本计划 7 天、App ID/设备/App 限额依据。
2. [Apple：iOS Supported capabilities](https://developer.apple.com/help/account/reference/supported-capabilities-ios) — 发布前按账户类型逐项复核，不把系统 API 与付费 entitlement 混为一谈。
3. [Apple：Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background) — 后台进程、delegate、临时文件、session 恢复、自动重定向等限制；通过官方 Markdown 正文查阅。
4. [Flutter：iOS C interop / static linking](https://docs.flutter.dev/platform-integration/ios/c-interop) — 静态链接及 FFI 进程符号加载依据。
5. [Sideloadly 官网](https://sideloadly.io/) — 免费账户、周期与刷新机制；其说明不替代本项目 IPA 实测。
6. [AltStore Classic 帮助](https://faq.altstore.io/altstore-classic/your-altstore) — 本次请求返回 HTTP 403，相关安装/刷新细则留待人工查阅与验收，不视为已核验。

本次工具环境未提供 fast-context 搜索，仓库审计使用文件读取和 `rg`。本次仅新增工作计划与文档入口；未新增 iOS 工程、未构建 IPA、未执行 Apple 真机/签名测试。文档静态检查通过不等于 iOS 功能验收通过。
