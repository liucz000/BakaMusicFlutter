# 本地音乐正式开发进度

## 2026-10-12：底层依赖迁移 P0 门禁

对应已有插件 HTTP 播放/下载与原文件解码发布门槛：reqwest 0.13.5 接入共享 TLS 客户端，保留公共根、证书与主机名校验；QuickJS-NG 0.16.2 / rquickjs 0.14.0、Symphonia 0.6.1 与 JNI 0.22.4 已移植原补丁和接口，原报告 FLAC 全曲 PCM 与 FFmpeg 一致。Rust 工作区单元测试 490 项（1 ignored）、Flutter 定向 12 项、Windows/Android 双 ABI release 库和双 ABI APK 构建通过；完整 FFI Android 双 ABI 编译与 ELF/包内库校验通过。未安装 APK，不修改本地播放来源或 UI。进度与验证见 docs/NATIVE_DEPENDENCY_MIGRATION.md，不以主机/打包通过代替设备/Apple 验证，不关闭全部 P0 矩阵或前轮全量测试待办。

## 2026-10-11：P0 发布构建入口修复

对应已有原文件播放发布门槛：修复 ARM64 批处理忽略已配置新版 Flutter、在原生编译后才因旧 Dart 失败的问题；统一 SDK 选择与前置校验，替换三处 Rust 弃用原子 API。不修改播放器、队列、原文件身份或 UI，不扩展 P0。Rust core/local-library/FFI 420 项、Flutter SDK/音频依赖 8 项回归通过，原 ARM64 release 批处理实际打包成功（20.1 MB），相关弃用警告消失。未安装该包，本轮不新增设备播放或 Apple 证据，不关闭上一轮全量测试的已知失败。

## 2026-10-11：依赖升级后的原文件播放 P0 回归

本轮对应已有原文件播放与浏览/共享集合门槛，不扩展 P0：Media3 升至 1.11.1，Android 构建链、Flutter/Rust 工具链及可兼容组件同步更新。继续保留 Rust 原 FD ALAC/大帧 FLAC 路径、歌曲来源身份、队列和封面缓存，不复制音乐、不以升级为由移除兼容补丁。未迁移的大版本与依赖约束见 docs/DEPENDENCY_UPGRADE.md，不能宣称全部组件已经最新。

主机：Flutter 3.47.7 全量 1551 通过、7 项此前已记录失败，含两项新增音频依赖一致性和三项转场回归文件；Rust 1.99 全量 574 通过、10 HTTP/网络相关失败，旧锁基线也有 6 失败，仍需稳定环境复验。原报告 FLAC 全曲 PCM_s24le 与 FFmpeg 独立哈希再次一致，Windows FFI 与 Android ARM64/x86_64 原生库、双 ABI release APK 构建通过。主机证据不替代设备/物理音频证据。

设备：Android 17/API 37 保留用户数据覆盖安装 0.2.0 / 构建 2001，确认运行 Media3 1.11.1；原 FLAC 暂停位置从 30749 ms 推进至 48203 ms，192 kHz 双声道 AudioTrack 正常，当前进程没有原缓冲不足/播放错误。保留 Rust FLAC 兼容链，不宣称平台 FLAC 解码器已修复，也不宣称 PCM16 AudioTrack 是硬件 24-bit bit-perfect。全 P0 原文件提供者、曲库浏览/刷新、完整 seek/后台等矩阵仍未全部关闭；Apple 新依赖/工具链运行另待验证。上述证据对应本提交。

## 2026-10-11：Android 本地大帧 FLAC 无法播放 P0 修复

- 对应冻结 P0 的已授权原文件播放门槛。真机 Android 17/API 37、2512BPNDAC、原安装 0.2.0/build 2001，在《歌姫失格 (feat. 初音ミク)》上复现进度停在约 360 ms、AudioTrack 反复暂停/恢复。原文件为 192 kHz、24 bit、双声道 FLAC，平均约 5520 kbps；不是按码率拒绝歌曲。系统 `c2.android.flac.decoder` 将请求的 74214 字节输入缓冲缩为 32768，实际报 `Buffer too small (32768 < 32815)`；没有进入正常持续播放。
- 实现与产品接线：沿现有 `BakaAlacDataSource`／JNI 原文件描述符通道扩展 Rust `AlacReader`，根据 FLAC STREAMINFO 识别大于 32768 字节或未知大小的帧，按需解码成可定位的虚拟 WAV。保留原采样率、双声道及 24-bit PCM，不复制原曲、不落地转码音乐、不经过在线解析／HTTP；已知小帧 FLAC、MP3、在线来源保留原路径。为保留既有 JNI/R8 接口，类名及模块名不另行重命名。
- 主机证据：新增纯 Rust 合成的 192 kHz／24-bit／16384-sample 大帧音频，验证逐样本一致、任意字节定位、提供器偏移／长度、未知帧长和截断失败；原 ALAC 16/24-bit 回归与小帧 FLAC／MP3 保持原路径通过。对用户授权原曲全量解码，以独立 FFmpeg `pcm_s24le` SHA-256 对照通过，样本和设备诊断仅保存在临时目录，不纳入 Git。
- 回归：最终 `cargo test --manifest-path rust/Cargo.toml -p baka-proxy --locked` 33 项通过、3 项外部样本跳过；外部原曲测试另行显式运行通过。Flutter `audio_compatibility`、`android_local_audio_source`、`android_original_music`、`local_playback` 四文件共 16 项通过，合计 50 项不重复计数的通过结果。Rust 格式与差异检查通过；严格 Clippy 被既有 `baka-crypto` 的 35 项 lint 阻断，本提交未改动该依赖，不将 Clippy 记为通过。
- 设备证据：NDK 29.0.14206865 ARM64 release 原生库及 `flutter build apk --debug --no-pub --target-platform android-arm64 --build-number=2001` 成功，四个既有 JNI 导出存在；APK 保留用户数据覆盖安装成功。首次交叉构建因根目录未读取 Rust linker 配置而误用 Windows linker，显式指定 Android NDK linker 后通过。相同原曲播放后暂停测得 51499 ms、125717 ms，重启后明确继续播放后暂停测得 177642 ms，最终到达 200413 ms；新进程无 `Buffer too small`／音频解码错误，未复现反复暂停/恢复，歌词随进度推进。说明原文件加载、持续播放及保存的后段定位已在本设备验证，并非主机测试冒充运行证据。
- 边界：adb 触摸注入被设备安全策略拒绝，未完成手势拖动进度条验收；未测量物理出声。AudioTrack 观察到 192 kHz 双声道、现有 Media3 PCM16 输出，Rust 解码保持 24-bit 不等于设备 bit-perfect 24-bit 输出。设备原曲、诊断及开发 VM 服务信息不入库；其他提供器、多声道、不同机型仍需专项设备验证，完整 P0 发布矩阵未关闭。以上证据对应本提交。

## 2026-10-11：保留效果的列表性能优化

共享歌单概览的封面候选改为按 position／rowid_index 的有界游标分页，仍选择原顺序中首个有效封面，不改变 32 条预算、不依赖 JSON1，也不迁移数据库。新增负位置、并列位置、跨页有效封面和无封面回归，确认既有 SQLite 索引使用位置范围且无需临时排序；歌单导入／备份／排序／同步／isolate 5 文件 16 项通过。

对应 P0 曲库浏览／当前歌曲定位流程：共享定位按钮不再逐条滚动通知扫描整个曲目列表，而是按当前歌曲身份复用位置，父组件更新（包括同 List 刷新／重排）时重新解析；队列重复歌曲继续优先采用实际播放下标。本地歌单概览和添加目标用当前枚举位置构造滚动标签，不再逐卡片 indexOf，保留原卡片、菜单、编辑器、字母排序和返回体验。

主机回归中 50000 首、10 次拖动的完整查找由 21 次降至 1 次；CurrentTrackLocator 与 LocalPlaylistsPage 共 45 项通过，包括同列表失效、远距离变高行、队列重复项、真实 WorkspaceShell、明暗／横竖屏和大字编辑器。全项目验证及现有失败见 docs/PERFORMANCE_OPTIMIZATION.md；不以 host 测试代替 Android 设备帧率／功耗证据，P0 设备验收仍待完成。

## 2026-10-11：本地封面持久复用，刷新／字母跳转不清空视口

本次修正 P0 音乐页浏览体验：下拉刷新原先先清空歌曲和已读分页，封面行销毁后重新等待 FFI；跨滚动没有资产封面结果复用，共享图片组件又经过最多 72 项的字节 Future 缓存。Rust 虽已按图片内容落盘，但总量达到 64 MiB 后会淘汰旧图，并且每次 resolveArtwork 都重新解析音频标签。

- Rust 为已提取封面保存持久引用，以来源身份、实际原文件大小和修改时间为键，映射到既有 SHA-256 图片文件。路径和 Android 原文档均先执行已有来源／绑定检查，再读取封面引用；引用只接受有界的纯哈希图片文件名。跨文件打开／进程重新启动可以复用，不需要重新读音乐标签。原文件变化、引用损坏或图片文件丢失会重新提取；没有可靠文件时间时不建立持久引用。图片仍执行既有格式、4 MiB、4096 像素和解码预算，缓存写入故障不阻断播放。
- 按用户要求移除本地封面磁盘的 64 MiB 自动淘汰；同一图片继续内容去重，文件保存在曲库 artwork 目录，不修改或复制音乐原文件。磁盘图片与引用保留到应用数据被清理／卸载，不宣称保存到内存永不释放；旧文件变化后的引用／图片本次不自动清理，磁盘占用可能随曲库和封面修改增长。此策略不改变远程封面、通知发布临时文件或内存字节缓存的预算与工作区许可规则。
- Flutter 只缓存库会话内资产的封面解析结果与进行中请求，按资产观察值和标签版本失效。已完成结果同步交给重建的歌曲行；同资产换版本期间保留旧封面到新结果到达，不把旧封面留给另一首或离线／禁用行。相同资产的并发行只发一次解析请求，失败可重试。集合首曲封面复用同一解析结果。
- 共享 TrackArtwork 的本地 URI 直接使用 Flutter 文件图片／解码缓存，避免字节 Future 的等待帧；线上路径仍走既有许可、请求和字节缓存。下拉及同来源版本刷新保留当前歌曲树和滚动位置，按 50 项有界批次重取已经浏览的分页后一次替换；未浏览的部分仍懒加载。换来源／筛选保持原隔离规则，不把旧来源图片串入新列表。

主机验证：Rust `cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib -- --test-threads=1` 54 项通过，新增超过旧磁盘限额不淘汰封面、持久引用／损坏引用／丢图修复和原文件变化回归。`cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功并更新忽略的 Windows 测试 DLL；原生测试只有 video_download 两项既有未使用测试辅助函数警告。

Flutter 两组共 100 项通过：第一组十文件（track_artwork_file、local_track_artwork、artwork_cache、local_track_list、local_music_view、local_library_overview、local_artists_page、local_albums_page、local_folders_page、local_collection_detail）81 项；第二组五文件（workspace_artwork_transport、local_artwork_resolver、media_artwork_publisher、local_playback、local_directory_import）19 项。新增实图片解码缓存首帧、重建／并发／版本更新、刷新期间行元素保留、120 首索引在第 80 首往返 A–Z 后刷新仍保持位置且每资产仅一次封面解析；同时覆盖共享集合、浅深横竖屏搜索、在线许可／取消／缓存代次和本地原文件播放。八个变更／新增 Dart 文件分析无问题，格式和 diff 检查通过。初轮测试补正了真实文件 I/O 的测试区、Windows URI 文件路径规范化及 widget binding 与 HTTP 测试分文件隔离，修正后整组重新通过。

本提交未构建／安装新 APK，未增加 Android 真机快速拖动帧率、冷启动封面或实际提供者更新证据。首次读取尚未提取的封面与被内存解码缓存回收后的图片仍需要本地读取／解码；不靠全曲库图片常驻内存来宣称消除所有加载时延。P0 设备矩阵仍待验。

辅助关卡说明：verify-change／verify-security 脚本受用户目录 Node ESM 配置及 CommonJS 辅助导出不兼容影响，未产生有效扫描报告；不以此宣称自动安全扫描通过。已人工复核变更／文档同步、来源校验前置、缓存路径与有界引用读取，并以越界引用拒绝回归覆盖该边界。

## 2026-10-11：扫描入库前验证音频内容

本次修正 P0 原文件扫描／找歌门槛：目录此前仅凭扩展名入库；文档来源此前会接受仅有音频容器头的文件，导致非音乐或坏文件成为歌曲候选。

- 普通目录、Android 文档树和单文档导入统一由 Rust 验证可读音频属性（正时长、采样率、声道与音频数据证据），不再用扩展名或 metadata 的 parsed 状态直接确认歌曲。FLAC 另检查元数据块之后的帧同步头，排除只有 STREAMINFO 或伪造尾部的文件，也不以四舍五入到零的低音频码率误拒有效 FLAC。跳过空文件、伪装音频扩展名的文本、仅有容器头、隐藏文件及封面／歌词／视频名称；无标签的有效音频仍可入库，大标签导致标签读取超预算也不否定已验证的音频。
- 普通目录每次最多验证八个候选，单文件读取沿用 8 MiB／16,384 次操作上限，标签丰富阶段保持独立。扫描结果 imported 只累计通过验证的音频，拒绝项归入 skipped；实际混合目录回归中六个文件仅收录一首。
- 目录提交前核对当前路径与已打开原文件的类型、大小及修改时间，拒绝扫描途中消失／变化的候选；数据库写入失败后的重试重新验证，不把已消失文件创建为新的“文件缺失”歌曲。保留中断／取消／失权不标记未见歌曲缺失的规则；不复制或修改音乐原文件。
- 本次不删除旧库资产或进行历史清库迁移。既有真正离线／缺失歌曲、收藏、歌单和历史兼容导入继续保留，旧版本误收录项不会因本修复自动删除。验证是有界音频结构准入，不等于完整解码全曲或所有格式均可播放；无法取得有效音频证据的格式不会仅凭后缀入库。

主机验证：`cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib -- --test-threads=1` 53 项及 `cargo test --manifest-path rust/Cargo.toml -p baka-local-library` 67 项通过，覆盖坏文件、无标签 WAV、FLAC 空帧／伪帧、MP3、文档树过滤、单文档拒绝、失效路径、SQL 重试、收藏／歌单和离线身份保持。`cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功并更新忽略的 Windows 测试 DLL；Rust 测试仅有 video_download 的两项既有未使用辅助函数警告。

Flutter `flutter test --no-pub` 运行 local_directory_import、local_import_controller、local_music_session、android_local_music_runtime、android_document_tree、android_original_music、document_tree_library、local_playback、local_listen_recovery、local_audio_metadata 共十文件 33 项通过；扫描／生命周期夹具改用真实音频，明确断言仅收录有效文件及真实音频属性。四个变更 Dart 文件分析无问题，Dart 格式、cargo fmt 和差异检查通过。本提交未构建／安装新的 APK，也未增加 Android 实际提供者、外置卷或设备扫描证据；P0 完整设备矩阵仍待验。

当前四页采用 **首页 / 音乐 / 音乐库 / 设置**：内容、共享 UI、参考源码依据、验证边界见 [四页产品设计与交付记录](UI_REDESIGN.md)。本次移除歌曲页来源/收藏 MD3 筛选框，音乐库共用在线收藏/历史/统计/歌单布局，分类卡片读取首曲封面；P0 发布门槛仍未全部关闭。下方旧页面名称与切片为历史记录，以当前设计为准。

更新：2026-09-29。产品定义见 [DESIGN.md](DESIGN.md)。本文件区分已落地模块与用户可用功能，不以设计原型替代实现。

当前 P0 总进度、未完成门槛及收尾顺序见 [P0_STATUS.md](P0_STATUS.md)。下方切片按历史记录保留，早期“待完成”描述不代表最新状态。

## Android 原文件 ALAC 解码接线（2026-10-09）

- 对应 P0 条件：已授权的本地原文件应通过同一播放器播放，不复制音乐、不通过转码缓存替代来源；本次补齐 Android ALAC 的 Rust 解码接线，不扩大 P0 范围或宣称发布门槛已关闭。
- 实现：just_audio 的 BakaAlacDataSource 仅对 file/content 来源探测，复用系统授权的文件描述符、起始偏移和长度；JNI 复制描述符并管理解码句柄，Rust AlacReader 按需提供可定位的虚拟 WAV 字节。网络来源、其他编码和不可定位提供器继续走原平台数据源，不引入音乐复制兜底。来源不可用或 ALAC 解码异常交由原播放错误链处理。
- 依赖与隔离：Symphonia 开启 alac/isomp4，原 FLAC 路径显式注册 FlacReader；Android JNI 成为正常播放依赖，native-lyric-renderer 仍为非默认归档功能。R8 保留 ALAC native 方法对应的类名与方法名。
- 校验音频：tests/fixtures/alac 的 16 bit / 44.1 kHz 与 24 bit / 48 kHz 双声道 M4A 用于 PCM SHA-256 校验；本轮用独立 FFmpeg 解码复核字节长度与 expected.json 的哈希均一致。测试覆盖连续解码、任意字节定位、头部/EOF、提供器偏移/长度、无效长度和非 ALAC 保持原路径。
- 本轮验证：cargo test --locked -p baka-proxy 共 31 项通过、2 项外部 FLAC/Vorbis 样本测试跳过；cargo check --locked -p baka-ffi --target aarch64-linux-android --target x86_64-linux-android 通过；cargo fmt --all -- --check 通过。NDK 29.0.14206865 llvm-nm 确认现有两架构库各有 4 个 ALAC JNI 导出。上一轮当前工作区 release APK 构建已通过，非本轮重建原生库或安装运行证据。
- 边界：未做 Android 真机/模拟器 ALAC 播放、拖动定位、来源撤销或后台播放验证；其他位深/多声道、损坏文件与不同文件提供器仍需专项验证。此接线不代表 bit-perfect 设备输出，也不代表 AC-4 解码已实现。AC-4 草案与原始会话文档不纳入此功能提交。

## 当前交付边界

- **已实现 / 主机已验证**：Rust 工作区策略、设备偏好与部分网络准入；Rust 分批目录扫描、独立 SQLite v9 资产/标签/收藏/普通歌单及分类索引存储、来源代际及文件解析；Flutter 曲目列表、基础搜索、当前来源收藏筛选、跨来源收藏总览与播放器接线，支持收藏/收藏搜索结果整单快照播放（切片 53）。Android 正式入口现以原目录扫描为主（切片 32），旧单文件托管副本仍可恢复；本地收藏与播放器/通知栏共用 native 状态（切片 39）；普通歌单基础管理、跨来源曲目引用和单曲播放已接线（切片 40），上移/下移排序已接线（切片 52）；Android 歌单整单快照播放已接共享队列（切片 41）；本地队列静默恢复及点击播放时惰性重绑定已接线（切片 42）。
- **默认本地入口**：普通 Android 已默认本地，以“首页 / 音乐 / 音乐库 / 设置”组织内容；按需创建、保留页面状态，共享播放器与队列。五次关于版本激活及确认后解锁在线；当前内容和设备验收边界见 UI_REDESIGN.md。
- **用户确认**：2026-09-21 用户确认 Android 修复版已实际出声；该证据对应单文件副本播放，不扩大为新目录入口、全格式或重启/后台验收。
- **待完成**：普通 Android 默认入口已替换；完整迁移与外部入口矩阵、全链网络隔离、拖动排序、播放上下文书签、冷启动设备验收和本地备份仍有缺口；搜索尚缺歌词全文等高级索引。播放时内嵌封面提取/展示链路已接线（切片 33，设备待验证）；曲库封面批量补全、目录封面仍待交付；同名侧车/内嵌富歌词接线及真实曲库对照已推进（切片 34/35），设备渲染、完整 parity 和歌词覆盖层仍待完成。
- **待设备验证**：新 Android 原目录扫描、权限撤销/外置卷移除、进程重启恢复、后台行为；iOS 文件权限及出声闭环仍待验证。host 测试和 APK 安装不替代设备运行证明。

## 切片 1：工作区策略与持久化基础

状态：模块实现完成，专项主机验证通过（`b9c94c0`）。**尚未接入应用启动、导航壳层或实际网络传输；现有 App 行为保持不变。**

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
| 全请求链隔离与惰性启动 | 部分模块已实现（切片 2/3）；生产启动、插件生命周期、Dart/其他 Rust HTTP、音频播放器、系统下载、封面、备份、分享深链仍待接线 |
| 本地资产库与导入 | Rust 批次/身份规则与独立 SQLite 存储已实现（切片 7/8）；批次 FFI/Dart 服务已接（切片 9）；平台授权/枚举、标签/搜索索引和真实导入 UI 待接 |
| 最短播放闭环 | 待实现：LocalMediaResolver、实际本地播放、收藏/重启恢复、侧车歌词 |
| 本地壳层与隐藏入口 | 待实现：共享组件的听听/曲库/歌单/设置、关于页七次激活、分段切换与留栈 |
| 日用交互 | 待实现：本地搜索、专辑/艺术家/文件夹、失联恢复、导入收件箱 |
| 差异化体验 | 待实现：唱片书签、听一会、可解释重逢、智能歌单、整理撤销 |
| 跨平台验收 | 待执行：网络观测、导航帧、规模/性能、无障碍、Android/iOS 真机 |

不提前将 `main` 切为纯本地壳，避免在资产库和播放闭环尚缺失时交付空界面。后续启动/导航变更必须运行项目规定的三个转场专项测试。本切片未修改 iOS 平台代码、链接清单或签名流程；Apple 构建、真机及续签状态不作新增完成声明。

## 切片 2：工作区优先的空引擎启动入口

状态：模块已实现、主机验证通过（`dad4e4b`）；**生产 `main` 待接线，全应用请求隔离尚未完成**。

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

## 切片 3：native 插件 HTTP 工作区隔离

状态：以下 native 传输已接线并完成主机验证（`253dbc7`）；**不是全应用本地模式交付**。

### 实现范围

- `WorkspaceTransport` 将既有 Rust `Workspace` 与请求登记放在同一个 engine-scoped 锁中，不在 Dart/JS 复制转移规则；FFI `__workspace` 与插件运行时共享同一实例，包括 engine 初始 source、后续恢复/惰性插件和更新校验运行时。
- 首个有效工作区协议命令开启 managed enforcement；`snapshot` 阶段即关闭未恢复策略的请求。未调用工作区协议的 legacy 引擎保持既有行为，错误协议不隐式切换模式；这是迁移兼容边界，不是默认全 App 隔离。
- 已接入 axios、LX callback HTTP、LX 媒体 URL probe、LX 更新源码下载。请求执行前取得 capability permit，结果返回前校验同一个 permit。关闭准入时连 HTTP client 都不构造；probe 的策略错误标记为不可重试。
- 策略提交使许可失效时，唤醒/取消已登记的 `Abortable`，丢弃响应体；重新在线不复活旧请求。请求持有者释放后弱引用在下一次登记/命令时清理，不保留已完成任务的强引用。
- redirect 回调复查实时准入；重新发出的请求也重新准入。`prepare` 和只改启动偏好不会取消有效请求。不同引擎相互隔离。

### 验证记录

- `cargo test -p baka-plugin-host --lib --test axios_compat --test lx_http --test lx_network --test lx_background --test lx_lifecycle --test concurrent_entries --manifest-path rust/Cargo.toml`：65 项通过（45 unit + 20 integration），其中新增 7 项；全部采用本机/离线 fixture。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过；旧 host DLL 备份到忽略目录 `artifacts/workspace-transport/` 后更新测试 DLL，不提交二进制。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：134 项通过，1 项既有在线 smoke test 按原 ignore 跳过；继续使用串行方式，不声明既有并行挂起问题已解决。
- 新增 `workspace_plugin_transport_test.dart`，通过实际 C ABI + QuickJS + 本机 HTTP server，分别验证 axios / LX HTTP 的在线重定向成功、本地及重复请求接收数为 0、响应体悬挂时切本地取消、立即重进在线仍返回旧任务取消、新任务可完成。
- `flutter test --no-pub test/workspace_plugin_transport_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/workspace_service_test.dart test/workspace_native_bridge_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：50 项通过。
- `flutter analyze --no-pub lib/rust/bridge.dart lib/services/workspace_service.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/workspace_plugin_transport_test.dart`：零问题。首轮测试已修正 LX 原始响应为 hex 的断言，并移除多余非空断言；Rust 首轮构建修正 feature 未启用的 poll 宏调用和字段更名遗漏后重跑，没有新增 ignore 或取消断言。

### 待接线与下一步

- 本切片保证 native **HTTP 操作**的准入/取消/返回前校验，不等同整个插件方法、更新提交或 Flutter cache/数据库写入的事务屏障。插件定时器尚未停止；它们在本地发起的上述 HTTP 会被关闭，但重新在线后的旧插件任务生命周期还需单独处理。
- `WorkspaceService.operational` 的故障状态仍需协调关闭 native 生产者；持久化/响应丢失异常路径应随生产接线一并验证，不能仅凭 native 策略快照开启服务。
- 下一片先完成上述生产者生命周期与故障关闭，再接 Dart 插件 URL 下载/订阅展开、封面、下载、播放器/代理/视频/云库等独立通道；保留配置，不先切换到空本地壳。
- 之后推进 Rust 独立本地资产库、稳定 ID、分批导入与索引、LocalMediaResolver 和实际播放闭环；当前仍为待实现。
- 无 Android/iOS 真机、系统网络抓包、Apple 构建或平台后台任务证明。

## 切片 4：协调失败时的 native 故障关闭

状态：已实现，主机验证通过（`4d7d8b0`）；生产入口/完整生命周期仍待接线。

- Rust 工作区协议新增严格、幂等的 `fault` 命令与仅内存 `faulted` 状态；不改设备偏好，不依赖 revision/epoch 自增，即使计数器耗尽也关闭准入。同一引擎中没有复活故障状态的命令，重建 Dart owner 也保持关闭。
- 协调提交结果失败时，`WorkspaceService` 先关闭 Dart 准入，再等待 native fault；响应丢失最多重试一次。保留原始操作异常，通过 `nativeFaultConfirmed` 区分“native 已确认关闭”和“Dart 已故障但 native 关闭未确认”，不把 FFI 通道失效当作取消成功。
- 已共享的 native 传输自动取消在途请求并禁止新请求；真实 C ABI + QuickJS + 本机 HTTP 测试同时挂起 axios/LX 响应体，注入提交/快照故障后两者取消，后续请求接收数不增加。
- 覆盖故障前后许可、原偏好保留、故障响应丢失重试、更换 owner、关闭通道本身失败的负面用例。

验证：
- `cargo test -p baka-core --manifest-path rust/Cargo.toml`：24 项通过。
- `cargo test -p baka-plugin-host --lib --manifest-path rust/Cargo.toml`：46 项通过。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过；host DLL 更新，旧文件放忽略目录 `artifacts/workspace-fault/`。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：134 项通过，1 项既有 ignore。
- `flutter test --no-pub --concurrency=1 test/workspace_fault_transport_test.dart test/workspace_service_test.dart test/workspace_plugin_transport_test.dart test/workspace_native_bridge_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：31 项通过；定向 analyze 零问题。
- 首轮 Flutter 默认并行批次中 fault transport（5 秒）和 lazy plugin（30 秒）超时；fault transport 原样单独重跑通过，原样串行全量通过。并行挂起原因仍待定位，没有放宽超时/忽略测试，也不声明并行稳定性已验证。
- 未改导航/主题，本片未运行转场专项；无 Android/iOS 真机证据。

下一步：补齐 remember-online 启动的“偏好写盘确认前禁止 native 请求”窗口，随后继续插件生命周期、Dart 独立通道与应用结果写入屏障。当前 `fault` 是协调失败的关闭手段，不替代启动确认屏障或同步 dispose 生命周期。

## 切片 5：启动写盘确认前关闭 native 准入

状态：实现完成，专项主机验证通过（`b434c14`）；**生产 `main` 仍待接线，全请求链隔离未完成**。

- `ensureCore()` 在 worker isolate 内创建空引擎后立即通过工作区 snapshot 启用 native 关闭策略，再发布 bridge；即便设备偏好还未开始读取，已有 native 插件 HTTP 入口也保持关闭。初始化协议失败会释放引擎。
- Rust 增加 `restoreDeferred` / `activateRestored(revision)`：恢复目标模式但保持 `activationPending`，设备偏好写盘成功后才确认激活；未确认时不发许可、不提交普通模式变更。恢复/确认同处共享 native 锁，确认对相同 revision 幂等；故障引擎和过期 revision 保持关闭。
- `WorkspaceService.restore()` 使用两阶段启动。写盘失败保持 dormant，重试复用已有 native 状态而非重复恢复。激活响应丢失触发上一片 native fault，不遗留无可用 owner 的在线引擎。覆盖写盘等待中 dispose 和激活响应返回时 dispose 两个窗口。
- 新瞬态字段不写入设备偏好/备份；既有直接 `restore` 命令保留给底层兼容调用，生产工作区入口使用 service 的 deferred 流程。已有 legacy `ensure` / `main` 不据此成为纯本地启动。
- 实际 C ABI / QuickJS / 本机 HTTP 验证：尚未建立 owner、在线偏好写盘等待中、写盘失败后的 HTTP 接收数均为 0；写盘重试成功并完成确认后请求正常返回。仍不替代系统级网络观测。

验证：
- `cargo test -p baka-core --manifest-path rust/Cargo.toml`：26 项通过。
- `cargo test -p baka-plugin-host --lib --manifest-path rust/Cargo.toml`：46 项通过。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过；host DLL 更新，旧文件在忽略目录 `artifacts/workspace-startup-admission/`。
- `flutter analyze --no-pub lib/services/workspace_service.dart lib/rust/bridge.dart test/workspace_service_test.dart test/workspace_startup_admission_test.dart`：零问题。
- `flutter test --no-pub --concurrency=1 test/workspace_startup_admission_test.dart test/workspace_service_test.dart test/workspace_fault_transport_test.dart test/workspace_plugin_transport_test.dart test/workspace_native_bridge_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：59 项通过，含三个规定转场专项。
- FFI 串行全量首轮在既有 `concurrent_ffi_results_remain_isolated_across_threads` 挂起，约 77 秒后停止该测试进程；该用例单独重跑 0.03 秒通过。随后全量出现 `source_resolution_is_independent_of_metadata_and_times_out_after_three_seconds` 的 `<4 秒` 时序断言失败（133 通过、1 失败、1 既有 ignore）；该用例原样单独重跑通过（整项 4.51 秒，含 metadata 等待）。未修改这两个用例、放宽断言或新增 ignore；单测内并发问题在串行 runner 下也可能出现，排查项不再仅限“runner 并行”。

后续优先项：插件激活/卸载与定时器生命周期；Dart 插件 URL/订阅下载等独立请求通道；应用级结果写入屏障；随后 Rust 本地资产导入、索引和播放闭环。无新增 Android/iOS 真机、Apple 构建或后台验证声明。

FFI 最终原样全量重跑：`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`，134 项通过、1 项既有 ignore（26.07 秒）。保留上面的挂起与时序失败记录；这次通过不表示稳定性问题已解决。`git diff --check` 通过。

## 切片 6：Rust MV 大小探测工作区隔离

状态：实现完成，Rust 主机验证通过（`0283bf6`）；**生产启动、插件生命周期与视频全链隔离仍待接线**。

- `__mvProbeSize` 接收当前引擎共享的 `WorkspaceTransport`，实际 HTTP 部分用 `Stream` 许可包裹；HEAD、重定向和 Range GET 回退属于同一个任务代际，返回前校验许可。
- 未恢复/本地状态下，在构造 HTTP client 前关闭准入。切本地或 fault 取消在途探测；立即重进在线也不复活旧探测，不将取消降级为 `unknown` 后继续回退请求。
- 重定向和 HEAD→GET 回退额外复查准入，保留原来的超时、请求头、大小解析及不下载完整视频正文的行为。未启用工作区协议的 legacy 引擎保持兼容。
- 已有 size 和可直接识别的流媒体信息仍可本地计算，不申请网络许可。此例外仅执行元数据计算，无 HTTP。
- 此片先闭合已定位的独立 MV 探测通道；没有完成插件激活/卸载、定时器、视频源解析任务级屏障、视频下载或播放器内部请求隔离。未修改 `main` 或宣称本地产品可用。

验证：
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml video_request::tests -- --test-threads=1`：9 项通过，其中新增 3 项本机 HTTP 测试。
- 新测试覆盖未恢复/本地拒绝且监听器无连接、无网络元数据计算、HEAD 等待响应时切本地并立即重进在线、fault 取消且不发 GET 回退、在线重定向与 Range 回退成功。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：137 项通过、1 项既有 ignore（26.40 秒）。此前记录的偶发挂起/时序问题仍保留，不以本次通过宣称已修复。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过。未更新 Flutter host 测试 DLL、未新增 Flutter C ABI 运行证据。
- `git diff --check` 通过；未改导航/主题，本片未运行转场专项。没有 Android/iOS 真机、网络抓包或后台任务证明。

下一步：继续插件激活/卸载与定时器生命周期、Dart 独立请求通道、应用结果写入屏障；再推进 Rust 本地资产导入、索引与实际播放闭环。

## 切片 7：本地资产导入领域规则

状态：`baka-core::local_library` 纯领域模块完成，主机单测通过（`fb6e547`）。**没有数据库写入、目录枚举、真实导入 UI 或实际播放接线，不是用户可用的本地曲库。**

### 实现范围

- `Observation` / `Asset` / `AssetChange`：按来源 + 原样 locator 协调，重复扫描保留 asset/track 身份；变化仅生成技术字段刷新指令，不覆盖标签、收藏、用户修订或歌单。内容 URI 不伪装成本地路径，不折叠大小写或百分号编码。
- 新资源的 asset/track ID 由未来存储适配器分配；此模块仅检查非空且二者不同，不实现 UUID 生成、全库唯一性约束或跨路径搬家匹配。相同大小/标题不自动合并；mtime 缺失时保守标记元数据待补全。
- 单来源扫描状态机：运行、暂停、继续、取消、失败、完成；批次上限 256，来源/代际/序号校验，重复 locator、空非终结批次及计数溢出均在准备前拒绝。不按时长或体积自动排除 intro。
- `prepare → validate → 存储事务 → acknowledge`：准备不推进进度，写入失败可复用同一 pending 批次；不同 pending 内容、过期代际和重复确认被拦截。取消保留已确认进度、丢弃未提交批次，暂停保留 pending 并阻止提交。
- 只有成功完整枚举的最后一批可计划将未见资源标记失联；部分扫描、权限/枚举失败与取消不代表空目录，永不指示物理删文件。存储适配器仍须在同一个串行 owner 中执行 validate/事务/ack，持久化来源代际、批次序号和已见标记。
- 内存状态机不提供进程重启续扫或落盘保障；`committed` 是已提交 observation 数而非唯一曲目数。CUE 子曲、完整来源授权状态、标签补全任务、重连确认另行接入。

### 验证

- `cargo test -p baka-core --manifest-path rust/Cargo.toml`：40 项通过，新增 local_library 14 项，无跳过。
- `cargo clippy -p baka-core --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过。
- 覆盖重复扫描、字段刷新、资源重新出现、未知 mtime、跨来源/URI 身份冲突、独立 ID、准备重试、暂停/恢复、取消及迟到结果、完整枚举、失败、批次边界、计数溢出和 JSON 字段契约。
- `git diff --check` 通过。未改 FFI、Flutter、导航、主题或平台代码；未运行转场/设备专项，没有数据库/真实文件/真机验证声明。

### 下一步

先接 Rust 独立 `local_library.db`：迁移、UUID、来源代际和批次事务、分页查询、失联标记与重启恢复；随后接平台枚举/文件授权、批次 FFI、LocalMediaResolver 与真实本地播放。继续保留全请求隔离和插件生命周期待办，不提前替换生产 `main` 或在线壳层。

## 切片 8：Rust 独立本地资产数据库

状态：存储模块已实现，Windows 主机真实 SQLite 文件测试通过（`1a49ab2`）；**尚未接入 FFI、平台枚举、Flutter 或生产启动，不代表用户已经可以导入和播放。**

### 实现范围

- 新增 `baka-local-library` crate 承担 SQLite I/O；身份/批次规则继续复用 `baka-core::local_library`，保持 core 无 I/O。此处独立的是存储适配层，不迁移领域规则，也不复用现有 Dart 在线数据库。
- v1 建库事务包含 sources/assets/tracks/batches、外键、唯一约束和来源分页索引。校验 application ID/schema version；遇到其他应用已有表或未知版本返回错误，保留内容，不擅自迁移。后续升级迁移仍待增加。
- 来源、asset 和主 track 分配 UUID v4；同来源 + 原样 locator 重扫保留身份。物理资源与主曲目分表；目前每资源仅一个主曲目，CUE 多曲目后续扩展。
- `IMMEDIATE` 事务内统一读取代际、验证批次、协调资源、登记批次凭据、推进进度；最终成功完整枚举才标记未见资源失联。失败自动回滚，包括已插入资源/主曲目、已见标记和最终失联更新。
- 持久化 pause/resume/cancel/fail 状态，重开数据库可查询进度/继续已知批次序号；同代际同序号同内容重放幂等，内容不同拒绝。新扫描递增持久化代际，淘汰旧批次凭据，旧 owner 的迟到请求被拦截。
- 重启保留已入库资源、稳定 ID 和批次进度；平台枚举游标尚未实现。适配器若没有可靠续扫位置，应调用 `start_scan` 重新枚举，不将进程中断解释为扫描完成。
- 新增按来源/asset ID 的 keyset 分页，单页 1–256 条；含失联资源。当前并非分页快照，新插入 UUID 排序可能落在既有游标之前，UI 接线时需配合刷新/查询版本策略。
- SQLite 数值持久化采用非负 i64，超范围输入整批失败；不截断 u64。刷新只更新技术字段和标签待补全位，保留 track 的 metadata revision；尚无标签、收藏、FTS、删除/搬家或媒体字节访问实现。
- bundled SQLite 与 UUID 依赖仅接入新存储 crate，未加入生产 FFI 依赖/移动端链接。本轮不是 Apple/Android 构建验证。

### 验证

- Windows / Rust 1.93.1。
- `cargo test -p baka-local-library -p baka-core --manifest-path rust/Cargo.toml`：51 项通过（存储 10、core 41），无跳过；使用临时目录真实 DB 文件，不以 mock 替代事务。
- `cargo clippy -p baka-local-library -p baka-core --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过。
- 覆盖重开/重扫身份、最终批次重放、内容冲突、事务中途与最终 checkpoint 写入失败回滚、重启继续批次、取消/失败不标记失联、完整扫描失联、资源重现、分页/来源隔离、暂停持久化、双连接旧代际拦截、其他应用/未来版本库保护和数值溢出。
- `git diff --check` 通过。未改导航/主题，未运行转场专项；无真机、实际音频播放、平台授权或断电耐久性测试声明。

下一步：补充来源描述与授权引用、平台枚举游标/批次 FFI、标签索引和 LocalMediaResolver，再接真实导入/播放 UI；继续保留插件生命周期与全请求隔离待办。生产 `main` 保持原入口。

## 切片 9：本地曲库批次 FFI 与 Dart 服务

状态：模块已接线，Windows host C ABI + worker isolate + 真实 SQLite 验证通过（`208a6ad`）；**尚未接入生产 main、平台枚举或真实导入/播放 UI**。

### 实现范围

- 复用 `baka_call('', '__localLibrary', [envelope])`，新增严格的 v1 协议；支持 open/close、创建/分页列出来源、开始扫描、进度、pause/resume/cancel/fail、批次提交和资源分页。未知版本/字段、非空插件命名空间、错误计数格式均返回错误。
- 每个引擎仅一个按需打开的 `Mutex<Owner>`；空引擎构造不创建数据库、不扫描文件、不初始化插件。显式 open 使用调用方提供的现有绝对目录与固定文件名 `local_library.db`，不替调用方选择目录或请求文件权限。
- 打开后返回进程内句柄，执行和关闭均校验；二次 open 被拒绝，close 后重开换新句柄，旧 owner 的请求不进入新库。句柄不是授权凭据，不持久化、不用于跨进程恢复；FFI 通道失效/打开响应丢失后的 owner 恢复仍待生产生命周期设计。
- `LocalLibraryService` 是 worker-isolate 薄封装，提供只读资源/进度 DTO；串行排队，不复制 Rust 身份/事务规则。单次命令失败不阻塞后续检查和重试；close 立即停止接收新请求，等待已接收任务排空再释放 native 连接。
- generation/sequence/进度计数以十进制字符串跨协议传递，避免精度截断。每批至多 256 项，资源/来源分页各至多 256 项；不逐曲调用 FFI。来源描述/授权引用尚未加入，当前列出的仍是来源 ID。
- FFI 依赖正式接入 `baka-local-library`，随 native 构建包含 bundled SQLite；不新增导出 C ABI 符号、不启用归档歌词 renderer。Apple 静态链接/SQLite 符号兼容及 Android 构建本轮未验证，已同步 `docs/IOS_STATUS.md`。

### 调用顺序

```text
RustBridge.ensureCore()
→ LocalLibraryService.open(bridge, existing application-support directory)
→ sources() / createSource()
→ startScan(source)
→ commitBatch(source, generation, sequence, observations, complete)
→ progress(source) / page(source, afterId)
→ await close()
```

调用方仍负责可靠枚举与完整扫描标志；当前测试中的 locator 是元数据 fixture，不会打开媒体文件。来源注册、文件授权、平台游标、标签补全和 LocalMediaResolver 继续待接。现有在线数据库、工作区偏好及生产 `main` 未改。

### 验证

- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library::tests -- --test-threads=1`：新增协议/C ABI 3 项通过；覆盖严格协议、嵌套字段校验、生命周期句柄、重开持久化和空引擎。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：140 项通过、1 项既有 ignore（28.71 秒）。既有偶发并发/时序待办不据此关闭。
- `cargo test -p baka-local-library -p baka-core --manifest-path rust/Cargo.toml`：52 项通过（11 + 41），新增来源分页/重开测试。
- `cargo clippy -p baka-local-library -p baka-core --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过。首次新增测试触发 `useless_vec`，改用数组后复跑通过，无 allow/ignore。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过。旧 host DLL 备份到忽略目录 `artifacts/local-library-bridge/` 后更新测试 DLL，不提交二进制。
- `flutter analyze --no-pub lib/services/local_library_service.dart test/local_library_service_test.dart`：零问题。
- `flutter test --no-pub --concurrency=1 test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/workspace_startup_admission_test.dart test/workspace_service_test.dart test/workspace_native_bridge_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：35 项通过。新增完整服务用例覆盖真实 C ABI、幂等批次、暂停重试、分页、关闭排空、重开 ID、旧代际和失联标记；同时断言插件 runtime catalog 为空、native 网络准入关闭，不等同系统抓包证明。
- `flutter test --no-pub --concurrency=1 test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：23 项通过；页面/主题本轮未修改，保留中间帧/手势回归结果，不作为真机证明。
- `git diff --check` 通过。
- iOS 静态工程检查：`python -m unittest discover -s scripts -p test_ios_shell.py -v`，16 项通过，不是 Apple 编译或设备证明。

下一步：接来源描述/授权引用与平台枚举，再实现标签索引和本地媒体解析/播放 UI；保持插件生命周期、全请求链隔离、Apple/Android native 构建验证待办。

## 切片 10：来源登记、数据库 v2 与来源失效屏障

状态：Rust 存储 + FFI + Dart 服务已实现，Windows 主机验证通过（`b6b46b7`）。**平台授权弹窗、真实授权检查/监听、文件枚举和播放 UI 尚未接入。**

### 实现范围

- v1→v2 原子迁移增加来源 label、kind、grant_ref、availability 与来源引用唯一索引；新库也经相同迁移。保留全部既有资源/主曲目 ID 与 revision；旧来源明确标为 `manualBatch`，不虚构平台授权。
- 新增 directory/documentTree/mediaStore/securityScopedBookmark/managedFiles 来源登记。kind + 原样引用键相同则返回已有来源，重复登记不改名称或权限状态；大小写、编码不同不自动合并。名称/引用限制为 1024/4096 UTF-8 字节，拒绝空白和 NUL。
- grant_ref 是平台适配器管理的不透明引用键，不是 bookmark 字节、凭据或媒体文件路径。来源类型登记不表示该平台文件 API 已支持。引用续期/替换、来源改名/删除、portable backup 与搬家确认仍待实现。
- 新登记来源初始为 `permissionRequired`；由适配器实际检查后通过显式状态接口置 `available`。`offline` 和 `permissionRequired` 均关闭 startScan/commitBatch 准入；持久化状态不是 OS 权限证明，接入时仍须在扫描前复查真实授权。
- `setSourceAvailability` 按来源 generation 比较更新，真实变化递增代际、作废批次凭据，并把运行/暂停中的扫描置 cancelled。迟到的授权回调及旧扫描提交被拦截；恢复 available 不复活旧任务，需重新 startScan。相同状态、相同代际是幂等操作。
- 状态切换不清空资源，不把来源离线等同文件失联；资产 available 位和稳定 ID 保留。未来 resolver/UI 需同时看来源 availability 与资产 availability，单看资产字段不代表当前可播放。
- 追加来源详情/分页/登记/可用性更新 FFI 动作和 Dart 只读 DTO；不新增 C ABI 符号，不修改生产 main。已有 createSource 保留为手动批次兼容入口，真实平台来源使用 registerSource。

### 验证

- `cargo test -p baka-core -p baka-local-library --manifest-path rust/Cargo.toml`：57 项通过（41 + 16），新增存储 5 项；覆盖 v1 迁移保留、迁移中途失败整批回滚、来源幂等、来源隔离/分页、授权失效后的迟到结果、重新打开与可用性事务失败回滚。
- `cargo clippy -p baka-core -p baka-local-library --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过。
- `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml -- --test-threads=1`：140 项通过、1 项既有 ignore（28.61 秒）；不据此关闭既有偶发时序问题。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过。旧 host DLL 已备份到忽略目录 `artifacts/local-library-sources/` 后更新，不提交二进制。
- `flutter analyze --no-pub lib/services/local_library_service.dart test/local_library_service_test.dart`：零问题。
- `flutter test --no-pub --concurrency=1 test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/workspace_native_bridge_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：7 项通过。新增服务用例走实际 C ABI/SQLite，验证来源登记、离线状态/引用重开保持、旧代际拦截、资产 ID 保留与重新启用。
- `git diff --check` 通过。本轮未改 UI/导航/主题，未重跑转场专项；无 Apple/Android 构建、真机权限撤销、真实音频读取或系统网络观测声明。

下一步：对接实际目录/平台文件枚举，绑定来源引用和真实授权检查，分批送入现有事务接口；随后补标签索引、LocalMediaResolver 与播放闭环。来源状态接口不替代平台授权/权限撤销监听。

## 切片 11：Rust 真实目录增量枚举适配器

状态：`baka-local-library::directory` 模块已实现、Windows host 测试通过（`747d10e`）；**尚未挂接扫描 FFI 会话、目录选择 UI 或平台授权接口，不是生产导入交付。**

- 显式绝对目录输入，使用 `ReadDir` 栈按需遍历；每次最多处理 256 个目录项，预算包括非音频文件，避免非音频大目录长时间不返回。最多 64 层目录，超过限制返回错误，不产生成功完成标志。
- 输出原样 UTF-8 绝对 locator、文件大小和可选 mtime；保留中文文件名与零字节候选。扩展名仅用于候选筛选，既不验证音频内容，也不声明播放器已支持全部候选格式；CUE/侧车歌词与标签解析待接。
- 完成仅在全部目录迭代器成功耗尽后出现；任何读取/元数据/路径编码错误使扫描终止并释放迭代器。取消在批次之间生效，不中断正在阻塞的 OS 调用；内存迭代器没有跨进程恢复，重启须新代际重扫。
- 空且未完成的批次只报告进度，不提交到数据库；真实目录→分批 observation→SQLite 测试已验证。适配器未来调用方仍负责暂停、重试保留当前批次、错误时 fail 与完整枚举后的最终提交，模块自身不偷偷改数据库。
- 跳过普通符号链接，根目录符号链接拒绝；不是对抗并发改名/链接替换的安全沙盒，也未覆盖 Windows 各类 reparse point、网络盘或 UNC 检测。生产纯本地接线前必须约束允许的来源与平台句柄，不把路径 API 当作零联网保证。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml`：21 项通过，其中目录模块新增 5 项 Windows 主机测试，覆盖真实树/中文/短文件、预算/取消、空目录、深度失败和 SQLite 批次入库。
- Unix 符号链接测试以 `cfg(unix)` 编译选择，本轮 Windows 未执行；不记作验证通过。
- `cargo clippy -p baka-local-library --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过；`git diff --check` 通过。
- 未修改 FFI/Dart/UI/主题/平台代码，未更新 host DLL、未运行转场或移动端构建；无实际音频解码、平台授权和真机证明。

下一步：将目录扫描器绑定到来源/代际和可取消的 FFI 会话，处理批次写入失败重试；随后接目录选择、平台文档树/授权句柄与标签读取、LocalMediaResolver。生产启动继续保持不变。

## 切片 12：目录扫描与批次事务会话

状态：Rust `directory_import::DirectoryImport` 已实现，主机验证通过（`842ea36`）；尚未接 FFI 会话、目录选择器或播放 UI。

- 将真实目录枚举与现有 Library 事务接成 pull-driven 会话：start/step/pause/resume/cancel，每次 step 最多处理一批目录项；空非终结批次只返回进度，不提交空事务。
- start 仅接受已标 available 的 directory 来源；调用方负责解析经用户选择和平台授权的引用并传入真实根目录。当前没有自行验证 grant_ref 与根目录绑定，不用于直接接收任意外部路径。
- 会话持有来源代际和序号，读取前校验进度；旧代际、外部取消或不同序号终止会话，暂停不消费迭代器。事务自身再次校验代际，避免旧结果写入。
- 写入失败保留原始 pending observation，重试不继续读目录、不丢批次；成功后才推进会话序号。完整扫描提交最后一批后终止；取消保留已入库资源，且数据库取消失败时允许重试。
- 目录读取失败终止枚举并尝试持久化 fail，若 fail 自身写盘失败则返回存储异常，不伪报完成。drop 释放迭代器但不自动写库，应用关闭/重启需明确处理未完成任务；无跨进程游标恢复。
- 本模块仍是路径适配基础，不承诺网络盘过滤、对抗路径替换、移动端平台权限或音频格式有效性。暂停/取消以批次为边界，不中断阻塞的 OS 读取。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml`：25 项通过，新增会话 4 项；真实目录/SQLite 验证暂停继续、完整入库、SQL 失败原批重试、部分取消保留、旧代际和来源类型/状态拒绝。
- `cargo clippy -p baka-local-library --manifest-path rust/Cargo.toml --all-targets -- -D warnings`：通过。
- `git diff --check` 通过。未改 FFI/Dart/UI/平台代码，未更新 host DLL，无移动端/音频解码或转场验证声明。

下一步：为现有 native owner 增加扫描会话句柄及 step 接口，绑定来源授权引用与路径，随后接目录选择和进度 UI；本地播放闭环仍待实现。

## 切片 13：native 目录扫描会话协议

状态：native owner 接线完成，Rust 专项主机测试通过（`7e04820`）；Dart 扫描封装、目录选择器与生产入口尚未接入。

- `__localLibrary` v1 新增 `directoryStart(handle, source, directory)`、`directoryStep(handle, session, budget)`、`directoryRelease(handle, session)`；每个 owner 最多一个目录会话，重复启动返回错误。来源状态/类型检查、批次事务继续复用 Rust 模块。
- 会话句柄与数据库句柄分别校验，释放后新会话使用新句柄，旧请求被拦截；step 每次推进一个受预算限制的批次。pause/resume/cancel 复用原有来源/代际动作，下一次 step 检查持久化状态。
- release/close 释放目录迭代器，但不等同持久化取消；主动放弃时应先 cancel 再 release。部分进度保留、不将未见资源标记失联。完成后也须 release 才能开始下一会话。
- 本片是内部路径接口：调用方仍负责把真实授权引用解析为匹配的 directory，尚未在 native 绑定 grant_ref 与根路径；未实现网络盘过滤或移动端授权句柄。禁止据此宣称纯本地全链网络隔离。
- step 是推进操作，返回响应丢失时不保证重放同一进度响应；资产事务仍有批次代际/幂等约束。Dart 接线前需要明确响应丢失后的查询/恢复与取消生命周期。

验证：`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library::tests -- --test-threads=1`：4 项通过（新增 1 项真实目录→native owner→SQLite 会话测试），覆盖重复启动、暂停继续、入库、释放重开及旧句柄拒绝。`git diff --check` 通过。

未重跑 FFI 全量或 Flutter/转场测试，未更新 host DLL，无移动端构建/设备/音频播放证明。下一步是授权根绑定、响应恢复与 Dart 扫描控制，随后接目录选择 UI。

## 切片 14：Dart 目录扫描控制与真实路径集成

状态：worker-isolate 服务封装已实现，Windows host 集成验证通过（`ae364f7`）；目录选择 UI、授权根目录绑定、标签读取和播放仍待接入。

- `LocalDirectorySession` 保存服务 owner、会话句柄、来源与代际；会话不持久化，跨服务对象调用直接返回错误。`LocalDirectoryStep` 提供该批 examined/skipped/imported/complete，不伪装成整库唯一曲目计数。
- `LocalLibraryService` 新增 start/step/pause/resume/cancel/releaseDirectoryImport；复用原服务串行队列与 close 排空，所有实际枚举/写盘在 worker isolate 的 native 调用中执行，Dart 不复制枚举/身份规则。
- 使用显式逐批 pull，没有后台循环或自动重试；暂停/取消按原代际提交，release 仅释放迭代器，取消后或完成后均需显式 release。close 释放 native owner 但不伪造持久化 cancelled；中断恢复用新代际重扫。
- 此 API 仍面向内部路径适配器。目录必须由调用方从明确选择并经真实授权的来源解析；目前未绑定 grant_ref 与 root，也未约束 UNC/网络盘，不开放为生产本地零联网入口。
- 响应丢失的自动恢复仍未实现，step 不自动重试以免重复推进；调用方应查询进度，再决定是否新代际重扫。此限制在服务注释中明确记录。

验证：
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过，host DLL 已更新，旧版本备份到忽略目录 `artifacts/local-directory-service/`；二进制未提交。
- `flutter analyze --no-pub lib/services/local_library_service.dart test/local_directory_import_test.dart`：零问题。
- `flutter test --no-pub --concurrency=1 test/local_directory_import_test.dart test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：7 项通过。
- 新增真实临时目录 + C ABI + SQLite 集成用例覆盖未授权状态拒绝、重复启动、暂停不消费、中文候选入库、逐批进度、旧句柄拒绝、取消保留、关闭排空及服务重开。fixture 文件不是可解码音频，不作为播放证明。
- `git diff --check` 通过。未修改 native 逻辑/UI/导航/主题，未重跑 Rust 全量和转场专项；未执行 Apple/Android 构建或设备测试。

下一步：完成桌面来源授权引用→根路径绑定和网络路径约束，再接目录选择/导入进度 UI；随后补标签与本地媒体解析/播放。移动端仍需平台文件句柄适配。

## 切片 15：扫描 step 响应重放

状态：native + Dart 序号契约已实现（`eca90d7`）；仍非生产导入 UI。

- directoryStep 必须携带十进制 sequence，从 "0" 开始；成功返回 nextSequence。Dart 调用方仅在收到确认后推进序号，响应丢失时以原序号/原 budget 重试。
- native 会话最多保留最近一次成功响应，包括空进度批次与最终完成响应；重放不继续枚举、不再次写入。过旧、跳号、相同序号但 budget 改变均报错；失败不消耗请求序号。
- 重放前复查来源代际和状态，取消/失败/新代际阻止旧成功响应回灌。暂停允许重放已完成的读取结果，但不允许推进下一批。释放/关闭丢弃缓存。
- 请求序号与 SQLite 的数据批次序号不同，空进度也消耗请求序号。缓存仅在进程内，不提供跨进程恢复；多个不同序号并发请求由调用方避免，服务仍串行执行。
- 内部 v1 扫描动作收紧为 sequence 必填，Rust/Dart 同步更新；旧调用缺字段显式报错，不默默继续推进。未新增 ABI 符号或数据库迁移。

验证：Rust `cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library::tests -- --test-threads=1` 5 项通过，覆盖重放、budget 冲突、最终响应重放、过期/跳号以及取消/新代际屏障；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。定向 `flutter analyze --no-pub lib/services/local_library_service.dart test/local_directory_import_test.dart` 零问题。host DLL 旧版备份于忽略目录 `artifacts/local-directory-replay/`，二进制不提交。

下一步仍是来源引用→根目录绑定、网络路径约束、选择器/进度 UI 与本地播放。响应重试基础不代表授权或播放器实现；Apple/Android 构建、设备及导航专项本轮未执行。

Flutter 验证记录：`flutter test --no-pub --concurrency=1 test/local_directory_import_test.dart test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart test/startup_bridge_test.dart test/lazy_plugin_bridge_test.dart`：6 项通过，既有 lazy_plugin 用例 30 秒超时；原样执行 `flutter test --no-pub --concurrency=1 test/lazy_plugin_bridge_test.dart` 单独重跑 1 项通过。未放宽超时或新增 ignore，不声明全批次稳定通过。真实目录集成测试逐批重复同序号，验证最终响应重放与入库计数不重复。`git diff --check` 通过。

## 切片 16：扫描来源与根目录绑定

状态：native/Dart 绑定接口完成，Windows host 验证通过（`8c1f971`），尚未接真实平台选择器。

- 显式 directoryBind 校验来源 kind/availability、grantRef 与 generation，记录 canonical 根目录。directoryStart 只接受该 owner 已绑定且代际有效的精确根目录；不同目录在遍历前报错。
- 绑定仅在内存；close 清空，重开需调用方重新确认。扫描启动成功同步绑定代际，外部新扫描/来源状态变更使旧绑定失效。活动会话同来源不允许重绑定。
- 文本 UNC/device 前缀与相对路径在文件访问前拒绝；根目录须为普通非符号链接目录。映射盘、挂载点、祖先 reparse、TOCTOU 与真实 OS 授权检查尚未覆盖，不声明零联网或安全作用域授权已完成。
- Dart bindDirectoryImport 返回 canonical directory，后续 start 必须使用返回值。此接口绑定调用方声称已确认的引用与路径，本身不证明 OS 授权或引用解析正确。

验证：`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library::tests -- --test-threads=1` 6 项通过；native build 和定向 Dart analyze 通过。`flutter test --no-pub --concurrency=1 test/local_directory_import_test.dart test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart` 5 项通过。host DLL 旧版在忽略目录 `artifacts/local-directory-binding/`。`git diff --check` 通过。无移动端/转场/实际音频播放证明，未修改生产 main。


## 切片 17：按 assetId 解析本地目录文件

状态：Rust 解析与 Dart 薄适配完成，Windows host 验证通过（`1af8b88`）；仅为 LocalMediaResolver 的目录文件基础，不代表播放器已接入。

- SQLite 按稳定 assetId 查询原 track/source；未知 ID 明确报错，不替换资源。native resolveAsset 检查资源/来源可用性、当前 owner 的根绑定与 generation/ref。
- 文件访问前检查 locator 位于绑定根内且无父级路径组件；逐级检查根及其后代为普通目录/文件，拒绝符号链接及 Windows reparse 属性。canonical 路径再次检查范围，输出正确转义的 file URI，保留 assetId/trackId/sourceId。
- 文件删除、权限错误、目录冒充文件、来源离线等显式报错，不调用插件或在线换源，也不因一次读取失败永久修改数据库可用标记。Dart 仅传递 ID/反序列化结果，执行仍走 worker isolate 串行队列。
- 这是时点检查，URI 返回后仍可能被替换；尚非持有文件句柄的 TOCTOU 保证。根目录祖先、映射盘/网络挂载、真实 OS 权限与平台引用解析仍待实现。Android content URI/iOS security-scoped 资源不走此目录实现。

验证（Windows host）：`cargo test -p baka-local-library --manifest-path rust/Cargo.toml` 25 项；`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library::tests -- --test-threads=1` 8 项均通过。覆盖稳定 ID、未知 ID、中文/空格/# URI 转义、文件删除/非文件、离线、根外/父级路径；Flutter 覆盖实际 C ABI 解析与重开后绑定失效。

`cargo build -p baka-ffi --manifest-path rust/Cargo.toml`、`flutter analyze --no-pub lib/services/local_library_service.dart test/local_directory_import_test.dart` 通过；`flutter test --no-pub --concurrency=1 test/local_directory_import_test.dart test/local_library_service_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart` 5 项通过。旧 DLL 备份在忽略目录 `artifacts/local-media-resolver/`。`git diff --check` 通过。

测试使用短字节文件，不是解码/播放证明；链接/reparse 分支、移动端和导航专项本轮未验证。未改生产启动或导航。下一步接平台选择器、导入交互和现有播放引擎，补真实音频闭环。


## 切片 18：本地文件接入现有播放服务

状态：共享播放器服务接线及 Windows host 回归完成（`9aa3339`）；生产启动/目录选择 UI 尚未接入，音频输出端为测试替身，不宣称真实出声闭环已完成。

- 增加保留平台标识 `__local_library__` 与 LocalMediaResolver 薄适配。队列以 trackId 为身份、raw.assetId 为引用；播放时重新调用 Rust 文件解析，核对返回 trackId，不把 file URI 当作永久队列身份。
- QualityResolver 本地分支仅调用显式绑定的本地解析器，不进入插件音质阶梯/在线换源；无绑定、库已关闭、ID 不匹配及文件缺失保留错误。异步解析期间解析器被替换/解绑时丢弃旧结果。现有 native 请求 token、Dart 播放 token 和串行音源安装继续处理切曲竞态。
- PlayerService.setLocalMediaResolver 接受打开库的解析器；解绑不主动停止已安装音源，下次本地解析报错。接现有 BakaAudioHandler/AudioSource.uri，沿用系统媒体会话与队列操作；本地曲目忽略在线音质切换，quality 标记为 local。
- 本地 getMusicInfo 返回已有元数据；歌词暂为空且不读取在线歌词关联。Rust 在线 resolve 入口拒绝本地标识，下一首为本地时不发在线预取；当前本地音源不提交在线预取进度。未更改普通在线解析行为。

调用接线（仍待来源选择 UI 使用）：

```dart
final local = LocalMediaResolver(openedLibrary);
PlayerService.instance.setLocalMediaResolver(local);
final tracks = assets.map((asset) =>
  LocalMediaResolver.track(asset, title: displayTitleFor(asset))).toList();
await PlayerService.instance.playQueue(tracks);
// 关闭库前由 owner 解绑；重启后需重新解析平台授权并绑定目录。
PlayerService.instance.setLocalMediaResolver(null);
```

验证：`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml playback_tests:: -- --test-threads=1` 5 项通过，含本地阻断、预取回归及既有并发请求；native build 通过。定向 analyze 覆盖 models、bridge、player_service、quality_resolver、local_media_resolver 和新测试，最终零问题（首次样式提示已修正）。

`flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/local_directory_import_test.dart test/playback_loading_test.dart test/playback_quality_scope_test.dart test/playback_restore_test.dart test/player_queue_test.dart` 11 项通过；补充解析器解绑竞态后，`flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart` 3 项通过。新测试覆盖真实目录入库→C ABI 本地解析→native 队列→平台音源安装参数、无绑定/身份错误/文件缺失、下一首、质量切换不重载、曲目序列化后重新解析以及解绑丢弃旧结果。旧 DLL 在忽略目录 `artifacts/local-playback/`，未提交二进制。`git diff --check` 通过。

边界：文件样本是短字节占位，AudioPlayer 是测试替身，尚未验证实际解码、系统媒体通知/后台、本地队列跨进程重新授权或移动设备；本地歌词、标签/封面、收藏与新库身份整合、选择器/进度 UI、全应用网络隔离继续待办。未修改导航/主题，未执行导航专项。下一步优先接用户可操作的目录导入入口并用有效音频验证出声。


## 切片 19：本地音频标签与播放显示

状态：按需只读元数据解析及播放显示接线完成（`2e20e63`），Windows host 验证通过。尚非持久化元数据索引，也不等于导入界面或真实出声闭环已完成。

- 复用现有 Rust Lofty 依赖，在 resolveAsset 完成来源/代际/根目录/普通文件校验后读取音频内容，返回标题、歌手列表、专辑、时长、采样率、声道和位深。优先主标签，其次首个标签；无标题时回退文件名。歌手字段保留原始列表，不按斜杠擅自拆分。
- 关闭封面读取，不写回源文件。单次探测读取预算 8 MiB、read/seek 操作预算 16,384，返回单字段最多 4,096 个 Unicode 标量、最多 32 个歌手。预算不是超时或总内存硬上限，不修改 Lofty 全局分配设置；阻塞文件系统调用仍需后续平台生命周期处理。
- metadata.status 区分 parsed / unavailable / limited。损坏、不支持或超预算的标签解析不丢弃已有本地 URI，不虚构时长，也不请求在线元数据；实际解码失败仍由播放器处理。支持程度受 Lofty 格式支持与预算影响，未逐一验证全部扫描扩展名。
- Dart 仅反序列化和映射 Track/MediaSource。LocalMediaResolver.resolveDetailed 同时返回本地身份与显示元数据；播放器安装音源前使用更新的标题/歌手/专辑/时长，避开旧本地 getMusicInfo 异步结果覆盖新标签。保持 assetId/trackId 和无在线换源规则。

验证（Windows host）：`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library:: -- --test-threads=1` 10 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。Rust 生成有效 1 秒、8 kHz、单声道 16-bit PCM WAV，验证标签、时长/音频属性、中文文件名回退、读取前后字节一致、损坏/缺失文件和读/seek/文本预算。

`flutter analyze --no-pub lib/services/local_library_service.dart lib/services/local_media_resolver.dart lib/services/quality_resolver.dart lib/services/player_service.dart test/local_playback_test.dart test/local_directory_import_test.dart` 零问题。`flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/local_directory_import_test.dart test/local_library_service_test.dart test/playback_loading_test.dart test/playback_quality_scope_test.dart test/playback_restore_test.dart test/player_queue_test.dart` 13 项通过。Flutter 新用有效生成 WAV 经真实 Rust/SQLite/FFI 解析，验证显示元数据与 MediaItem 参数；音频输出仍为替身，不是实际解码/出声或系统锁屏证明。旧 DLL 在忽略目录 `artifacts/local-audio-metadata/`，未提交二进制。`git diff --check` 通过。

边界：元数据暂不写入 tracks.metadata_revision/stale 索引；列表标题、历史、收藏与新元数据库整合、封面/歌词、平台选择器和用户导入交互仍待办。生产启动不变；没有 Android/iOS 构建、设备、性能或全应用零联网证明；未改导航/主题，导航专项本轮未运行。


## 切片 20：本地标签持久化与分页查询

状态：Rust SQLite v3、持久化写入屏障及共享分页接口完成（`bb5c0c1`），Windows host 验证通过。当前只保存已按需解析的曲目，尚未自动遍历全库填充标签或建立全文搜索索引。

- v1/v2 在同一 IMMEDIATE 事务内迁移至 v3，新增 track_metadata 表，以 assetId 外键保存已解析标签 JSON，保留曲目身份和原 metadata_revision。迁移出错整体回滚，未知高版本继续拒绝。
- 解析入口比较读前/读后的文件大小、完整修改时间，并要求匹配扫描保存的大小/毫秒时间；未知时间不写入。数据库事务再次核对来源 generation/availability、完整资产快照及元数据版本；过期任务不覆盖新版本。
- 仅 parsed 结果写入。payload、metadata_revision 和 metadata_stale 原子提交；内容未变不增加 revision，文件重新扫描变化时保留旧标签并标记 stale。SQL 失败不留下半更新。指纹不是内容哈希；同大小/时间伪装变更及 TOCTOU 仍非严格保护。
- resolveAsset 增加 metadataPersistence（stored / skipped / stale / failed），Dart 服务及音频诊断可读取；标签持久化失败不使已解析本地 URI 转入在线换源。仍每次重新检查/解析文件，本轮不以缓存标签跳过文件校验。
- metadataPage 按 source + assetId keyset 分页，每页 1–256；返回资产、可空标签及 stale，使用 SQLite 索引和 LEFT JOIN，包含未解析/失效资产。已存标签列表不要求根目录绑定，播放仍要求；离线状态需另读来源描述符。stale 随扫描观测更新，不是实时文件监控。

验证（Windows host）：`cargo test -p baka-local-library --manifest-path rust/Cargo.toml` 30 项、`cargo test -p baka-ffi --lib --manifest-path rust/Cargo.toml local_library:: -- --test-threads=1` 10 项通过；native build 通过。新增持久化/重开、分页边界、同内容幂等、文件变化旧结果、独立 owner 新代际（文件不变）、未知 mtime/缺失资产、离线、写入故障回滚及 v2 升级/迁移冲突测试；既有 v1 迁移测试更新到 v3。

`flutter analyze --no-pub lib/services/local_library_service.dart lib/services/local_media_resolver.dart test/local_playback_test.dart test/local_directory_import_test.dart` 零问题。`flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/local_directory_import_test.dart test/local_library_service_test.dart test/playback_loading_test.dart test/playback_restore_test.dart test/workspace_startup_test.dart test/workspace_online_startup_test.dart` 11 项通过，包含有效 WAV 解析入库、重复解析 revision 不增长、未解析页及关闭/重开后无根绑定读取标签。旧 DLL 备份在忽略目录 `artifacts/local-metadata-store/`；`git diff --check` 通过。

边界：尚未接标签列表 UI、平台选择器、全库后台标签索引、搜索、用户标签覆盖与真实音频出声验证；Apple/Android 构建与设备本轮未跑。未改生产启动、导航或主题；导航专项未运行。下一步仍需将来源选择/导入控制与分页曲目展示接成用户可操作流程。


## 切片 21：目录导入交互控制器

状态：LocalImportController 共享服务完成（`e3117a5`），Windows host 回归通过；尚未接生产页面或系统目录选择器。

- ChangeNotifier 暴露只读阶段、错误、已检查/跳过/已导入计数，供 UI 订阅；不估算未知总量，不把扩展名候选计数称作可播放曲目数。Rust 继续负责枚举、身份协调和事务。
- 固定每批预算 1–256、每次成功才推进 nextSequence，批间让出事件循环；控制器串行执行控制命令，最多一个待执行扫描批次。暂停/取消先停止安排下一批，再等待在途批次与 native 状态确认。
- 支持启动、暂停、继续、取消及错误后显式重试；失败批次沿用原 sequence/budget，不自动循环重试。完成释放 native 会话；释放失败可再次 resume，且不重复计数。取消时检查代际，不取消别的扫描。
- 调用方先完成真实平台授权与目录绑定，再把 canonical 路径传入 start。owner 必须 await shutdown 后再关闭库；shutdown 成功幂等，失败保留重试机会。dispose 仅停止调度与通知，不冒充已完成异步 native 清理。控制器不修改播放器或播放队列。

验证：`flutter analyze --no-pub lib/services/local_import_controller.dart test/local_import_controller_test.dart` 零问题；`flutter test --no-pub --concurrency=1 test/local_import_controller_test.dart test/local_directory_import_test.dart test/local_playback_test.dart` 3 项通过。新增测试直接使用真实 Rust/SQLite/worker isolate，覆盖错误目录后重启、启动期间暂停、首批后暂停/继续、完整计数、取消保留已有资产、重复 shutdown 和关闭后拒绝新任务，并确认会话释放后可创建新扫描。未新增 DLL 或修改 native 逻辑。`git diff --check` 通过。

边界：控制器失败/重试协议依赖已有 native 重放，未做本轮传输丢包注入；尚未接页面卸载/后台生命周期、平台选择器、全库标签索引及移动设备。生产启动、导航/主题不变；无真实出声和设备证明。下一步将该控制器及分页读取接口接入导入/曲目界面。


## 切片 22：导入进度面板组件

状态：LocalImportPanel 组件与交互测试完成（`16a6a65`）；尚未挂入生产页面，不是用户可操作的完整导入入口。

- 复用 BakaCard/Miuix 语义主题，显示扫描阶段、检查/导入/跳过计数和候选文件说明，不伪造总量/百分比；取消明确保留已入库文件。状态文本支持 liveRegion。
- 按阶段接控制器暂停、继续、取消和会话重试；启动失败且无会话时通过 onRestart 请求上层重新选择目录。控制器新增只读 hasSession，不复制 Rust 扫描状态机。
- 等待操作确认期间禁用重复提交；异常留在卡片内，不直接展示可能含私有路径的 native 错误。按钮最小 48dp，Wrap 适应窄屏与大字体。组件卸载不处置外部控制器，owner 仍须负责 shutdown。
- 使用现有 tr 入口；新增文案的非中文翻译尚待补齐。未新增路由/主题变更，未执行导航专项；未接平台选择器、页面生命周期或生产 main。

验证：`flutter analyze --no-pub lib/features/local_music/local_import_panel.dart lib/services/local_import_controller.dart test/local_import_panel_test.dart` 最终零问题（首次测试 helper 可见性提示已修正）。`flutter test --no-pub --concurrency=1 test/local_import_panel_test.dart test/local_import_controller_test.dart test/local_directory_import_test.dart test/local_playback_test.dart` 9 项通过；显式设置系统明暗主题后单独面板 6 项复跑通过。覆盖重复点击、操作确认、异常提示、无路径泄露、会话/无会话重试和取消，以及 320/844 宽度、200% 字体下所有阶段无溢出。组件测试使用控制器替身，另有既有真实 Rust 控制器/目录/播放服务回归；不是截图视觉验收或设备证明。`git diff --check` 通过。

下一步仍是来源选择/授权、生产入口和分页曲目列表接线；本轮不宣称真实出声、完整本地模式或移动端能力已交付。


## 切片 23：本地来源曲目分页列表

状态：LocalTrackList 可复用组件完成（`2ca1aa8`），Windows host 测试通过；尚未接入生产路由/来源选择流程。

- 每页从 Rust metadataPage 读取最多 50 条，单页替换而非累积全库；上一页保存游标，下一页使用最后一个 assetId。满页末尾可能有一个空页，不伪造总数。刷新回首页，失败重试原游标；没有 Dart 排序/搜索或文件枚举。
- 来源/库 owner/revision 改变时重新读取并回首页；请求序号阻止旧来源结果或错误覆盖新页面。revision 由上层在导入/标签变更后推进，不增加后台轮询。
- 显示已存标题/歌手，缺失标签明确标为未解析；保留 stale、文件缺失、来源离线/需授权状态。离线/缺失禁用播放。来源状态不是实时授权证明，播放时仍须由 Rust 重新校验绑定/文件。
- onPlay 仅传本地 Track（trackId + assetId），不保存 URI，不自动改变队列；来源选择、LocalMediaResolver 绑定及播放队列由上层负责。操作期间禁重复播放，失败提示留在组件内，不显示原始路径。若上层播放器只设置 error notifier 而不抛异常，上层需将失败状态接回 UI。
- 复用 BakaCard/Miuix，按钮 48dp，布局可换行；新增中文文案经过 tr，其他语言待补。组件需有界高度，不自行管理库或授权生命周期。

验证：`flutter analyze --no-pub lib/features/local_music/local_track_list.dart test/local_track_list_test.dart` 最终零问题。首次发现测试替身 fail 字段与服务方法冲突及 if 花括号提示，已修正并完整重跑。`flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_import_panel_test.dart test/local_playback_test.dart` 10 项通过。新增 3 项覆盖分页/同游标重试、稳定本地身份、缺失禁播、旧来源结果、离线禁播、播放错误隐私与 320 宽度/200% 字体；列表读取用替身，既有播放测试仍走真实 Rust/SQLite。`git diff --check` 通过。

边界：未接生产入口、平台选择器、搜索/排序、全库标签填充或真实出声；无截图视觉验收/设备证明。未改导航、主题或 main，导航专项未运行。下一步组合来源选择、导入面板与此列表，并明确页面和库 owner 生命周期。


## 切片 24：导入控制器关闭/恢复竞态修复

状态：生命周期屏障修复完成（`7dc32b9`），Windows host 回归通过；生产页面组合仍待接线。

- 修复已接受但尚未执行的 start 在 shutdown/dispose 后仍创建 native 扫描的问题：执行队列入口重新检查生命周期，关闭优先于未开始工作。
- 修复 resume 等待异步 progress/恢复命令时 dispose 后重新打开调度的问题：每次异步边界后重新检查，调度回调也显式阻止已关闭/卸载 owner。已进入 native 的单次操作仍需等待；不宣称中断阻塞系统调用。
- 恢复前确认来源 generation 和 running/paused 状态；旧会话提前报错，不将新代际当作旧会话继续。shutdown 仍可在 dispose 后显式释放会话，且不取消外部启动的新扫描。

验证：`flutter analyze --no-pub lib/services/local_import_controller.dart test/local_import_controller_test.dart` 零问题；`flutter test --no-pub --concurrency=1 test/local_import_controller_test.dart test/local_import_panel_test.dart test/local_track_list_test.dart` 10 项通过。真实 Rust 服务外仅增加 progress 响应闸门，确定性覆盖异步恢复期间 dispose 后零扫描步数、原会话仍暂停且可清理；关闭抢先于排队启动时 generation 不变；外部新扫描使旧 resume 报错，旧 shutdown 不取消新代际。既有暂停/继续/完成/取消和组件回归继续通过。`git diff --check` 通过。

未改 native ABI、生产路由、导航/主题或平台授权；本轮未构建 native、未执行导航专项，无 Apple/Android 设备或真实出声证明。后续仍需组合目录选择、页面与库 owner 的打开/关闭流程。


## 切片 25：本地库会话 owner 组合

状态：LocalMusicSession 服务组合完成（`bbfc739`），Windows host 回归通过；尚未接生产入口或系统选择器。

- 显式 open 创建 library/importer/resolver，统一目录导入、来源选择、选中描述符、busy/error 与列表 revision 通知。来源选择不等于授权，不自动激活插件或改变播放队列。
- importDirectory 仅供已完成平台授权核验的适配器调用：串行取消/释放旧扫描，登记来源、确认 availability、绑定 canonical 目录，再开始扫描。绑定失败不替换选中来源；登记记录可能已存在，非跨平台原子事务。
- selectSource 支持浏览持久化来源而不重新授予权限/启动扫描；showImportProgress 仅在选中来源与导入来源一致时为真，避免显示另一个来源的进度。完成/取消/错误推进列表 revision，上层可用于 LocalTrackList 刷新。
- close 阻止新工作，等待已接受操作结束，shutdown importer 后关闭数据库，成功幂等；失败允许重试。dispose 要求先 await close。调用方仍负责绑定/解绑 PlayerService 的本地解析器，关闭不停止已安装音源。
- 重开库仅恢复数据，播放仍要求重新核验平台引用/目录绑定；已排队但尚未执行的导入在 close 后报错，不偷偷创建扫描。

验证：`flutter analyze --no-pub lib/services/local_music_session.dart test/local_music_session_test.dart` 零问题；`flutter test --no-pub --concurrency=1 test/local_music_session_test.dart test/local_import_controller_test.dart test/local_playback_test.dart` 3 项通过。新测试用真实 Rust/SQLite/临时目录，覆盖两来源导入/切换、无效目录、显示进度归属、解析器、错误恢复、关闭/重开/重新绑定、稳定身份、队列快照不变以及提前 dispose/关闭抢先于排队导入。首次样式提示已修正；队列断言初版比较 replace 的 action=play 与 snapshot 的 action=none，改成两次 snapshot 对比后重跑通过，并未改变业务实现。`git diff --check` 通过。

边界：会话不是 OS 授权适配器，不支持将 content URI 冒充本地目录。系统选择器、页面组合、应用级单 owner 接线、跨进程授权恢复和真实出声仍待完成。未改导航/主题/生产 main，未跑导航专项或移动构建/设备。


## 切片 26：本地工作区视图组合

状态：LocalMusicView 可复用视图完成（`1fe59d9`），Windows host 测试通过；尚未接生产导航/系统目录选择器，不宣称正式入口已开放。

- 组合来源操作卡片、LocalImportPanel 和 LocalTrackList；选择/切换来源由显式异步回调触发，不在 mount 时打开选择器或授予权限。选中来源后展示曲目，session.revision 推进自动重读列表。
- LocalTrackList 增加可选 header，使操作、导入进度和曲目使用同一滚动视口，避免固定上方面板挤占列表高度。进度仅在 session.showImportProgress 为真时显示。
- 选择操作未完成时防重复点击，取消不生成来源；错误用通用提示，不泄露路径。session 被替换后旧选择器返回的错误不覆盖新视图。父级仍负责真实授权、回调中的 importDirectory/selectSource、PlayerService 绑定与 close 生命周期，旧回调自身副作用也须由父级协调。
- 视图不拥有/释放 session，不自动改变播放队列；onPlay 传给既有本地列表。生产 main、路由和系统平台插件本轮未修改。

验证：定向 analyze 覆盖 local_music_view.dart、local_track_list.dart、local_music_view_test.dart，零问题。`flutter test --no-pub --concurrency=1 test/local_music_view_test.dart test/local_track_list_test.dart test/local_import_panel_test.dart test/local_music_session_test.dart` 13 项通过；补充完成进度面板同屏断言后，新视图 3 项单独复跑通过。覆盖选择防抖/取消/重试、空状态到来源列表、revision 刷新、来源按钮回调及 owner 替换后的迟到错误隔离。视图使用替身，另有真实 Rust session 回归；首轮替身字段推断类型导致测试编译失败，显式类型修正后重跑通过。`git diff --check` 通过。

无截图或设备视觉证明；非中文新增文案待补。未修改导航/主题，未跑导航专项。平台目录选择、应用级单 owner 与生产入口、真实音频出声/移动端仍待交付。


## 切片 27：Android SAF 单音频文件导入适配

状态：Android 插件与 Dart 会话适配完成（`3124571`），Kotlin 编译及 host 桥接测试通过；尚未接正式按钮、未在设备运行选择器，不是实际出声闭环。

- MainActivity 注册 LocalAudioImportPlugin，独立 local_music channel 的 pickAudioCopy 启动 ACTION_OPEN_DOCUMENT/audio/*/CATEGORY_OPENABLE，附 LOCAL_ONLY 提示；单次选择一个文件，不申请整盘存储权限。系统提供者是否严格遵守 LOCAL_ONLY 仍需设备验证，不宣称零网络。
- Android 平台线程负责 contentResolver 流读取和复制，Rust 仍负责音频探测、资产身份和索引；content URI 不转成真实文件路径。复制进入应用 filesDir/local_music_imports，返回 canonical 根目录与固定内部引用 android-managed-audio-v1；无外部持久授权依赖。
- 流复制在单 worker 上进行，64 KiB buffer、512 MiB 上限，空文件/非 content URI/不支持 MIME/读取失败报错。完成 fsync 后以 Os.rename 原子发布；失败清理本次 .part，不改提供者原件。同一 URI 的 SHA-256 + MIME 扩展名作为稳定托管文件名，可替换副本保留 Rust locator 身份。不同 URI 即使内容相同也可能重复；原始显示名、内容去重、MIME 缺失回退、批量/目录授权尚未实现。
- 同插件串行防重入，Activity 配置变更保留请求；永久分离/engine detach 失效代际并尝试中断 worker，旧操作不得在失效后发布副本。已经发布但响应丢失/后续扫描失败的副本保留供重扫；崩溃遗留 .part 清理、阻塞提供者读取消和设备旋转需后续实测。
- AndroidLocalAudioImport.chooseAndImport 将成功复制结果接 session.importDirectory；取消不登记来源、不开始扫描，响应字段校验后才调用会话。内部以 directory 类型扫描应用自有目录，不冒充直接访问外部文档树。关闭会话后的迟到结果报错，磁盘副本仍保留。

验证：`./android/gradlew.bat -p android :app:compileDebugKotlin --console=plain` 通过（最终源复跑 BUILD SUCCESSFUL；既有 AGP/Kotlin 废弃警告保留）。日志在忽略目录 artifacts/local-audio-android-compile-final.log。定向 `flutter analyze --no-pub lib/services/android_local_audio_import.dart test/android_local_audio_import_test.dart` 零问题。`flutter test --no-pub --concurrency=1 test/android_local_audio_import_test.dart test/local_music_session_test.dart` 4 项通过，覆盖取消、有效托管目录接线、坏响应、平台错误和已关闭 owner；MethodChannel 为替身，不证明 Android 系统选择器/复制运行成功。会话回归使用真实 Rust/SQLite。`git diff --check` 通过。

后续紧接：生产本地入口调用该适配器，文案应为“导入音频文件（复制到应用）”而非“连接目录”；绑定单 owner 与 PlayerService，并用有效音频在 Android 验证选择、复制、导入、播放、重启。目录树/MediaStore、iOS security-scoped、实际出声和完整网络隔离仍待实现/验收。本轮未改导航/主题，导航专项未运行；未新增 Apple 平台能力。


## 切片 28：Android 正式本地音频入口

状态：生产音乐库入口与播放器接线已实现（`fd5c226`）；主机测试及 Kotlin 编译通过，Android 运行闭环待设备验证。

- Android 音乐库新增本地音频卡片，经 AdaptivePageRoute 打开组合工作区；其他平台不显示此入口。复用既有透明工作区及根转场配置。
- 单个应用生命周期 owner 延迟打开 Rust/SQLite 库，失败允许重试；退出页面保留会话与解析器，避免现有本地队列因页面释放而失效。进程结束由系统释放资源。
- 系统单文件选择成功后扫描应用内副本；明确原件不变及卸载删除副本。支持显式重新扫描，找回已发布但导入响应中断的副本；未选择文件不启动扫描。
- 重新打开运行时仅核验并绑定应用自有副本目录，恢复来源列表，不把数据库记录当作外部权限，也不自动扫描。点击曲目绑定本地解析器并以单曲队列调用 PlayerService；仅点击播放替换当前队列。
- LocalMusicView 支持自定义操作文案，保留既有目录工作区默认值。生产 legacy 启动未切换，不宣称纯离线启动或零网络。

验证：定向 flutter analyze（两个新增文件、共享视图、LibraryPage、视图测试）零问题。导航三专项 app_page_transitions_test、secondary_navigation_test、adaptive_detail_workspace_transition_test 加 local_music_view_test、local_music_session_test、android_local_audio_import_test 共 30 项通过；新增托管副本文案/按钮回调测试后，local_music_view_test 单独复跑 4 项通过。`./android/gradlew.bat -p android :app:compileDebugKotlin --console=plain` BUILD SUCCESSFUL，既有 Gradle 废弃警告保留；`dart analyze lib test` 无问题，`git diff --check` 通过。日志位于忽略目录 artifacts/local-entry-android-compile.log。`git diff --check` 通过。

边界与下一步：未重建完整 ARM64 Rust/APK 发布产物；需先用 scripts/build-arm64-v8a.bat debug 构建匹配当前 native 的安装包，再在 Android 验证选择/取消、复制、扫描、真实出声、页面退出后播放、杀进程重启后重新绑定与重扫。主机测试不证明设备路径/选择器行为、实际出声或视觉效果。单文件 512 MiB/MIME 限制、原始文件名保留、目录树/MediaStore、多来源管理、多语言新增文案及 iOS security-scoped 尚待完成。


## 切片 29：Android 托管副本恢复回归与完整 ARM64 构建

状态：恢复路径主机回归、Rust ARM64 与完整 debug APK 构建通过（this commit）；设备运行验证仍待执行。

- 将 AndroidLocalMusicRuntime 的应用自有副本恢复过程提取为 restoreManagedCopies，生产 open 调用相同方法；调用者仅传入 OS 提供的 application support 目录，不用于恢复外部权限。行为保持不变。
- 新增真实 Rust/SQLite 测试：目录尚不存在时不创建来源；导入后关闭/重开库，未绑定时解析报错；恢复后稳定来源/曲目身份和文件解析可用；未扫描的新文件不自动进入索引；重复恢复不新增来源；不启动扫描会话、不改变播放队列。测试文件为索引夹具，不作为解码/出声证据。
- `flutter test --no-pub --concurrency=1 test/android_local_music_runtime_test.dart test/android_local_audio_import_test.dart test/local_music_session_test.dart` 5 项通过。首轮路径字符串断言遇到 Windows 短路径/长路径差异，改用 FileSystemEntity.identical 核验真实文件身份后通过。定向 analyze 两个变更 Dart 文件零问题，git diff --check 通过。
- `scripts/build-arm64-v8a.bat debug` 成功：重新编译 baka-local-library、rusqlite/libsqlite3-sys 与 baka-ffi 的 aarch64-linux-android release 库，复制 jniLibs 后完成 Flutter assembleDebug。APK：build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk；归档包含 lib/arm64-v8a/libbaka_ffi.so（12,277,056 bytes）。构建日志在忽略目录 artifacts/local-music-arm64-build.log；不提交二进制或设备诊断。既有 package_info_plus KGP 迁移警告保留。
- ADB 检测到 Android 16 / arm64-v8a 设备；本轮未安装/启动应用或操作选择器，不记录设备标识，也不视作出声证明。未修改导航或 Apple 代码。

下一步：设备安装该完整安装包，验证文件选择取消/成功、导入列表、点击播放、退出页面继续播放、进程重启后恢复与显式重扫。目录树/MediaStore、文件原名与 MIME 回退、多语言和 iOS 权限适配仍待完成。


## 切片 30：修复常规启动后本地页面仅显示重试

状态：初始化模式冲突已修复（this commit）；回归与 ARM64 构建通过，已覆盖安装到连接设备，页面复验待用户确认。

- 用户反馈已安装版本进入本地音频只显示重试。排查发现 main 使用 RustBridge.ensure(sources) 初始化 legacy 引擎，而 AndroidLocalMusicRuntime 再调用 ensureCore，必然命中 bridge_startup_mode_conflict；此前测试仅从 core-only 启动，遗漏正式启动组合。设备应用目录存在但本地数据库尚未创建，与失败发生在打开数据库之前一致；日志未直接记录被 FutureBuilder 捕获的异常。
- 本地入口改用 RustBridge.instance 复用已完成启动的引擎；不放宽启动模式冲突守卫，不重启引擎或清空数据。提取 openLibrary 供正式入口和真实 Rust 回归共用。
- 新增 legacy 启动回归：常规引擎启动后 ensureCore 仍被拒绝，本地入口可成功创建 SQLite 库并读取空来源，且继续复用同一 bridge。连同恢复、导入适配及 session 测试共 6 项通过；定向 analyze 零问题，git diff --check 通过。
- scripts/build-arm64-v8a.bat debug 成功，修复 APK 位于 build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk；既有 KGP 警告保留。adb install -r 返回 Success，保留应用数据；未执行卸载或清理数据。构建/设备日志仅留忽略目录，不提交设备标识。
- 当前证明为主机初始化回归、构建和设备安装；安装后页面、选择器及实际出声仍待复验。本轮未修改页面导航/主题、Apple 能力或纯离线启动策略。


## 切片 31：Android 提供者 MIME 兼容与首次出声反馈

状态：用户在 `4adbbe3` 修复版安装后明确反馈“已经可以出声了”（2026-09-21），记录为用户确认的 Android 本地播放成功；未获得音频格式、完整操作录像或重启恢复证明，不扩大为全格式/全生命周期验收。

- Android SAF 传输适配增加独立可测试的 MIME 规范化：忽略大小写、空白和参数，稳定映射常用音频 MIME/别名，不依赖设备默认语言。
- MIME 为空、通用二进制或未知 audio 类型时，查询 OpenableColumns.DISPLAY_NAME，仅允许既有支持集合中的末尾扩展名；拒绝路径分隔符、控制字符、过长名称、只有扩展名和双扩展伪装。明确非音频 MIME 不因 .mp3 文件名而放行；已知音频 MIME 优先。
- 文件名仅作为传输扩展名提示，不用作输出路径或资产身份；仍以 URI 哈希生成托管文件名。同一 URI + 同一推断扩展名保持稳定；提供者类型变化导致扩展名变化仍可能产生第二份副本。流复制上限、后台线程、原子发布和 Rust 索引/探测保持不变，不把 MIME/扩展名当作可解码证明。
- 选择器仍限定 audio/*；本轮只修复已返回文件的元数据适配，不保证通用 MIME 文件会被每个系统提供者显示。未新增目录或批量选择，原始显示名展示仍待做。

验证：`:app:testDebugUnitTest :app:compileDebugKotlin` 成功，新增 JVM 4 项全部通过（MIME 优先、受限回退、非音频拒绝、土耳其语设备 locale）；Flutter 导入适配、legacy 初始化和恢复 5 项通过；git diff --check 通过。未修改 Flutter 页面、导航、Rust 业务逻辑或 iOS。新的 MIME 回退未作设备提供者实测；不覆盖刚收到的上一版本出声证据。

完整构建：scripts/build-arm64-v8a.bat debug 成功，产物 build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk；保留既有 KGP 警告，日志 artifacts/local-import-format-build.log。本轮未覆盖安装设备，避免中断用户正在验证的播放。下一步优先原始文件名展示与多文件导入；设备重启恢复仍待验收。


## 切片 32：Android 原目录扫描主入口

状态：按 DESIGN.md 纠正主入口（this commit）；原目录扫描/重扫/启动核验接线完成，主机回归与完整 ARM64 构建通过，已覆盖安装设备，目录实际运行待验收。

- 主操作改为“选择音乐目录”，复用系统目录选择器，仅接受内部存储/SD 卡本地卷；独立 pickLocalMusicDirectory 方法不申请写入 URI 标志。选择后通过既有存储权限流程核验真实路径读权限，交给 Rust 递归分批扫描，不复制、不修改媒体。Native 仍负责路径边界、索引、标签和身份。
- 当前版本复用项目已存在的 Android 11+ 所有文件访问权限（低版本存储权限），页面明确提示需要存储访问；这不是仅靠 SAF 树许可的访问，也不是通用 content URI 转路径。云提供者不在此入口支持范围；MediaStore/更窄权限与 SAF 句柄适配仍待实现，不宣称完成平台权限设计或商店合规验收。
- 使用带版本前缀的 canonical 本地目录引用登记来源；“重新扫描当前来源”先核验权限与路径。拒绝权限、卷离线或 canonical 目标发生变化时不扫描，不把旧资源批量判为缺失，保留已有来源/曲目。
- 启动遍历持久化来源进行无提示核验：可用时重新绑定；失权或离线时更新来源状态。只恢复绑定与显示，不自动扫描或改变队列。启动恢复失败释放 session，避免重试被遗留 owner 阻塞。旧托管副本恢复和扫描兼容保留，但不再作为主导入操作。
- 目录选中状态暂按恢复的可用来源选择，完整多来源管理、精确上次选中恢复与运行中权限/挂载监听待做；本轮检查发生在打开运行时和显式重扫。

验证：定向 analyze 5 个 Dart 文件零问题；新增目录适配 mock 测试覆盖取消不请求权限、原目录导入、恢复不扫描/不弹权限、失权/离线保留来源、canonical 变化拒绝绑定和重扫拒绝权限，共 5 项；连同 legacy 启动、托管副本恢复、真实 Rust session 共 8 项通过。初版 Fake 字段被接口推断为基类，显式类型修正后通过。导航三专项和共享视图共 27 项通过；cargo test -p baka-local-library 30 项通过。scripts/build-arm64-v8a.bat debug 成功，adb install -r 返回 Success，未清理用户数据。git diff --check 通过。日志在忽略目录 artifacts/local-directory-*。

下一步必须保持产品主线：先实测目录选择/嵌套扫描/原地播放与重启，再实现 Rust 内嵌封面提取、本地封面渲染、同名侧车→内嵌歌词读取并接现有歌词解析/展示。封面、歌词本切片尚未交付，不以已有标题/时长解析替代。未修改 Apple 能力或宣称纯本地启动已经完成。


## 切片 33：播放时内嵌封面提取与本地展示链路

状态：代码与主机回归完成（this commit），Android Rust release 库构建通过；完整 APK 因宿主 C 盘空间耗尽未生成新包，未覆盖安装设备。用户此前明确确认目录导入效果，记为切片 32 的用户反馈，不扩大为此次封面效果或重启/后台验收。

- 在已经完成来源/资产/根目录校验的 resolveAsset 中，由 Rust Lofty 按需读取内嵌图片，优先前封面，否则首张；播放解析返回独立 artwork 字段，不把图片字节或缓存位置持久化进标签 JSON。仍不读目录 cover.jpg，不在线补图。
- 沿用读取预算（8 MiB、16,384 次操作），图片最多 4 MiB；Rust 验证 JPEG/PNG/WebP 解码、4096 边长与 64 MiB 解码分配上限。超限、无图、损坏或缓存失败返回空封面，不阻断音频播放。预算并非完整 allocator/实时延迟保证，解码发生在 worker-isolate 调用内。
- 缓存在库目录的 artwork 子目录，按图片 SHA-256 命名；临时文件写入同步后发布，重复图复用。按修改时间淘汰旧缓存，将图片有效载荷控制在 64 MiB；不删除源媒体。缓存淘汰后的旧队列封面可能暂时回退占位，再次播放重建；不是已完成的全曲库封面索引。
- LocalMediaResolver 将 artwork 传给实际播放 Track；缺图时清除旧 Track 封面，避免落回在线 URL。共享播放器图片加载器支持有字节上限的 file URI，本地分支不创建 HttpClient，拒绝带远程 host 的 file URI；已有 TrackArtwork/背景及系统媒体 metadata 链路消费该 URI，实际设备展示待验收。
- Rust 测试覆盖真实 MP3/FLAC 嵌图、缓存去重、原件字节不变、坏图及超限拒绝。本地库专项 12 项通过；Flutter 缓存/本地解析器/真实 Rust 播放回归 5 项通过，定向 analyze 零问题。主机 DLL 已备份到忽略目录并更新，不提交二进制。
- 构建：cargo build -p baka-ffi（host）通过；scripts/build-arm64-v8a.bat debug 的 Rust ARM64 阶段成功，但 :app:compressDebugAssets 报宿主磁盘空间不足。Flutter 首轮也因 C 盘临时目录不足失败，将本轮 TEMP/TMP 指向 artifacts/local-artwork-temp 后主机测试通过，Gradle 压缩仍受 C 盘空间影响。未清理用户文件，未安装旧 APK 冒充新版本。

下一步：释放宿主构建空间并重建/验证内嵌封面；继续实现同名侧车→内嵌歌词读取、复用 Rust 歌词解析和现有 Flutter 展示。曲库封面批量补全、目录图片匹配、图库封面布局仍待完成，不宣称封面/歌词全部交付。本轮未修改导航/主题；Apple 编译及设备验证仍待执行。

## 切片 34：原目录侧车与内嵌歌词播放接线

状态：本切片代码、主机专项回归及完整 ARM64 构建完成（this commit）；未安装设备，歌词展示待设备验证。

- 保持切片 32 原目录引用与 Rust 扫描主入口；本片不增加单文件复制导入，也不复制、重命名或写回源音频/侧车。旧副本仅保留既有兼容恢复。
- 新增 `resolveLyrics` 批次桥协议命令，复用播放解析的来源可用性、assetId、代际、目录绑定及逐级非链接路径检查；歌词查询独立于封面/音频标签解析，不写标签库、不修改队列。
- Rust 按同名 `.lrc` → `.ttml` → `.yrc` → `.qrc` 文本候选读取，优先有效侧车，其后读取 Lofty Lyrics / UnsyncLyrics（包括 MP3 USLT）；复用既有 Rust 歌词解析、修复与时间模型，Flutter 仅转换现有展示模型。未命中返回显式空 parsedLines，避免播放器误报解析器缺少结果。
- 侧车为 UTF-8（支持 BOM），每份最多 256 KiB；空白、非法 UTF-8、NUL、超限、非普通文件跳过；路径 canonical 后仍限定在绑定根目录。内嵌探测沿用 8 MiB/16,384 次读取预算，最多检查 32 个歌词字段。现有逐时路径检查仍不是打开句柄级 TOCTOU 保证；解析预算不是完整内存/实时性能保证。
- PlayerService 绑定本地解析器时同步绑定 bridge 本地歌词入口，播放器/既有歌词消费者复用 getLyric；本地分支在在线关联、插件和在线缓存之前返回。每次读取最新侧车，库 owner 更换后丢弃迟到结果，曲目与资产身份不匹配报错。来源失联仍保留曲库记录。
- Rust 真实 MP3/FLAC 标签 fixture 覆盖内嵌读取、侧车优先与时间解析、空/损坏/超限回退和源音频字节保持；FFI 覆盖原目录歌词与缺文件/来源离线。Flutter 实际 C ABI 回归覆盖歌词读取、侧车更新不需重扫、错误身份及 owner 更换后的迟到结果。

验证：`cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1` 13 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过，测试 DLL 已备份至忽略目录后更新。`cargo test -p baka-local-library --manifest-path rust/Cargo.toml` 30 项通过。Flutter 本地播放/session/Android 目录/runtime 四文件回归 8 项通过，五个变更 Dart 文件定向 analyze 零问题。首轮 MP3 fixture 暴露通用 Lyrics 字段不对应 ID3 USLT，修正读取与 fixture 写入为 UnsyncLyrics 后全部重跑通过。

边界：用户歌词覆盖层、目录候选确认、独立翻译/罗马音侧车关联、UTF-16/GB 系编码与二进制加密侧车、大小写混合扩展名发现、歌词全文索引及设备渲染验收尚待实现/验证。同步二进制 ID3 SYLT 不作为此次已支持声明。普通无时间文本沿用既有解析/展示语义，不据此声明精确歌词跳转。未修改 iOS 平台能力或默认工作区壳层，不宣称完整本地播放器/零联网已交付。

导航回归：三个规定转场专项共 23 项通过；未改导航/主题，结果仅作主机回归，不扩展为设备全矩阵证明。

补充验证：cargo test -p baka-plugin-host --lib lyric_native --manifest-path rust/Cargo.toml 11 项通过。scripts/build-arm64-v8a.bat debug 成功，Rust ARM64 release 与 Flutter APK 均重建，产物 uild/app/outputs/flutter-apk/app-arm64-v8a-debug.apk，日志 rtifacts/local-lyrics-arm64-build.log。既有 package_info_plus KGP 警告保留；此次宿主空间足够，上一片封面改动也包含于新包，但封面/歌词实际显示尚待验证。未安装或中断设备播放；git diff --check 通过。

## 切片 35：真实设备曲库审计与富歌词接线修复

状态：实现与主机回归进行中（this commit）；尚未宣称歌词 parity 完成。纠正切片 34 只覆盖行级读取、不足以验收逐字/翻译/罗马音的验证范围。

### 真实样本与桌面参考

- 按用户要求，ADB 只读枚举 `/sdcard/Music`，共发现 12 首音频（9 FLAC、3 M4A）与 10 份 LRC。仅将审计样本拉到主机忽略目录 `artifacts/local-lyrics-audit/media`，不复制进入 App、不改写或移动设备音乐。未读取目录中的备份 JSON。设备现有安装包的 Rust 库与切片 34 构建包 SHA-256 一致，排除单纯装错旧 native 库。
- 对照桌面仓库 `D:/Github/Music/BakaMusic` / `9dd5bfc`：实际运行 `src/renderer/utils/lyric-parser.ts`，同时检查 AMLL 适配、`embedded-lyric.ts`、下载歌词序列化和 TagLib 入口；仅作行为参考，未引入 JS 运行时实现本地业务。
- 主机通过实际 C ABI 的本地库扫描/解析核查全部 12 首；ffprobe 独立提取内嵌标签作为交叉证据；另对全部 10 份侧车运行桌面与 Rust 解析。原始文件、完整歌词、设备诊断与结果 JSON 仅留忽略目录，不加入 Git。
- 查到实际缺口：本地未传入内嵌歌手上下文，影响 echo 合唱拆分；普通 LRC 独唱括号背景人声未处理；同名 `.lrc` 优先返回会遮住富格式；独立翻译/罗马音附加轨未接入；本地 QRC 文本未经过已有解密/XML 提取；对唱拆分曾把翻译中的假名注音误拆给另一声部。
- 源文件事实需单独区分：两首中文 M4A 有行级拼音但无真实逐字时间；Tales of Luria 源标签只有行级原文；大家免着惊没有歌词标签。`我不曾忘记` 的音频与增强 LRC 名称在分隔符空格上不一致，严格同名规则未选中，仍读取内嵌行级歌词；按设计保留待确认候选，不凭标题自动关联。其余多个侧车在本目录没有对应音频。

### 实现

- Rust `local_library/lyrics.rs` 独立负责候选选择及解析。仍为同名侧车优先于内嵌；同一来源内优先真实逐字、其次附加字段，固定格式次序打破同分，不靠目录枚举顺序。文本候选包括 TTML/YRC/QRC/KRC/LYS/LQE/LRC；这里 KRC 指明文内容，未增加二进制 krc1 解码。
- 内嵌歌词与 TrackArtist 一次有预算地读取，歌手上下文传给现有 Rust 修复/人声布局逻辑；内容本身的逐字时间、翻译、罗马音、注音、对唱/背景人声保留。只将时间到毫秒、文本及声部均一致的同名候选用于补充缺失字段，不按同名歌曲强行合并。
- 显式同名翻译伴随文件 `.translation.lrc` / `.trans.lrc` / `.tlrc`；罗马音 `.romanization.yrc` / `.romanization.lrc` / `.romaji.lrc` / `.roma.lrc` / `.romalrc`。共享 Rust 时间对齐规则挂接，直接操作已解析模型，避免先扁平化导致 TTML ruby/声部丢失。
- 复用 Rust QRC 有界解码及 XML LyricContent 提取，不通过插件/网络；每份输入/解码后文本继续限制 256 KiB。源路径、权限、代际和侧车非链接/根目录边界检查保留。UTF-16/GB 编码、二进制加密容器和模糊文件候选仍未接线。
- Flutter LocalMediaResolver 同步返回 translation、romanization、downloadLrc；parsedLines 的逐字起止、罗马音词时间、翻译和 ruby 直接进入既有展示模型，未在 Flutter 新写解析算法。
- 增加真实 MP3/FLAC 标签合成测试、逐字侧车胜过行级 LRC、附加轨时间、坏候选回退、QRC 解码、TTML ruby/背景人声保持、歌手上下文和假名注音保护回归。Flutter 通过实际 Rust/SQLite/FFI 断言原词 1000–1800ms、罗马音词终点 3000ms、译文及导出，不再以“有文本”代替富歌词验收。

### 未完项与审计差异

- 真实样本对照不是全格式完成证明。echo 的少量拆分词边界仍需 parity 收口；部分尾随空格的增强 LRC，桌面 AMLL 将行尾空格建成 0 时间词，随后用下一行补行尾，Rust 保留真实最后一词结束时间。这是已定位的桌面/移动行为差异，不把逐字词时间错误延长作为修复；后续需明确行级结束策略再验收。
- 设备截图/原包读取仅是调查证据，不等同新修复版实际渲染、后台及全曲播放证明。无 iOS 平台变更；没有切换默认壳层或声明全应用零联网。

验证记录（Windows host）：
- `cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：18 项通过。
- `cargo test -p baka-plugin-host --lib --test native_rich_lyrics --test desktop_lyric_parity --test amll_lyric --manifest-path rust/Cargo.toml`：60 项通过，1 项既有在线 smoke test 保持 ignore；未新增忽略项。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过，host DLL 备份到忽略目录后更新。
- `flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/local_music_session_test.dart test/android_local_directory_test.dart test/flutter_lyric_rendering_test.dart test/lyric_presentation_test.dart test/lyric_display_settings_test.dart`：20 项通过。两个修改 Dart 文件定向 analyze 零问题。
- 真实 12 首音频对照：全部行数与桌面一致；9 首在检查的文本、行起止、翻译/罗马音、声部及真实原词时间字段无差异（含 1 首空歌词）。另外 3 首差异限于上述行尾策略与 echo 1 行拆分词边界；最终主文、翻译、罗马音及声部字段均一致。10 份侧车均已实际解析；行数/翻译行数与桌面一致，不扩大为全部逐字段 parity。
- 首轮 Rust 编译发现候选关联表的借用键阻碍字段更新，换成拥有所有权的键后通过；普通 LRC 背景规则初稿误伤 A2 括号翻译，对真实侧车对照定位后收窄并新增回归，通过后重建。没有将中间失败结果写成通过。
- 原音频及完整歌词不作为测试 fixture 提交；新增回归使用合成文本和既有短音频 fixture。未变更导航/主题，本片未重跑三个导航专项；先前结果不作为本片新增验证。

## 切片 36：本地曲库基础搜索

状态：本地搜索代码、协议接线和 Windows host 回归完成（this commit）；搜索尚未覆盖歌词全文、拼音/首字母或繁简归一化索引。

- SQLite 升至 v4，为 `track_metadata` 增加持久化 `search_text`。新写入或更新的 parsed 标签把标题、艺术家和专辑以小写索引；旧库迁移保留已有 JSON 标签并建立回填索引。原始 locator 作为独立搜索字段参与查询。
- Rust `search` 使用 source + assetId keyset 分页，限制 query 不能为空、长度不超过 256，单页 1–256；LIKE 通配符按字面转义。结果包含未解析和 stale 资产的当前元数据，不改变路径身份或播放校验。
- FFI 增加严格的 `search` action；Dart `LocalLibraryService.searchMetadata` 复用 `LocalMetadataEntry` 模型。`LocalTrackList` 增加 250ms 防抖搜索、清除按钮、搜索结果 keyset 上一页/下一页，并用请求序号丢弃旧查询结果。
- 搜索范围当前明确为标题、艺术家、专辑和原始路径。歌词全文、命中行/时间、拼音/首字母、繁简归一化、筛选排序和智能歌单条件仍需独立索引/规则实现，不应由当前 `search_text` 代替。

验证（Windows host）：`cargo test -p baka-local-library --manifest-path rust/Cargo.toml -- --test-threads=1`：31 项通过；`cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：19 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过。`flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_library_service_test.dart`：6 项通过，覆盖防抖、keyset 游标、清除、实际 C ABI 搜索及空 query 拒绝。导航/主题未改，本片不扩展为导航或设备证明。

## 切片 37：Unicode 本地歌词侧车解码

状态：Rust 实现与 Windows host 专项回归完成（this commit）；未构建或安装新 APK，设备展示待验证。

- 同名歌词及显式翻译/罗马音伴随文件共用 Rust 编码入口，支持 UTF-8（有/无 BOM）与带 BOM 的 UTF-16 LE/BE，保留中日文和代理对字符。无 BOM 的 UTF-16、GB 系编码及 UTF-32 不作为支持范围，不猜测编码或用替换字符掩盖损坏。
- 输入文件和解码后的 UTF-8 文本分别受 256 KiB 限制；逐字符解码时检查膨胀预算，拒绝奇数字节、孤立代理项、NUL、空白文档与非法 UTF-8。沿用根目录、非链接路径校验、候选排序和坏候选回退，不修改媒体或侧车。
- 新增两项测试覆盖两种字节序、emoji、翻译伴随轨、时间戳、UTF-8 BOM、损坏编码与预算边界；扩展真实 MP3/FLAC 标签 fixture，验证损坏 UTF-16 侧车回退内嵌富歌词，音频及侧车字节保持不变。

验证：`cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：21 项通过、0 失败、0 忽略；修改文件 rustfmt 完成，`git diff --check` 通过。未修改 Flutter 导航/主题或 iOS 平台能力，未运行导航专项，不扩大为设备或完整歌词 parity 证明。

下一步：GB 系编码策略、大小写扩展名发现、用户确认的歌词候选/覆盖层及设备富歌词渲染仍待实现或验证；本地四页壳层、分类、收藏/歌单接线和全链网络隔离继续保留未完成状态。

## 切片 38：大小写混合歌词扩展名发现

状态：Rust 实现、Windows host 专项回归与主机库构建完成（this commit）；未构建或安装 Android APK，大小写敏感设备文件系统与实际渲染仍待验证。

- 本地歌词请求在已校验媒体的同一目录中枚举一次，识别 `.LRC`、`.YrC` 等 ASCII 大小写混合格式扩展名；显式伴随文件如 `.translation.LRC`、`.romanization.YRC` 同样生效。复用已有解码、富格式优先排序、翻译/罗马音挂接及坏候选回退，不引入 Flutter 解析逻辑。
- 只忽略最后一个格式扩展名的大小写；歌曲文件名主体、空格、Unicode 以及 `translation` / `romanization` 等伴随标记仍要求完全一致，不自动关联近似名称。同一后缀优先标准小写文件名；没有标准名且存在多个大小写变体时跳过该后缀，避免目录枚举顺序决定歌词。候选确认界面仍待实现。
- 最多处理 16,384 个目录项，额外读取一项判断是否超限；只保存固定 15 个支持后缀的候选状态，不递归、不读取无关文件内容。枚举中断或超限时丢弃部分匹配结果，仅保留精确标准文件名读取；超大单目录中的混合大小写发现不在本片支持范围。该预算不是设备延迟保证。
- 继续核验父目录/候选根目录边界和非链接文件路径，保留每份文件及解码后的 256 KiB 限制；请求间不缓存目录快照，侧车原地更新后下次读取即可生效。源文件只读，既有路径检查不扩大为打开句柄级 TOCTOU 保证。
- 新增四项测试：混合扩展名逐字/翻译/罗马音保留与文件更新、歧义及枚举顺序独立、目录项预算与读取错误、拒绝递归/根目录外/伪装为文件的目录。大小写冲突通过合成目录条目在 Windows host 验证，不宣称已实测 Android 文件系统；既有 FFI 身份/权限回归改用 `.LrC` 侧车验证协议接线。

验证：`cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：25 项通过、0 失败、0 忽略；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过；修改的歌词模块 rustfmt 完成，`git diff --check` 通过。未修改 Flutter 导航/主题、iOS 平台能力，未运行导航专项或新增设备验收。

下一步：歌词候选确认/覆盖层、GB 系编码策略及设备富歌词渲染仍待推进；本地四页壳层、分类、收藏/歌单和全链网络隔离继续保留未完成状态，不以本片歌词兼容性改进代替完整本地播放器交付。

## 切片 39：P0 本地收藏与播放器统一接线

状态：Rust/Flutter 实现与 Windows host 验证完成（this commit）；未构建或安装 Android APK，无新增真机证明。继续完善 P0，不以歌词兼容性切片数量作为进入 P1 的依据。

- 独立本地库升级 SQLite v5，收藏外键引用稳定 `trackId`。Rust 在事务中核对 trackId/assetId 对应关系，写入显式目标状态，重复请求幂等；扫描不会覆盖收藏，文件缺失或来源离线时仍能浏览/取消收藏。版本迁移失败回滚，不触碰源音频。
- `isFavorite` / `setFavorite` / `favoritePage` 经严格 FFI 与既有串行 Dart owner 接线；普通列表和搜索结果附带收藏状态。收藏页按来源和 assetId keyset 分页（每页上限 256，UI 50），可继续搜索标题/艺术家/专辑/路径，不在 Flutter 全量拉库过滤。
- 当前本地列表增加 48dp 心形收藏按钮及「全部曲目 / 我喜欢」筛选，沿用共享卡片；离线不禁用收藏。写入完成才更新显示，失败内联提示，重复点击禁用；外部收藏变更刷新当前页且不主动跳回顶部；切换来源后丢弃旧操作的错误提示。当前「我喜欢」只覆盖选中来源，跨来源总览和独立歌单页仍待完成。
- `PlayerService.setLocalMediaResolver` 同步绑定本地收藏 owner，既有 `LibraryService` 的本地收藏查询/切换/移除路由到 Rust；播放器、通知栏和本地列表共享修订通知。没有打开本地 owner 时不回退写入 legacy 收藏；在线曲目仍走原存储。收藏操作不改变队列、播放源或位置。
- Android 本地入口在显示前按每批 100 条读取 legacy 本地收藏，只凭稳定 trackId/assetId 让 Rust 核对并迁入；native 成功后才移除对应 legacy 行。中断后幂等重试，无法对应、损坏 JSON 记录保留，在线记录不迁移。两个数据库不是跨库原子事务；该迁入发生在本地页面可用之前，失败显示既有入口重试，不假装迁移已完成。
- 新 native 收藏不属于旧在线「我喜欢」全量列表或备份 v3；本地备份需按设计增加独立版本化区块，仍未交付。不得将旧备份导出描述为已覆盖新本地收藏。

验证（Windows host）：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml -- --test-threads=1`：33 项通过，含新增收藏生命周期与 v4→v5 迁移/冲突回滚；覆盖缺失、来源离线、重复扫描、分页、搜索、错误身份与重开。
- `cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：25 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。主机 DLL 备份到忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_library_service_test.dart test/local_music_view_test.dart test/local_playback_test.dart test/android_local_music_runtime_test.dart test/library_playlist_actions_test.dart`：23 项通过。实际 C ABI 验证收藏及重开；播放器回归验证通知栏取消收藏、共享按钮再收藏、旧数据迁入与在线记录保留，音频 sink 仍为 host fake，不能替代设备出声。
- 8 个修改 Dart 文件定向 analyze 零问题；初轮样式提示已修正。`git diff --check` 通过。未变更导航/主题或 iOS 平台能力，未运行导航三专项，不扩展为完整导航/设备矩阵证明。

### 阶段判断与下一步

P0 尚未退出：普通本地歌单、跨来源浏览/收藏总览、冷启动队列恢复与来源重绑定、默认四页本地壳层、全链联网隔离及设备验收仍需完成。下一片优先普通歌单与稳定本地 ID 接线，随后收口启动恢复/壳层及隔离。P1 的重逢、智能歌单、CUE、搬家关联、整理撤销和高级歌词索引暂后置；设备发现的阻断播放问题继续优先修复。

## 切片 40：P0 普通本地歌单基础管理

状态：Rust/Flutter 实现与 Windows host 回归完成（this commit）；本轮未构建/安装 Android APK，无新增设备证明。仍在 P0，普通歌单完整播放与排序体验尚未验收。

- 独立库升级 SQLite v6，新增普通歌单与稳定 trackId 引用表，不复制媒体、不复用在线歌单表。支持创建、改名、删除、添加/移出曲目；允许跨来源引用，失联曲目不被扫描自动移出，来源状态随分页结果返回。
- Rust 校验标题（修剪首尾空白、1–120 字符、拒绝控制字符）和 trackId/assetId 对应关系。添加/移出显式目标状态幂等，重复添加不重复条目；追加位置由事务分配且不复用已删除尾部位置，移出再添加排到末尾。事务失败同时回滚条目和序号；删除歌单级联删除引用，不删除资产、收藏或源文件。
- 歌单列表使用 id keyset、歌单曲目使用追加位置 keyset，单页上限 256、UI 50；位置以十进制字符串跨 FFI。查询不在 Flutter 拉取全库过滤；本片不提供拖动排序或稳定查询快照，分页期间变更可能反映到后续页。
- 本地音乐工具卡新增「本地歌单」，曲目卡新增「添加到歌单」。列表和选择器复用新的普通次级页，使用 `AdaptivePageRoute`；支持创建、改名、确认删除、浏览、移出和单曲播放。来源不可用/文件缺失时禁用播放，仍可整理引用；写入期间防重复点击，错误内联呈现。添加/移出/改名不改变当前播放队列。
- 页面由原有本地 session 持有数据库及播放回调，不创建第二套播放器。按曲目点击目前仍调用既有单曲播放入口；未将“歌单可打开”写成“整单连续播放已完成”。新建歌单使用 native UUID，创建命令不具备响应丢失后的跨请求去重保证，后续批量任务/恢复设计需单独处理。
- 新歌单与在线歌单、备份 v3 分离；没有迁移 legacy 在线或混合歌单，没有新增本地备份区块。整单播放、批量添加、拖动排序、固定歌单、跨来源管理与本地备份继续保留未完成状态。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml -- --test-threads=1`：36 项通过；新增三项覆盖跨来源/顺序/重复添加/移出再添加、离线与缺失保留、重开、删除不影响收藏、输入与分页约束、事务回滚和 v5→v6 迁移冲突回滚。
- `cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：25 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。host DLL 备份至忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_playlists_page_test.dart test/local_playlist_service_test.dart test/local_track_list_test.dart test/local_music_view_test.dart test/local_library_service_test.dart test/local_playback_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：43 项通过。新增实际 C ABI 歌单服务测试，新增页面测试覆盖操作/删除确认/错误、选择器 AdaptivePageRoute、无额外播放和明暗/横竖屏 200% 字体；三项规定导航回归通过，沿用其首帧/中间帧/嵌套/手势取消与完成覆盖，不扩大为设备全矩阵证明。
- 六个变更/新增 Dart 文件定向 analyze 零问题，`git diff --check` 通过。初轮 mock 字段名与接口方法冲突已修正；横屏大字体测试在 ensureVisible 后补等布局帧再点击，通过实际命中验证，未关闭命中警告或移除测试。未修改 iOS 平台能力。

下一步优先：普通歌单到稳定本地播放队列的整单接线（包括失联条目策略和恢复），随后收口来源/冷启动恢复、纯本地壳层及全链网络隔离；继续按 P0 退出条件推进，暂不转入智能歌单/重逢等 P1 能力。


## 切片 41：P0 歌单整单快照播放

状态：实现与 Windows host 验证完成（this commit）；未构建/安装 Android APK，无新增设备出声证明。继续推进 P0。

- Rust 新增 `playlistPlayback`：在同一 SQLite 读事务中按歌单追加位置读取完整快照，跨越 UI/数据库分页；过滤数据库已标记文件缺失或来源不可用的条目并返回跳过数量。后续整理、扫描或删除歌单不会改写已取得的快照，也不主动改写播放器队列。
- 快照最多接受 10,000 条歌单引用，可播放条目的序列化数据总量上限 8 MiB；超限整个请求失败并明确提示拆分，不静默截断。此上限是本片整单播放的交付限制，并非大曲库验收完成。无数据库迁移。
- 歌单详情卡新增「播放全部」。确认框展示入队/跳过数量及替换当前队列的效果；取消、空结果、读取失败、超限或请求返回前离页均不触发播放。确认后一次性传递稳定 trackId/assetId 到 Android session 的共享 PlayerService，保留现有随机/循环设置。普通行点击仍为既有单曲播放入口。
- 快照可用性来自数据库，不等同于文件仍可打开。开始播放/下一曲继续走原有本地解析与文件校验；快照之后权限撤销或文件消失可能导致播放报错，仍不回退在线来源。本片不实现播放时自动跳过新失联文件，也不实现冷启动来源重绑定/队列恢复。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml -- --test-threads=1`：37 项通过；新增 300 条跨页顺序、缺失/离线跳过、大小预算失败释放事务、删除后快照保留回归。
- `cargo test -p baka-ffi --lib local_library --manifest-path rust/Cargo.toml -- --test-threads=1`：25 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。host DLL 备份到忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_playlists_page_test.dart test/local_playlist_service_test.dart test/local_track_list_test.dart test/local_music_view_test.dart test/local_library_service_test.dart test/local_playback_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：45 项通过。实际 C ABI 验证快照身份/顺序/离线过滤；页面验证 60 首完整入队、确认取消、空结果、失败和请求中离页；共享播放器使用真实 Rust/SQLite 快照，删除原歌单后仍能解析两首本地文件并切换下一曲，音频 sink 为 fake。包含既有三个导航专项。
- 七个 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未修改 iOS 平台能力，host 手势回归不扩大为 iOS 设备证明。

下一步：继续 P0 的来源重绑定与冷启动队列恢复、默认纯本地壳层和全链网络隔离；歌单排序/批量操作仍待补齐。P1 智能歌单、重逢等后置。


## 切片 42：P0 本地队列静默恢复与惰性曲库重绑定

状态：实现及 Windows host 回归完成（this commit）；未安装 APK、未做进程杀死/设备冷启动验证。仍未达到 P0 退出条件。

- 修复恢复队列后直接点击播放器必须先打开本地页面的问题：Android 启动只注册准备回调，明确播放本地曲目且 resolver 尚未绑定时才调用应用级 `AndroidLocalMusicRuntime.open()`。复用原有单实例打开、已保存目录校验及绑定过程，不触发目录选择、权限申请或扫描；打开失败保留队列并允许再次点击重试。
- 重绑定在歌词和音频解析之前完成；等待期间切曲/清空队列后，旧播放 token 不得继续解析或安装音源。页面与播放器复用同一曲库 owner，页面退出不关闭播放中的数据库。
- Rust 队列快照提供启动策略：含本地曲目的队列（包括 legacy 混合队列）不因旧自动播放开关而出声；当前为本地音乐时从曲首恢复，不套用旧全局精确断点。保留稳定 trackId/assetId、队列次序及选中项；纯在线 legacy 恢复行为保留。本片并非完整工作区网络闸门，main 的在线服务初始化仍待收口。
- 复用现有 `player.state.v1` 持久化，不新增媒体路径/权限快照或第二套播放器。尚无本地/在线独立队列命名空间、contextId/队列修订号、听书断点、重排选择和「继续听」卡片；不能把本片描述为完整播放上下文恢复。已绑定 owner 后发生权限变化的重新授权入口仍需完善。

验证：
- `cargo test -p baka-ffi --lib playback_queue --manifest-path rust/Cargo.toml`：11 项通过，新增本地/混合/在线启动策略与静默恢复测试；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。host DLL 备份到忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/playback_restore_test.dart test/android_local_music_runtime_test.dart test/android_local_directory_test.dart test/playback_loading_test.dart`：12 项通过。实际 Rust/SQLite 关闭重开、持久化身份恢复、旧自动播放设置不触发本地准备/播放、曲首恢复、重绑定失败重试及清空队列竞态均通过。目录恢复另覆盖不扫描/不申请权限、权限撤销、离线与挂载路径变化；音频 sink 与平台权限通道为 host fake，不是设备证明。
- 四个变更 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未改导航/主题或 iOS 平台实现。

下一步继续 P0：默认纯本地壳层、全链网络隔离、独立播放上下文及来源恢复体验；再做 Android 冷启动/后台设备闭环。P1 暂后置。


## 切片 43：P0 托管音频来源离线恢复

状态：实现与 Windows host 回归完成（this commit）；无新增 Android 设备证明。

- 修复旧托管目录 `local_music_imports` 消失后恢复流程直接跳过、来源仍显示可用的问题。平台适配层分页查找已注册的托管来源，调用既有 Rust 事务标记离线并保留浏览入口；全新安装不创建空来源。
- 来源代际、旧任务失效与引用保留仍由 Rust 管理。本片不删除资产或收藏/歌单，不扫描媒体、不改队列。重复离线恢复保持同一代际；目录回来后原恢复路径重新绑定既有来源和稳定身份。
- 此处是恢复时检查，不是目录实时监控；已打开会话期间的自动检测/重新授权入口仍待完善。继续 P0，不扩展为完整故障恢复或 P1 交付。

验证：
- `flutter test --no-pub --concurrency=1 test/android_local_music_runtime_test.dart test/android_local_directory_test.dart test/local_playback_test.dart`：7 项通过。扩展真实 Rust/SQLite 生命周期测试，覆盖目录暂移、来源离线、解析拒绝、收藏/歌单保留、重复恢复幂等、数据库重开、目录回归重新绑定且不扫描/不改队列；平台音频仍为 host fake。
- 两个变更 Dart 文件定向 analyze 零问题；`git diff --check` 通过。未修改 native 代码、导航主题或 iOS 实现。

下一步仍为 P0 的默认纯本地壳层、全链网络隔离、来源恢复交互及 Android 冷启动/后台设备验收。


## 切片 44：P0 单来源探测异常隔离

状态：实现与 Windows host 验证完成（this commit），Android 设备待验。

- Android 目录恢复逐来源捕获平台探测的 `PlatformException`，通过既有 Rust 来源事务标记离线，继续恢复后续分页中的目录。一个卷探测失败不再使整个本地 session 打开失败；来源引用保留，下次恢复探测成功可重新绑定。
- 仅处理平台探测异常；未知响应格式、数据库错误和绑定失败仍向上传递，未把所有故障静默吞掉。没有新增扫描、权限请求或队列修改；来源代际与失效策略沿用 Rust。
- `flutter test --no-pub --concurrency=1 test/android_local_directory_test.dart test/android_local_music_runtime_test.dart test/local_playback_test.dart`：9 项通过。新增失败来源/后续分页恢复、下次重试恢复与非法协议响应拒绝回归；平台探测为 mock，播放测试音频 sink 为 fake。
- 两个变更 Dart 文件定向 analyze 零问题，`git diff --check` 通过；未改导航、主题、native 代码或 iOS 实现。

范围仍为 P0 的故障恢复增量；默认纯本地壳层、全链网络隔离、来源恢复交互及设备验收未完成，暂不推进 P1。


## 切片 45：P0 主动重扫探测失败状态修复

状态：实现与 Windows host 回归完成（this commit）；Android 实机待验。

- 主动重扫现与启动恢复共用已保存目录探测处理。平台探测抛出异常时，调用原有 Rust 来源事务标记离线，刷新选中来源并报告不可用，不进入扫描；保留再次主动重扫的路径。
- 探测恢复后，重试可进入原有目录导入/扫描流程。新目录选择仍严格报错，未知平台响应/相对路径不会被转换为正常离线结果。业务状态与代际管理继续复用 Rust，未添加 Dart 曲库规则。
- `flutter test --no-pub --concurrency=1 test/android_local_directory_test.dart test/android_local_music_runtime_test.dart test/local_playback_test.dart`：11 项通过。新增重扫异常标记离线、再次点击重试、非法平台路径拒绝测试；已有目录恢复与真实 Rust/SQLite 播放回归通过，平台探测及音频输出仍为 host fake。
- 两个 Dart 文件定向 analyze 零问题；`git diff --check` 通过。未修改导航/主题或 iOS 实现。

P0 仍缺默认纯本地壳层、全链网络隔离、完整来源恢复交互及设备验收；本片不宣称 P0 完成。


## 切片 46：P0 已保存来源浏览与切换

状态：Flutter 接线及 Windows host 回归完成（this commit）；Android 设备待验。

- 本地工具卡新增可展开的「浏览来源」，直接复用 Rust `sourcePage` keyset 查询，每页 50 项，提供上一页/下一页及原游标刷新重试。仅展开时读取，不全量拉取来源；展示来源名称和可用/离线/待授权状态，不展示内部 grantRef。
- 离线和待授权来源仍可选中查看，使用既有 `LocalMusicSession.selectSource`；不启动目录选择、授权或重扫，也不修改播放队列。沿用 session 取消当前扫描的行为，并在入口明确提示；需要更新文件时使用独立的重扫按钮。
- 复用现有卡片、Miuix 48dp 按钮与可滚动布局，无新增路由或主题变更。读取有请求代际保护，更换曲库 owner 后旧响应不能覆盖新视图；操作忙时禁用选择。首次从无来源视图进入曲目视图会重建头部并收起来源区域。
- `flutter test --no-pub --concurrency=1 test/local_source_browser_test.dart test/local_music_view_test.dart test/local_music_session_test.dart` 初轮 7 项通过；新增页面接线测试后重跑前两文件，7 项通过（另 session 测试 1 项已通过）。覆盖惰性读取、离线选择、50 项分页及原游标重试、旧 owner 响应隔离，以及选择已保存来源后显示曲目列表且不调用目录选择/重扫。已有真实 Rust session 测试验证队列不变。
- 四个 Dart 文件定向 analyze 零问题；`git diff --check` 通过。未修改 native 或 iOS 平台实现；host 测试不替代设备证明。

仍处于 P0：此入口不是来源删除/搬家关联管理器；默认纯本地壳层、全链网络隔离及设备冷启动/后台验收继续待完成。


## 切片 47：P0 来源浏览状态同步

状态：实现及 Windows host 回归完成（this commit），设备待验。

- 来源浏览接入现有 session 修订号。已展开时，扫描终止、来源切换等 session 更新触发当前页重新查询，避免重扫失败后仍展示旧可用状态；保留游标和上一页历史，不跳回第一页。收起时保持惰性读取。
- 查询沿用 Rust 分页，Flutter 仅处理 UI 失效通知；连续修订复用请求代际隔离，旧结果不能覆盖最新来源状态。未引入全库查询、扫描、权限请求或队列修改。
- `flutter test --no-pub --concurrency=1 test/local_source_browser_test.dart test/local_music_view_test.dart test/local_music_session_test.dart`：9 项通过。新增第二页连续修订、乱序返回保留最新离线状态、游标保持及收起不查询回归。
- 三个 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未改变导航、主题或 iOS 平台实现；host 测试不代表 Android 实机验证。

继续 P0；默认纯本地壳层、全链网络隔离及冷启动/后台设备验收仍未完成。


## 切片 48：P0 跨来源收藏查询接口

状态：Rust/C ABI/Dart 服务接口及 Windows host 验证完成（this commit）；总览 UI 尚未接线，不能视为用户可用的跨来源收藏功能。

- 新增 `allFavoritesPage`，复用 Rust 收藏查询、搜索转义和元数据映射，去掉单来源限制。按稳定 assetId keyset 分页，上限 256，Dart 默认每页 50；不在 Flutter 拉取全库再过滤。
- 离线来源与缺失文件引用不被排除，保留恢复/整理入口；响应携带 asset.sourceId。查询结果不是可播放保证，总览 UI 后续须读取来源状态并复用本地解析校验。现有 `favoritePage` 仍限定原来源，未改变在线收藏或数据库 schema。
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml`：37 项通过；`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过。host DLL 备份至忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_all_favorites_test.dart test/local_library_service_test.dart test/local_track_list_test.dart`：9 项通过。新增实际 C ABI 测试覆盖两来源分页、游标结束、搜索/通配符转义、非法上限/空搜索、离线与重开保留、取消收藏及原来源隔离。
- 两个 Dart 文件定向 analyze 零问题；`git diff --check` 通过。未变更导航、主题或 iOS 实现，无设备证明。

下一步接跨来源收藏总览 UI 和来源可用性呈现；默认纯本地壳层、全链网络隔离及设备验收仍属 P0 未完成项。


## 切片 49：P0 跨来源收藏总览界面

状态：正式本地入口接线与 Windows host 回归完成（this commit）；Android 设备待验。

- 本地工具卡新增「全部本地收藏」，即使尚未选中目录也可进入；可返回来源曲目，或选择来源退出总览。复用同一 `LocalTrackList`、搜索、50 条 keyset 分页、收藏更新通知、取消收藏及添加歌单入口；查询使用切片 48 的 Rust API，不全库加载过滤。
- 每页仅查询该页涉及的不同来源（最多 50 个），逐曲展示来源名称及离线/待授权状态；文件缺失或对应来源不可用时禁用播放，仍可整理收藏。来源查询失败按整页读取失败处理，可刷新重试。状态读取不是文件可播放保证，点击仍交给既有本地 resolver 校验，无在线回退。
- 单来源/总览切换清理旧搜索和游标，请求代际覆盖来源详情查询，过期结果不可回灌；不改变 session 的当前目录或播放队列。选择来源仍沿用取消扫描的既有语义。没有新路由、主题或播放器。
- `flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_music_view_test.dart test/local_all_favorites_test.dart`：15 项通过。新增无需选中来源打开/返回、离线收藏可移除不可播放、混合来源逐项权限判断及稳定 trackId/assetId 播放参数；实际 C ABI 查询测试仍通过。
- 四个 Dart 文件定向 analyze 零问题；`git diff --check` 通过。未修改 native 或 iOS 平台实现；无新增设备证明。

P0 仍未结束：默认纯本地壳层、全链网络隔离、分类/歌单排序、完整播放上下文与设备验收继续待完成。


## 切片 50：P0 曲目点击前来源状态复查

状态：实现与 Windows host 回归完成（this commit），Android 设备待验。

- 单来源曲目列表及跨来源收藏在调用播放回调前，重新读取所选曲目的 Rust 来源记录。已被标记离线/待授权时更新列表状态并显示播放失败，不提交新播放队列；来源读取失败同样不调用播放器。
- 来源检查期间沿用请求代际保护，切换列表/离页后迟到响应不能触发播放。检查只读取已存状态，不发起授权、扫描或网络请求；检查之后文件/权限仍可能变化，实际播放继续由本地 resolver 校验，不声称消除全部文件生命周期竞态。
- `flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_music_view_test.dart test/local_playback_test.dart`：17 项通过。新增列表显示后来源撤权标记、播放回调不触发及检查期间离页回归；初轮测试提示文案断言用词不符已修正，最终全通过。
- 两个 Dart 文件定向 analyze 零问题，`git diff --check` 通过；未修改导航、主题、native 或 iOS 平台实现。

仍在 P0；默认纯本地壳层、全链网络隔离及设备验收继续待完成。


## 切片 51：P0 歌单播放前来源复查

状态：实现与 Windows host 回归完成（this commit）；Android 设备待验。

- 歌单单曲入口在提交播放回调前重新读取对应来源；整单播放在确认框返回后复查快照首曲来源。来源已标记不可用/读取失败时不提交新队列，页面显示操作失败并允许重试。
- 检查期间离页不触发迟到播放。确认后仍使用原快照顺序，不重新生成歌单或静默修改已确认曲目数量；后续曲目的来源与文件变化继续由播放器本地 resolver 校验。本片不实现后续失联曲目自动跳过，也不保证检查后文件仍存在。
- `flutter test --no-pub --concurrency=1 test/local_playlists_page_test.dart test/local_playlist_service_test.dart test/local_playback_test.dart`：12 项通过。新增单曲来源变化、确认期间首曲离线、恢复后重试和检查期间离页覆盖；实际 C ABI 歌单及本地播放器回归通过，音频 sink 为 fake。
- 两个 Dart 文件定向 analyze 零问题（初轮括号样式提示已修正），`git diff --check` 通过。未改路由/主题、native 或 iOS 平台实现。

继续 P0；默认纯本地壳层、全链网络隔离和设备验收仍待完成。


## 切片 52：P0 普通歌单上移/下移排序

状态：Rust、C ABI、Flutter 接线与 Windows host 验证完成（this commit）；Android 设备待验。

- Rust `movePlaylistTrack` 在 immediate 事务内校验歌单、trackId/assetId 及调用方读取的位置；查询数据库中的相邻曲目并交换排序位置，支持跨分页边界。首/尾无邻居返回 false；非法方向、身份不匹配或当前位置不符拒绝操作。使用尚未占用的 next_position 作为事务内临时槽，遵守唯一/正数约束，失败全部回滚；不修改 next_position，不迁移 schema。
- 歌单曲目卡新增 48dp「上移」「下移」按钮，离线/缺失曲目亦可整理，忙时禁用重复点击，成功后刷新当前页，错误保留刷新重试入口。位置现表示可重排顺序，已不再仅是追加时刻；浏览分页不是稳定查询快照，跨页移动会将曲目移入相邻页。
- 已生成或正在播放的队列保持原顺序，只有下一次明确「播放全部」才采用新顺序。不实现拖动、批量排序、contextId/队列修订号或重排后的书签选择；位置比较也不等同于持久化操作 ID 去重，移走又移回后的 ABA 情况不在其保证内。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml`：38 项通过；新增边界、跨页邻居、错误身份/方向/旧位置、交换中 SQL 故障回滚、离线整理及重开保留测试。`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过，host DLL 备份到忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_playlists_page_test.dart test/local_playlist_service_test.dart test/local_playback_test.dart`：13 项通过；实际 C ABI 验证排序/过期请求和快照保留，页面验证离线排序不播放与失败反馈，既有横竖屏明暗/200% 字体测试通过。进一步增强播放器用例后单独重跑通过：播放中排序不改变 native 队列或音源，下一曲仍按原顺序；音频 sink 为 host fake。
- 五个变更 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未修改路由、主题或 iOS 实现。

下一步继续 P0 的默认纯本地壳层、全链网络隔离、播放上下文恢复与设备验收，暂不进入 P1。


## 切片 53：P0 收藏及搜索结果整单播放

状态：Rust/C ABI/Flutter 正式入口接线与 Windows host 验证完成（this commit），Android 设备待验。

- 新增 Rust `favoritesPlayback`，在同一 SQLite 读事务内使用与总览一致的搜索条件和 assetId 顺序跨页读取，过滤数据库已知缺失/来源不可用曲目并返回跳过数量。缓存本次快照的来源状态，不在 Flutter 逐页拼接；后续收藏变化不改写取得的快照。
- 结果上限 10,000 条匹配收藏（含跳过条目），可播放条目序列化总量上限 8 MiB。超限整个请求失败，提示缩小搜索范围，不静默截断；无 schema 迁移。搜索为现有基础元数据/文件名搜索，不包括歌词全文。
- 收藏总览新增「播放全部收藏」，有搜索词时显示「播放收藏结果」。确认框明确替换队列和入队/跳过数量，空结果、取消、查询失败或过期/离页响应均不提交队列。确认后复查首曲来源，使用原快照接现有共享播放器，保留随机/循环设置；实际文件与后续曲目仍由本地 resolver 校验。
- 复用现有曲目卡片、48dp 按钮和搜索/分页，不新增路由或第二套播放会话。歌曲不是按收藏时间排序；单来源收藏筛选暂不提供整单入口。快照之后失联条目的自动跳过、上下文书签仍待后续。

验证：
- `cargo test -p baka-local-library --manifest-path rust/Cargo.toml`：39 项通过，新增 300 条跨页有序快照、过滤搜索、空搜索拒绝、序列化预算失败释放事务、离线全部跳过及原快照保留。`cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过；host DLL 备份到忽略目录后更新，不提交二进制。
- `flutter test --no-pub --concurrency=1 test/local_track_list_test.dart test/local_music_view_test.dart test/local_all_favorites_test.dart test/local_playback_test.dart`：初轮 19 项通过。新增离页测试并增强搜索词传递后，单独重跑 `test/local_track_list_test.dart` 12 项通过。覆盖确认取消/60 首完整入队/空结果、搜索条件传递、离页不播放；实际 C ABI 验证跨来源快照、离线计数、过滤与取消收藏不改变旧快照。
- 五个 Dart 文件定向 analyze 零问题（初轮括号样式提示已修正），`git diff --check` 通过。未改 iOS 平台实现；host 音频 sink 为 fake，无设备证明。

继续 P0 的默认纯本地壳层、全链网络隔离、播放上下文恢复及设备验收，暂不转入 P1。


## 切片 53：P0 策略先行启动协调器

状态：启动协调器模块与 Windows host 测试完成（this commit）；尚未替换 main，现有启动行为未改变，不属于纯本地启动或零联网验收完成。

- 新增 `WorkspaceStartup`，先等待工作区偏好恢复/持久化成功，再执行本地初始化；仅 Rust 工作区选择在线时才执行显式列出的在线初始化步骤。每步申请能力许可、执行前后校验 epoch，初始化中切回纯本地会阻止后续步骤。
- 同一启动 owner 合并并发调用；部分失败后不自动重放已有初始化步骤。各在线 producer 仍必须在真实请求边界校验许可并实现停止/清理，本模块不能替代传输层网络闸门，也不承诺撤销已经启动的服务。
- 测试复用实际 C ABI 的独立 Rust engine，覆盖默认本地无在线回调、记住在线模式的初始化次序、并发启动合并、策略恢复失败无副作用、初始化中 relock 阻止后续服务及失败后不重放。
- `flutter test --no-pub --concurrency=1 test/workspace_startup_coordinator_test.dart test/workspace_service_test.dart` 初轮 30 项通过；补充两项失败/切换测试后单独重跑启动测试 4 项通过。两个 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未修改 native、导航主题或 iOS 实现，无设备证明。

下一步必须接线：替换 main 的无条件插件/更新/下载恢复初始化，建立纯本地壳层与在线惰性生命周期，逐请求路径补能力校验并验证请求计数；不能仅调用协调器后继续无条件启动 legacy 在线服务。


## 切片 54：P0 启动失败的逆序清理

状态：协调器模块实现与 Windows host 验证完成（this commit）；仍未接 main，不改变当前产品启动行为。

- 在线启动步骤必须提供 stop 回调，启动前先登记，因此启动中途失败或许可失效会逆序清理所有已尝试步骤。未开始的步骤不清理，本地初始化不被在线回滚影响。
- 一个 stop 抛错后继续清理其他步骤；全部清理成功时保留原启动异常，清理失败时抛出带原始原因和清理错误列表的 `WorkspaceStartupFailure`。调用者不得把清理失败当成网络隔离成功。失败启动不自动重放。
- stop 必须支持部分初始化；本片不提供各生产服务的具体清理实现，不处理成功启动后的模式切换或悬挂 stop 超时，也不能撤销已发送请求。传输层仍需 Rust 能力许可复查。
- `flutter test --no-pub --concurrency=1 test/workspace_startup_coordinator_test.dart test/workspace_startup_test.dart`：7 项通过，覆盖逆序、部分失败、清理失败继续、失败重入不重复和原有策略启动探针；两个 Dart 文件定向 analyze 零问题，`git diff --check` 通过。初轮测试参数替换误及 jsonEncode 已修复并重跑。

下一步仍须把策略先行入口、在线生产服务生命周期和纯本地壳层接入生产启动；本片不是零联网或 P0 完成证明。


## 切片 55：P0 生产 LX 更新轮询停止语义

状态：生产 RustBridge 生命周期修复与 Windows host 回归完成（this commit）；工作区主入口仍未接线，不能宣称默认纯本地或零联网。

- `stopLxUpdates` 除取消定时器外，递增检查代际并清空 Dart 待处理事件；停止期间显式轮询直接返回。旧检查返回后不得提交更新或发布错误；立即重新启动也不能复活旧检查结果。
- 复用已有生产更新路径，没有新增插件执行机制或业务解析。正在 native 内执行的 HTTP 请求不会因此被取消，已进入 `_commit` 的提交也不回滚；这些边界仍需要 Rust 工作区许可与服务停止接线。本片只保证停止后迟到检查结果不再进入新的提交。
- `flutter test --no-pub --concurrency=1 test/lx_plugin_updates_test.dart`：通过。真实本机 HTTP 服务延迟响应，验证停止/立即重启后不写插件配置、不替换版本、不覆盖错误；停止期间显式轮询无新增请求，原有更新验证/保存回滚/移除来源竞态仍通过。
- 两个 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未改路由/主题或 iOS 平台实现，无设备证明。

下一步仍是纯本地壳层与 main 接线、在线生产服务停止清理及全链许可控制；本片不替代该闭环。


## 切片 56：Android 本地启动验证入口

状态：生产 main 的可选分支、最小本地根页面与主机验证完成（this commit）；不是默认入口，四页壳层和在线解锁流程未完成，未进行 Android 安装/设备零联网验收。

- Android 使用 `flutter run --dart-define=BAKA_LOCAL_STARTUP=true` 启用。启动 Rust 核心，恢复工作区并切换到 local，再初始化共享音频和数据库；此分支跳过插件脚本加载、LX 更新轮询、DownloadService 恢复，以及蓝牙/桌面歌词附加服务。非 Android 使用该开关明确报不支持。
- 直接进入已有本地目录/来源/收藏/歌单界面，根页不显示返回按钮；底部提供当前标题、播放暂停、前后曲和通用错误提示。使用既有 BakaApp 主题与导航过渡；不挂载 legacy 在线 AppShell。尚无四页分类、完整播放器详情、在线解锁入口或设置页面，不把最小入口当作完整设计交付。
- PlayerService 支持注入持久化键：本地验证分支使用 `player.local.state.v1`，legacy 使用原 `player.state.v1`。不迁移旧混合/在线队列，不覆盖其记录；本地启动偏好切换沿用 Rust 工作区持久化语义，可能将已保存 lastMode 更新为 local，但不清除解锁状态和在线数据。
- 启动协调器在线步骤暂未被此分支使用，因为该入口不启动在线服务。保留 legacy 默认启动，后续需要把默认本地壳层、在线惰性初始化/停止和解锁流程整体接入。该开关不等同于全传输层网络防火墙。

验证：
- `flutter test --no-pub --concurrency=1 test/playback_restore_test.dart test/local_playback_test.dart test/workspace_startup_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：26 项通过。恢复测试使用独立键并验证原在线队列哨兵不被改写；三个导航专项通过，host 音频 sink 为 fake。
- `flutter build bundle --no-pub --dart-define=BAKA_LOCAL_STARTUP=true` 通过；这只证明 Dart/assets 构建，不是 APK/native ABI 或设备运行证明。
- 六个变更/新增 Dart 文件定向 analyze 零问题，`git diff --check` 通过。未实现或验证新的 iOS 能力。

下一步：Android 安装并记录请求计数/冷启动播放证据；把最小入口扩成设计要求的四页本地壳层，完成在线解锁与生命周期后再替换默认入口。继续 P0。

## 切片 57：本地启动队列恢复边界

状态：Rust 校验与 Android 可选本地启动分支接线完成（this commit），主机回归通过；继续 P0，尚无设备验收证据。

- 新增 Rust `restoreLocal` 队列命令：仅接受本地平台、非空字符串 track id/assetId；在线、混合或身份缺失存档整体拒绝，在修改队列、循环/随机状态及覆盖项之前返回错误，不过滤后重排曲目。
- PlayerService 的 localOnlyRestore 由 main 的 BAKA_LOCAL_STARTUP 分支启用，保持独立存储键；正常本地恢复仍静默并从曲首开始，坏档不阻塞启动。legacy 恢复行为保持原样。
- Rust 回归覆盖拒绝时原队列保持不变、有效本地队列与空队列恢复。Flutter 回归覆盖自动播放偏好已开启时拒绝在线/混合存档，不安装音源、不开始播放；既有在线恢复及独立存储键测试通过。
- 身份校验不替代播放时的数据库、授权和文件可用性检查，也不构成所有网络传输路径的隔离证明。

验证：
- `cargo test -p baka-ffi playback_queue --manifest-path rust/Cargo.toml --lib`：12 项通过。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml` 通过；使用新构建主机 DLL 执行 `flutter test --no-pub --concurrency=1 test/local_playback_test.dart test/playback_restore_test.dart`：2 项通过（fake 音频 sink）。
- main、player_service、local_playback_test 定向 analyze 零问题；git diff --check 通过。
- 本轮 flutter devices 未发现 Android 设备，未安装 APK，未取得设备播放或请求计数证据；未开展 iOS 工作。

下一步仍是 Android 冷启动/离线/零联网验收与四页本地壳层、在线解锁生命周期接线；P1 暂不启动。

## 切片 58：本地入口播放队列

状态：Android 可选本地入口的队列 UI 已接线（this commit），继续 P0。

- 底部新增播放队列入口，复用现有自适应队列面板和 Rust 队列操作：点按切歌、拖动排序、滑动/按钮移除、随机/循环、带确认的清空。窄屏全宽、宽屏侧面板沿用原模态路由及焦点恢复。
- localWorkspace 展示模式不挂载通用歌曲选项或 MV 入口，封面暂用统一占位图，避免队列列表读取存档中的远程封面 URL。legacy 队列行为不变。
- 新增纵横屏本地队列回归：模式传递、非当前曲目的远程封面不进入图片组件、无在线菜单、随机、移除、取消/确认清空及停止。原队列拖动与模态交互测试继续通过。
- 测试暴露共享 PlayerService 对当前曲目的远程封面预加载路径，需另行修复；本切片不宣称全链零联网。

验证：queue_panel、player_queue、queue_swipe_tile 及三个导航专项共 62 项通过；4 个 Dart 文件定向 analyze 零问题；git diff --check 通过。无 Android 设备证明，不改变默认入口。

## 切片 59：本地曲目隐式封面请求修复

状态：切片 58 测试发现的当前曲目预加载问题已修复（this commit），继续 P0。

- 共享播放器在背景预加载、初次媒体发布、元数据更新、封面覆盖更新及视频媒体封面发布处统一限制本地曲目的封面 URL。只允许无远程 authority 的绝对 file URI，拒绝 HTTP(S)、相对路径及 UNC/编码路径分隔符；设备文件封面保留，在线曲目原有封面行为不变。
- 该检查是 Flutter 图片读取及系统媒体客户端交接处的传输限制，不新增曲库解析或业务规则；不改写用户存档，也不将本地曲目上传到在线来源。
- 本地队列回归现在给当前曲目配置远程封面，使用 HttpOverrides 计数验证恢复期间创建 HTTP 客户端数为 0。音频 handler 回归验证远程封面不发布、文件封面可发布、后续远程更新清除原媒体封面且不重启音频。

验证：
- playback_loading、local_playback、playback_restore 共 7 项通过；定向本地队列测试 1 项通过。
- 4 个 Dart 文件定向 analyze 零问题，git diff --check 通过。
- 这是主机 Dart/媒体字段证据，不是 Android 系统媒体服务实机请求计数；四页壳层、在线解锁生命周期及完整设备验收仍未完成，P1 暂不启动。

## 切片 60：四页本地工作区基础接线

状态：Android 可选本地启动分支的四页基础壳层完成（this commit），主机验证通过；继续 P0，未替换默认 legacy 入口。

- 底栏固定“听听 / 曲库 / 歌单 / 设置”。首次仅创建听听页，访问后保留页面 State/输入和滚动控制器，隐藏页暂停 ticker；切页释放输入焦点，非首个 tab 的系统返回先回听听。现有二级详情仍走共享根导航，不宣称已实现每个 tab 独立详情栈。
- 听听从共享播放器的真实队列展示当前曲目及数量，用户点播放才恢复；没有伪造推荐/入库数量。曲库入口打开既有目录授权、扫描、搜索、来源状态及收藏界面。
- 歌单成为独立 tab，复用既有 native 歌单管理、播放和排序；tab 根页隐藏路由返回按钮，详情中的“全部歌单”仍可返回。曲库与歌单共用 AndroidLocalMusicRuntime 的应用级会话；没有在每次切页重开数据库或扫描。
- 设置不构建 legacy SettingsPage。曲库与文件入口、既有语言/主题/本地外观控件、来自 PackageInfo 的版本信息均放在 BakaCard 中；不显示插件、下载或云配置。补充新增文案的英文和繁体中文。
- 原底部播放器和本地队列入口保留，切页不替换播放队列。待续播时仍由已有 prepareLocalPlayback 惰性重绑定来源。

验证：
- `flutter test --no-pub --concurrency=1 test/local_workspace_shell_test.dart test/local_playlists_page_test.dart test/local_music_view_test.dart test/queue_panel_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：65 项通过。新增覆盖惰性创建、输入保留/旋转、返回首页、设置卡片、歌单 tab 无路由返回按钮，以及生产本地首页静默挂载/打开本地队列。
- local_music 目录及三个变更/新增测试文件定向 analyze 零问题；git diff --check 通过。
- `flutter build bundle --no-pub --dart-define=BAKA_LOCAL_STARTUP=true` 通过，仅 Dart/assets 构建证明；未做 APK 安装或 Android 设备验收。未开展新 iOS 平台工作。

剩余范围：听听的入库批次/专辑展示、曲库专辑/艺术家分类、歌单 tab 的收藏整合、完整本地设置与在线解锁生命周期、默认入口迁移及设备验收。重逢/智能歌单等 P1 功能仍不启动。

## 切片 61：歌单首页“我喜欢”入口

状态：歌单页的跨来源收藏入口已接线（this commit），继续 P0。

- 普通歌单首页增加“我喜欢”；添加曲目时的歌单目标选择器不显示此入口，避免把收藏混作手动歌单。
- 通过 AdaptivePageRoute 打开既有 LocalTrackList 的跨来源收藏模式，复用 Rust 分页/搜索、来源检查、单曲播放和整单快照确认，不新增全量加载或 Dart 业务筛选。
- 收藏事件刷新当前搜索结果；查看、搜索和返回不改变播放队列，返回后保留手动歌单名称草稿。无需先选择目录。
- 新增路由类型、跨来源参数、搜索、收藏事件刷新、返回草稿及选择器隔离回归。横屏大字号测试通过滚动查找下方操作，不依赖离屏控件已构建。

验证：local_playlists_page、local_track_list 及三个导航专项共 49 项通过；两个 Dart 文件定向 analyze 零问题，git diff --check 通过。无新的 Android 设备或 iOS 平台证据。

后续 P0：分类浏览、本地设置与在线解锁生命周期、默认入口迁移、设备冷启动/离线/零联网验收。P1 暂不启动。

## 切片 62：保留歌单页面的跨入口刷新

状态：曲库/歌单多入口操作后的页面同步修复完成（this commit），继续 P0。

- LocalLibraryService 在 Rust 创建、重命名、删除、成员写入成功后发送歌单修订通知；排序仅在实际发生移动时通知。失败命令不通知，不把 Dart 通知当成持久化数据。
- LocalPlaylistsPage 订阅通知并重新读取当前分页/详情，保留名称草稿及滚动位置；自己的操作执行期间合并通知，操作结束后补刷新。销毁时移除监听，原请求序号机制继续拦截迟到结果。
- 修复已访问的歌单 tab 在曲库添加歌曲后仍停留于旧数据的问题。当前歌单被其他入口删除时仍显示既有失败/重试状态，可通过“全部歌单”返回；未增加静默切换或丢弃草稿行为。

验证：local_library_service 与 local_playlists_page 共 17 项通过；真实 C ABI 覆盖成功/失败写入、实际/无效移动的通知语义；页面回归覆盖外部创建、成员变化、草稿保留、不播放及销毁后安全。4 个 Dart 文件定向 analyze 零问题，git diff --check 通过。未修改路由或主题，无新设备验证证据。

下一步 P0：分类浏览、本地设置及在线解锁生命周期、默认入口迁移与 Android 设备验收；P1 暂不启动。

## 切片 63：切页取消未提交的播放意图

状态：本地四页保留 State 时的迟到播放竞态已修复（this commit），继续 P0。

- 壳层每次实际切换 tab 更新播放意图代际。曲目单曲、收藏整单、歌单单曲/整单在异步快照、确认和来源检查后核对代际；切走再切回也不会恢复旧意图。
- 只拦截尚未交给播放器的 UI 请求，不停止当前音乐、不改变队列、不销毁页面草稿。Rust 继续负责来源及队列业务校验。
- 独立二级路由沿用原 mounted/请求序号保护；此代际作用于壳层内保留的 tab 页面，不替代播放器自身的异步取消或工作区网络许可。

验证：local_playlists_page、local_track_list、local_workspace_shell 及三个导航专项共 53 项通过。新增真实壳层回归：延迟来源检查→切页再返回→同一 State 保留→旧请求不播放→重新主动点击可播放。local_music 与变更测试定向 analyze 零问题，git diff --check 通过。无新设备证据。

仍继续 P0：分类浏览、在线解锁生命周期与 Android 冷启动/离线验收尚未完成。

## 切片 64：听听续播卡片的播放状态

状态：续播控制与共享播放器状态同步完成（this commit），继续 P0。

- “继续听”卡片订阅 PlayerService.playingStream，初帧读取 isPlaying；按钮随实际状态显示播放/暂停，调用既有 togglePlayPause，挂载不发起播放。
- 异步命令未完成时禁用该按钮，避免重复提交；完成后恢复，异常显示既有通用本地错误文案，不展示路径。底部播放器控制仍独立可用。
- 播放业务、来源解析和队列规则沿用既有实现；本次仅改 Flutter 交互，不扩展最近入库或推荐功能。

验证：local_playback_button 与 queue_panel 共 24 项通过，覆盖状态切换、命令防重、失败重试、销毁后的迟到错误和生产首页静默挂载；三个 Dart 文件定向 analyze 零问题，git diff --check 通过。未改路由/主题，无 Android 实机验证新增。

P0 分类浏览、在线解锁生命周期和设备验收仍待完成，P1 暂不启动。

## 切片 65：Rust 艺术家分类查询基础

状态：原生分类 API 与数据库回归完成（this commit）；尚未接 C ABI、Dart adapter 或 Flutter 分类入口，不属于用户可用分类浏览，继续 P0。

- 新增 Library.artists_page：来源内按标签原始姓名精确分组、统计去重曲目数，以 SQLite BINARY 姓名顺序进行 keyset 分页，每页 1–256 项。多艺术家分别归组，同一曲目内重复姓名不重复计数；无艺术家标签不伪造人物。
- 新增 artist_tracks：精确姓名成员匹配，按稳定 asset id 分页，返回既有 metadata/stale/favorite 信息；不会把 Ann 与 Anna 混为同一分类，也不把通配符当搜索语法。
- 标签更新立即改变分类结果；失联资产仍可浏览，实际播放仍须经过已有来源检查。不解析同名人物身份，不进行大小写/Unicode 别名归并，不声称具备专辑身份模型。
- 当前通过 SQLite json_each 查询已存标签，返回数量有限，但聚合可能遍历来源全部标签，尚无独立艺术家索引或大库性能证明。未增加 schema migration。

验证：cargo test -p baka-local-library --manifest-path rust/Cargo.toml：40 项通过，覆盖精确分类、多艺术家去重、跨页不重复、来源隔离、非法分页参数、中文标签更新及文件失联。git diff --check 通过。

下一步：分类协议与 Flutter 页面接线、索引及大库验证；P0 在线解锁生命周期和 Android 设备验收仍待完成，P1 暂不启动。

## 切片 66：艺术家分类应用接线

状态：Rust 分类查询经现有 worker/C ABI 协议、Dart adapter 接入曲库 UI（this commit），主机验证通过，继续 P0。

- 当前来源的曲库新增“艺术家”入口。目录每页 50 项，按原生姓名 cursor 翻页，支持上一页、刷新、失败重试及空标签提示；不在 Flutter 拉取全库分组。
- 点击艺术家通过 AdaptivePageRoute 打开精确分类详情，复用 LocalTrackList 分页、收藏、加入歌单及单曲播放前来源检查。分类详情暂不显示通用搜索/收藏筛选，防止条件混用后跳出艺术家范围；未提供艺术家整单播放。
- 标签解析后可通过刷新查看目录；无标签时不伪造艺术家。范围是当前来源，尚非跨来源艺术家身份聚合；原始标签姓名匹配、独立索引和大库性能限制沿用切片 65。

验证：
- cargo build -p baka-ffi --manifest-path rust/Cargo.toml 通过；主机回归使用新 DLL。
- local_artists_page、local_playback、local_track_list、local_music_view 及三个导航专项共 43 项通过。真实 C ABI 验证艺术家名称/计数、精确成员、分页边界及非法页大小；UI 验证翻页失败重试、详情参数和返回，不触发自动播放。
- local_music、local_library_service 及两个变更/新增测试定向 analyze 零问题；git diff --check 通过。
- 未取得 Android 设备运行或大曲库性能证据。专辑/文件夹分类、在线解锁生命周期、默认入口迁移与设备验收仍属 P0 待办。

## 切片 67：艺术家页面来源替换一致性

状态：艺术家页 State 复用时的来源/数据库实例更新已处理（this commit），继续 P0。

- source 或 library 参数改变时清空艺术家列表、游标与历史页，重新读取首批；新请求序号使旧查询的迟到结果及错误失效。
- 新增回归覆盖第二页加载中切换来源，以及刷新中替换曲库实例；旧数据不进入新页面、旧错误不污染新状态，分页从第一页恢复。

验证：local_artists_page、local_track_list 共 14 项通过；两个 Dart 文件定向 analyze 零问题，git diff --check 通过。未改导航/主题或 native 查询，无设备验证新增。

P0 专辑/文件夹分类、艺术家独立索引、在线解锁生命周期及设备验收仍未完成。

## 切片 68：艺术家目录刷新与重试语义

状态：艺术家目录刷新分页行为修复完成（this commit），继续 P0。

- 正常“刷新”清空游标及历史页，从首批重新查询，使新增或重命名后排在当前游标之前的艺术家可见。
- 查询失败时按钮显示“重试”，沿用失败页的游标；不将失败重试误当作返回首页。读取期间继续禁用重复操作。
- 回归覆盖下一页失败→原游标重试，以及后续页正常刷新→首页/历史页清空。复用既有翻译，无 native 查询和路由变更。

验证：local_artists_page、local_track_list 共 14 项通过；两个 Dart 文件定向 analyze 零问题，git diff --check 通过。无新 Android 设备证据。

仍属 P0：专辑/文件夹分类、独立分类索引、在线解锁生命周期和设备验收待完成。

## 切片 69：艺术家详情操作回归

状态：艺术家分类详情的分页/收藏/播放交互回归补齐（this commit）；本轮未改生产逻辑，继续 P0。

- 新增从艺术家目录进入详情、翻到第二页、收藏后刷新仍保持精确艺术家和 asset cursor 的验证；确保未调用全来源列表、通用搜索或收藏列表替代分类查询。
- 验证单曲回调携带 localPlatform、稳定 trackId 和 assetId；来源状态在页面加载后变为离线时，点击播放重新检查并阻止新增播放。
- 本测试使用 fake library 验证 UI 命令接线，不作为 native 查询或设备播放证明；真实 C ABI 查询验证沿用切片 66。

验证：local_artists_page 三项测试通过，定向 analyze 零问题，git diff --check 通过。下一阶段仍需完成专辑/文件夹分类、分类索引和设备验收。

## 切片 70：艺术家独立索引与 v7 迁移

状态：原生艺术家索引及旧库迁移完成（this commit），继续 P0。

- SQLite v7 增加 artist_memberships，以 source_id/name/asset_id 复合主键支持目录和精确成员分页，asset_id 辅助索引用于标签更新。分类读取不再逐行展开 JSON。
- 升级在现有 IMMEDIATE 事务中回填已存标签，去除同曲重复姓名，保留原姓名和稳定资产身份。版本号、建表、索引及回填一起提交，失败完整回滚。
- Rust store_metadata 在既有事务中同步更新成员索引；标签未变化不重写索引，索引写入失败同时回滚标签和修订号。失联曲目仍保留分类，删除资产时外键清理索引。
- 新增 v6 回填、重复姓名、收藏/身份保留、重复打开、迁移失败回滚，以及索引写失败回滚/恢复测试。旧版本迁移测试同步验证最终 v7。

验证：cargo test -p baka-local-library --manifest-path rust/Cargo.toml：42 项通过；baka-ffi 构建通过；使用新主机 DLL 的 local_library_service/local_playback 共 3 项通过；git diff --check 通过。无 Android 设备或大库耗时/内存证据，升级首次回填耗时仍需规模测试。

下一步仍为 P0 专辑/文件夹分类、在线解锁生命周期与设备验收；P1 暂不启动。

## 切片 71：艺术家整单播放快照接口

状态：Rust 快照、FFI 命令与 Dart 服务接口完成（this commit），继续 P0；艺术家详情的播放全部按钮尚未接线。

- artist_playback 在同一读事务内按来源与精确标签读取全部分页，保持 assetId 顺序及稳定曲目身份；跳过数据库标记不可用的资产与离线来源，返回 skipped 数量。
- 限制扫描成员 10,000 首、可播放条目序列化负载 8 MiB；超限返回专用错误，事务退出，不返回半份队列。此负载预算不等于进程峰值内存上限。
- 新增 artistPlayback 命令和服务方法，沿用 LocalPlaylistPlayback 数据契约。调用方仍须在确认替换队列时复查来源，文件实际可读性由播放解析器检查。
- Rust 用例覆盖 300 首跨页顺序、精确匹配、空参数/缺失来源、负载超限、离线跳过与恢复；真实 C ABI 测试验证服务反序列化和稳定资产 ID。

验证：cargo test -p baka-local-library --manifest-path rust/Cargo.toml：43 项通过；baka-ffi 构建通过；使用新主机 DLL 的 local_library_service/local_playback 共 3 项通过；git diff --check 通过。无新增设备或大库性能证据。

下一步接线艺术家播放全部及替换确认，再继续 P0 专辑/文件夹分类与设备验收；P1 暂不启动。

## 切片 72：艺术家详情播放全部

状态：艺术家详情已接入切片 71 的整单快照接口（this commit），继续 P0。

- 详情卡片提供“播放艺术家全部曲目”，调用当前来源与精确艺术家快照，不以当前显示页替代全部结果。
- 与收藏整单播放共用确认流程，展示播放和跳过数量；取消、空结果、超限或过期请求不调用队列替换。确认后重新读取来源可用性，再传递稳定 trackId/assetId 的本地队列。
- 保留加载/播放中的重复点击保护与页面请求代际检查；增加艺术家专用空结果及超限提示，补齐英文和繁体中文。
- Widget 测试从真实艺术家目录进入详情，验证 60 首完整回调、取消、确认期间来源离线、空结果和超限；另验证切换艺术家后旧异步错误不污染新页面。

验证：local_artists_page/local_track_list 共 17 项测试通过；两份变更 Dart 文件定向 analyze 无问题；git diff --check 通过。未变更路由或主题实现，无新增设备播放证明。

下一步继续 P0 专辑/文件夹分类、默认本地入口与在线解锁生命周期，以及设备离线验收；P1 暂不启动。

## 切片 73：专辑分类所需的原生元数据

状态：专辑艺术家、碟号与曲序的解析/持久化/服务数据契约完成（this commit），继续 P0，专辑聚合与页面尚未实现。

- Rust 有界标签读取新增 albumArtists、discNumber、trackNumber；专辑艺术家仅取 AlbumArtist，不回退到 TrackArtist，避免合辑按单曲演唱者拆分。未知/零序号保留为 null，不猜测曲序。
- SQLite 现有 JSON 负载接纳新字段，无需表结构迁移；缺字段旧负载仍有效。保存前校验艺术家数量/文本长度及正整数曲序，非法输入不改变已保存元数据或修订号；更新仍沿用既有身份与事务约束。
- Dart LocalAudioMetadata 暴露新字段，旧库缺失时返回空专辑艺术家列表和未知曲序；列表不可变。现有解析路径写入新字段，不在打开旧库时自动全库重读文件。
- MP3 ID3v2 与 FLAC Vorbis 实体文件测试验证标签读取、缺失值不回退和只读不改音频；数据库测试覆盖旧负载、修订号、幂等更新、非法值拒绝及重开持久化。

验证：baka-local-library 44 项通过；baka-ffi 的 local_library::metadata::tests 6 项通过；baka-ffi 构建通过；新主机 DLL 下 local_audio_metadata/local_library_service/local_playback 共 5 项通过；定向 Dart analyze 无问题；git diff --check 通过。

剩余：专辑候选身份仍需规范化名称、版本/发行线索、未知标签的来源/目录回退、多碟/合辑聚合与手动覆盖；旧曲目补读策略待实现。此切片不代表专辑分类完成，也没有新增设备证据。文件夹分类、默认本地入口与在线解锁生命周期、设备离线验收仍为 P0，暂不启动 P1。

## 切片 74：Rust 专辑候选分组规则

状态：纯 Rust 候选规则完成（this commit），继续 P0；尚未接数据库索引、FFI 或分类页面。上一切片 73 已提交为 e960614。

- baka-core::local_album 提供有界 AlbumContext → AlbumCandidate。完整标签按来源、规范化专辑名、专辑艺术家集合、版本和发行日期线索分组；不把单曲艺术家、碟号、曲序或文件位置纳入完整标签候选，允许同一合辑的多碟候选一致。
- 当前规范化仅做 Unicode 小写、首尾及连续空白折叠、专辑艺术家排序去重；不删除标点、不拆分艺术家字符串，不猜测日期、别名或发行版本。保留来源边界，不自动跨来源合并。
- 缺少专辑名或专辑艺术家时，用平台适配器提供的来源内不透明目录 ID 回退，并保留已有标签/发行线索；没有可信目录 ID 时以 assetId 隔离。禁止通过拆解 content URI 猜目录，避免把未知专辑合成一个巨型集合。
- 结构化候选键避免分隔符拼接碰撞；它不是永久 albumIdentityId，也不能作为搬家关联证据。未来手动分组覆盖必须在持久化层独立保存并优先于自动候选。

验证：cargo test -p baka-core --manifest-path rust/Cargo.toml 共 47 项通过，其中新增 6 项覆盖合辑/多碟候选、同名不同艺术家、发行差异、来源与目录隔离、未知资产隔离、序列化及输入边界；git diff --check 通过。

后续仍需发行线索的标签读取、平台目录身份接入、候选索引与稳定专辑身份、手动覆盖及专辑页面。没有新增设备验证，不宣称专辑功能或 P0 已完成。

## 切片 75：专辑发行日期线索贯通

状态：日期标签读取、持久化与 Dart 模型完成（this commit），继续 P0；专辑候选索引及页面尚未接线。

- Rust 有界标签读取分别保留 releaseDate、recordingDate、originalReleaseDate，对应 Lofty ReleaseDate、RecordingDate、OriginalReleaseDate。发行日期缺失时不以录音日期或首次发行日期替代，不把重发行误标为首次发行。
- 字段保留标签原始日期精度（去除首尾空白并沿用文本长度预算），不补月日、不进行日期猜测。版本名称 edition 的标签映射仍未实现，不从标题推断。
- SQLite JSON 负载与 Dart LocalAudioMetadata 接纳独立可选字段；旧库缺字段仍兼容。原生存储验证非空、长度和类型，失败不覆盖既有负载；不在启动时全库补读。
- 扩展 MP3/FLAC 真实标签测试，验证三种日期共存及不回退；数据库测试覆盖持久化、幂等和非法字段，Dart 测试覆盖旧数据默认值及日期精度。

验证：baka-local-library 44 项、baka-ffi local_library::metadata::tests 6 项、Dart 模型 2 项测试通过；baka-ffi 构建通过，更新主机 DLL 后 local_library_service/local_playback 3 项通过；定向 analyze 无问题；git diff --check 通过。

下一步仍需平台目录身份、专辑候选索引/永久身份与分类页面，以及旧曲目补读策略。未新增设备或大库性能证据；P1 暂不启动。

## 切片 76：已存元数据的专辑候选分页接口

状态：SQLite 元数据 → Rust 候选策略 → FFI → Dart 服务接线完成（this commit），继续 P0；不是聚合专辑目录，也没有新增专辑页面。

- album_candidates_page 复用已有来源/assetId keyset 查询与 1–256 条页限制，对单页已保存元数据生成结构化候选，携带完整 MetadataEntry，保留收藏、过期和稳定资产/曲目身份。无文件读取、数据库改写或 Flutter 全库聚合。
- albumCandidatesPage 命令与 LocalAlbumCandidateEntry/LocalAlbumCandidate 模型暴露结果。完整专辑标签使用已实现 Rust 策略和 releaseDate；缺专辑艺术家/未解析元数据回退资产候选，不把单曲艺术家代入。
- 当前目录身份和 edition 尚未接入，明确传 None，不从 locator 或标题猜测。候选不是永久专辑 ID，后续聚合索引不能直接把可变候选当用户收藏身份。
- Rust 测试覆盖同候选、跨页、未解析资产、发行标签更新、离线重开、收藏/ID 保留和非法页大小；真实 C ABI 测试覆盖 Dart 解码、来源/资产身份、后续页和非法参数。

验证：baka-local-library 共 45 项测试通过；baka-ffi 构建通过；更新主机 DLL 后 local_library_service/local_playback 共 3 项通过；服务定向 analyze 无问题；git diff --check 通过。

剩余：目录身份与版本标签、持久化聚合索引及稳定专辑 ID、手动覆盖和专辑 UI。此接口只是有界索引输入，不可在 Flutter 全量拉取后代替数据库分类查询；无新增大库性能或设备证据。

## 切片 77：专辑候选索引与 SQLite v8 迁移

状态：原生索引、事务维护和分组分页完成（this commit），继续 P0；分组查询尚未接 FFI/UI，候选仍不是永久 albumIdentityId。

- SQLite v8 添加 album_memberships，每个资产保留一条结构化候选键，来源/候选键/资产复合索引支持 GROUP BY 和 keyset 分类分页；album_groups_page 返回候选、计数与不透明分页键，限制 1–256 项。
- 首次升级在既有 IMMEDIATE 迁移事务中按 assetId 每批 128 项回填所有资产，包括未解析的资产回退候选。建表、回填与版本号一起提交；失败完整回滚。批量读取限制不等于迁移总耗时上限，仍需大库验证。
- 扫描新增资产时写入回退候选；标签变化时同步更新候选，沿用既有事务，不改变曲目身份。来源离线/资产失联保留候选；删除资产通过外键清理。相同标签不重写索引。
- 共用同一 Rust 候选生成函数，保证旧的逐资产候选接口、迁移和标签更新一致；Flutter 无需全量分组。目录身份、edition 和手动覆盖仍未接入。

验证：baka-local-library 47 项通过，新增跨 128 项回填、第二批非法负载回滚、索引失败时标签/修订号回滚及恢复、删除级联测试，扩充分组游标/计数和标签变化断言；baka-ffi 构建通过；新主机 DLL 下 local_library_service/local_playback 3 项通过；git diff --check 通过。

后续：接通分组查询与成员查询的 FFI/Dart，再推进专辑 UI、稳定专辑身份和手动覆盖。无新增设备或大库耗时/内存证据；继续 P0，不启动 P1。

## 切片 78：专辑分类与成员查询服务接线

状态：原生分组/精确成员查询经 FFI 接入 Dart（this commit），继续 P0；专辑 UI 尚未接线。

- albumGroupsPage 暴露索引分组、候选、曲目数及不透明 keyset 游标；albumGroupTracks 以来源和完整候选键精确查询成员，复用复合索引并限制 1–256 项。
- 成员查询 LEFT JOIN 元数据，保留未解析资产、过期状态、收藏及稳定资产/曲目 ID。失联/离线不隐藏目录内容，调用播放仍需复查可用性。
- Dart 提供不可变列表与 LocalAlbumGroup 模型，不做全库分组。候选键不是永久专辑 ID，成员当前按 assetId 分页，不声称已支持 discNumber/trackNumber 的专辑播放排序。
- 扩展 Rust 测试验证精确键、来源隔离、成员翻页、参数错误、未解析成员，以及标签变化后原组成员减少。真实 C ABI 测试验证分组/成员传输、游标、来源和参数错误。

验证：baka-local-library 47 项通过；baka-ffi 构建通过；新主机 DLL 的 local_library_service/local_playback 3 项通过；服务定向 analyze 无问题；git diff --check 通过。

下一步接专辑目录与详情 UI；整专辑播放排序、永久专辑身份、手动覆盖、目录/版本线索仍待实现。没有新增设备或大库性能证据，P1 暂不启动。

## 切片 79：本地专辑目录与详情入口

状态：专辑分组 UI 和成员详情已接线（this commit），继续 P0。上一切片 78 签名提交为 d4af8ca。

- 来源卡片增加专辑入口；目录调用 albumGroupsPage，显示候选专辑名、专辑艺术家、发行日期及数量，以不透明键分页。没有全库拉取分组，未知标签使用未知专辑文案，不展示内部候选键。
- 详情经 AdaptivePageRoute 进入，共用 LocalTrackList 的收藏、加入歌单、来源复查和单曲播放；以完整候选键调用成员查询，隐藏会丢失分类条件的通用搜索/收藏筛选。改变分组时清除旧分页与异步请求。
- 目录保留失败原游标重试、刷新返回首页、来源/服务变更重置及请求代际保护；英文/繁体补齐空目录与未知专辑提示。
- 暂不提供整专辑播放，成员仍按资产 ID 分页；规范化候选标题目前直接用于目录显示，原始显示名/封面、碟号曲序排序、目录回退、永久专辑身份及手动覆盖仍待完善。

验证：新 local_albums_page 测试单独通过（首次因 fake 字段与继承方法同名编译失败，修复后重跑通过）；原 local_artists_page/local_track_list 与三组规定导航回归共 40 项通过。变更 UI 和新测试定向 analyze 无问题；git diff --check 通过。无新增设备证明。

## 切片 80：专辑原始显示标签与候选键分离

状态：专辑目录/详情显示字段修复完成（this commit），继续 P0。

- 原生分组查询在同一 SQL 语句中选择组内 MIN(asset_id) 作为代表，分页聚合后连接其元数据，返回 displayAlbum/displayAlbumArtists；不改变候选规范化、计数或游标，也不增加逐组全库查询。
- Dart 模型与目录、详情标题使用原始标签，保留大小写与艺术家拼写。未知标签显示已有未知专辑文案，不回退到内部规范化候选名称。代表资产变化时显示拼写可能变化，不宣称永久专辑身份。
- Rust 断言原始标签和未知值；Widget fixture 将候选改为小写、显示标签保留大写，验证真实目录/详情操作仍展示原始名称。

验证：baka-local-library 47 项通过；baka-ffi 构建通过；新主机 DLL 下 local_library_service/local_playback 3 项通过；local_albums_page 1 项通过；4 份 Dart 文件定向 analyze 无问题；git diff --check 通过。仅修改显示字段，未修改导航/主题。无新增设备验收。

继续 P0：整专辑碟号/曲序排序与播放、文件夹分类、默认本地入口/在线解锁生命周期、设备离线验收仍未完成；P1 暂不启动。

## 切片 81：按碟号/曲序排序的专辑播放快照

状态：原生专辑播放快照及 FFI/Dart 服务接口完成（this commit），继续 P0；页面整专辑播放按钮尚未接线。

- albumPlayback 在同一读事务内读取来源/精确候选的全部分页，按 discNumber、trackNumber 数值升序及 assetId 稳定兜底排序；未知序号排在对应已知序号之后，不推断缺失碟号为 1。浏览成员分页仍采用 assetId，不改变已有游标。
- 跳过数据库标记不可用的资产和离线来源，返回 skipped；最多检查 10,000 个成员、可播放条目序列化负载最多 8 MiB，超限返回 local_library_album_too_large，不返回部分队列。此预算不是进程峰值内存保证。
- Dart 返回既有 LocalPlaylistPlayback；页面接线时仍须确认替换队列、复查来源和检查过期播放意图。实际文件可读性由播放解析器检查。

验证：baka-local-library 48 项通过，新增 300 首跨页、多碟数值排序、未知序号、超限回滚后离线读取与快照独立性测试；baka-ffi 构建通过；新主机 DLL 下 local_library_service/local_playback 3 项通过，覆盖 albumPlayback 解码与空分组；服务 analyze 无问题；git diff --check 通过。

下一步接专辑详情播放全部、替换确认和专用错误提示；无新增设备证明，P1 暂不启动。

## 切片 82：专辑详情整单播放接线

状态：专辑详情“播放整张专辑”已接入原生排序快照（this commit），继续 P0。

- 来源入口逐层传递 onPlayQueue，详情调用当前来源与候选键的 albumPlayback，保留原生返回顺序和稳定 trackId/assetId，不以当前页代替整单。
- 共用已有队列替换确认，展示播放/跳过数量；确认后复查来源，沿用请求代际和播放意图保护。取消、空结果、离线或超限不调用队列替换。
- 补齐专辑空结果/超限提示及英文、繁体翻译。播放排序使用切片 81 的碟号/曲序策略，浏览分页仍为资产 ID 顺序。

验证：local_albums_page/local_artists_page/local_track_list 共 19 项通过，新增从专辑目录到详情的整单确认、取消、60 首顺序/身份传递、确认期间离线、空结果与超限覆盖；4 份变更 Dart 文件定向 analyze 无问题；git diff --check 通过。未改变导航或主题实现，无新增设备证据。

剩余 P0：文件夹分类、默认本地入口与在线解锁生命周期、设备离线验收；专辑永久身份、目录/版本线索与手动覆盖仍待完善，P1 暂不启动。

## 切片 83：路径扫描器返回父目录信息

状态：Rust 路径枚举批次新增目录信息（this commit），继续 P0；目录持久化、分类接口和 UI 尚未实现。

- DirectoryBatch.locations 与 observations 一一对应，返回原 locator、绝对父目录 directory_id 和选择根内的 relative_directory；根目录用空相对路径表示。信息来自实际枚举路径，不拆解 content URI。
- 保存 canonical root 以验证父目录相对范围；仍沿用不跟随符号链接、有限深度及每批预算。已有 TOCTOU 限制不变，不宣称新的安全边界。未来持久化必须以 sourceId 与 directory_id 联合隔离。
- 资产 locator/身份与导入事务保持原有语义；DirectoryImport 尚未持久化新增 locations，但待提交批次整体保留它们，后续可接原子目录索引。
- 新增同名中文子目录隔离测试，扩展根目录/子目录、逐批数量与 locator 对应断言。Android SAF 父目录身份须由对应适配器提供，不能使用本路径适配器代替。

验证：cargo test -p baka-local-library --manifest-path rust/Cargo.toml 49 项通过，包含现有导入暂停/恢复与 SQL 失败重试；git diff --check 通过。无新增设备证明。

下一步将扫描目录信息与资产批次原子持久化，再实现来源内目录分页/成员查询。仍属 P0 前置工作，P1 暂不启动。

## 切片 84：目录信息与资产批次原子持久化

状态：路径扫描目录信息接入 SQLite v9（this commit），继续 P0；目录查询/页面及 Android SAF 接线未完成。

- 新增 asset_directories，按 assetId 引用资产，保存 sourceId、directoryId 和根内相对目录；来源/目录/资产复合索引供后续分页查询。升级仅建表，不拆解旧 locator 猜目录，已有文件需重新扫描填充。
- DirectoryImport 将 locations 与 observations 一起提交，在原资产/专辑候选/批次/检查点事务内写入目录记录。SQL 失败保留原扫描批次重试，不提前推进枚举。
- 目录批次重放签名包含目录内容，相同序号但不同目录数据被拒绝；普通 commit_batch 保留原有签名格式。失联扫描保留目录记录，资产删除由外键级联清理。
- 新增目录写入故障回滚与重试、持久化重开、文件失联保留、输入配对、重放差异以及 v8 升级冲突回滚测试；同步旧版本迁移夹具至最终 v9。

验证：baka-local-library 52 项通过；baka-ffi 构建通过；新主机 DLL 下 local_library_service/local_playback 3 项通过；git diff --check 通过。无新增设备验收或大库性能证据。

下一步实现来源内目录分页/精确成员查询，再接 UI 和 SAF 父目录信息。专辑目录回退尚未使用此表，避免在未设计稳定身份与回填策略前改变现有候选。P1 暂不启动。

## 切片 85：来源内文件夹与成员分页接口

状态：目录索引查询、FFI 与 Dart 服务完成（this commit），继续 P0；上一切片 84 已签名提交 9689df0。

- folders_page 基于 sourceId/directoryId 索引聚合直接成员数量，以目录 ID 的 BINARY 顺序 keyset 分页，限制 1–256 项，返回根内相对目录供展示。空相对目录表示已知选择根，不表示未知父目录。
- folder_tracks 按来源和完整 directoryId 精确匹配，assetId 分页；LEFT JOIN 元数据保留未解析、失联资产、收藏和过期状态。不是递归后代查询，也不做路径前缀猜测。
- FoldersPage/FolderTracks 命令与 Dart foldersPage/folderTracks、LocalFolder 模型接通；没有 Flutter 全库聚合。仅有已保存目录信息的资产出现，旧库需重扫，SAF 尚未提供目录信息。

验证：baka-local-library 53 项通过，新增真实扫描、根/子目录计数、精确成员与来源隔离、分页、参数错误、失联重开及收藏保留验证；baka-ffi 构建通过；新主机 DLL 下 local_library_service/local_playback 3 项通过，覆盖目录及成员真实 ABI；服务 analyze 无问题；git diff --check 通过。

剩余：文件夹 UI、Android SAF 父目录、自然排序与递归导航策略。当前稳定 ID 顺序不等于设计要求的自然排序；无新增设备证据，P1 暂不启动。

## 切片 86：文件夹目录与详情 UI

状态：文件夹入口和分页详情已接线（this commit），继续 P0；SAF 父目录信息和自然排序仍未完成。

- 来源卡片增加文件夹入口，使用原生 foldersPage 平铺已有直接音频成员的父目录；显示根内相对路径与数量，空相对路径显示根目录，不暴露绝对 directoryId。
- 无目录记录时明确提示暂无文件夹信息，已有曲目仍可从歌曲列表查看；不声称空库，也不将未知父目录作为根目录。目录分页、失败原游标重试、刷新首页与来源切换代际检查沿用已有模式。
- 详情通过 AdaptivePageRoute 和共享 LocalTrackList 调用精确 folderTracks，支持收藏、加入歌单和来源复查后的单曲播放；隐藏会丢失目录条件的通用搜索/收藏筛选，目录变更重置游标与请求。未提供整目录播放。
- 英文/繁体补齐文件夹、根目录和无目录信息提示。

验证：local_folders_page/local_albums_page/local_track_list 及三组规定导航回归共 38 项通过；新用例覆盖目录/成员分页、收藏保持游标、稳定播放身份、离线阻止播放和失败重试；4 份 Dart 文件定向 analyze 无问题；git diff --check 通过。导航回归是主机测试，不是设备证明。

下一步继续 P0：Android SAF 父目录信息、自然排序/目录导航、默认本地启动与在线解锁生命周期、设备离线验收；P1 暂不启动。

## 切片 87：Android 托管复制导入的目录端到端回归

状态：补齐当前 Android 导入架构的主机集成验证（this commit），继续 P0；本切片不增加 SAF 目录树能力。

- 重新核对实现：AndroidLocalAudioImport 使用 SAF 单文件选择，Kotlin 将流原子复制到私有 local_music_imports，Flutter 再启动 Rust 路径扫描。当前没有 SAF tree 枚举器，因此不能从原 provider URI 推断父目录。
- 新测试 mock 仅限平台通道返回，用真实 LocalMusicSession、Rust C ABI、临时文件和 SQLite 验证托管根目录的 folder 查询与成员身份；同一托管文件替换后再导入保留来源/资产/曲目 ID 和收藏，关闭重开后目录及收藏保留。
- 明确此前“SAF 父目录尚未接线”的范围：现有托管副本已使用真实私有根目录；待实现的是独立的 SAF 目录树授权/枚举/恢复，并非恢复单文件提供方的原父目录。文件夹页面展示副本位置符合当前复制导入语义。

验证：android_local_audio_import/local_music_session 共 5 项通过；定向 analyze 无问题；git diff --check 通过。首次测试发现 Windows canonical 路径字符串有设备前缀差异，改用文件系统身份比较后通过。未运行 Android picker、provider 或设备，不能作为设备验收。

下一步仍为 P0：SAF 目录树适配、自然排序、默认本地启动与在线解锁生命周期以及设备离线验证；P1 暂不启动。

## 切片 88：文件夹自然排序与一致分页

状态：来源内文件夹按相对路径自然排序（this commit），继续 P0。

- Rust 核心比较 ASCII 数字段，支持任意长度数字而不转整数；其他文字按大小写敏感字节顺序比较，数字相等时以原文打破前导零差异。目录 2 排在目录 10 前，空相对路径的根目录优先；不改变目录身份或显示文字。
- SQLite 每次打开连接注册同一比较规则，folders_page 按相对路径及完整 directoryId 排序；分页继续使用原 directoryId 游标，并查找其当前标签使用相同规则比较。相同标签的不同目录不会漏项或重复；无需数据库迁移或 ABI 变更。
- 新增超长数字、中文、前导零、嵌套路径与比较一致性测试，以及显示顺序与 ID 顺序不同、同名目录逐页读取和重开数据库测试。
- 游标目录已删除或不属于来源时返回空页，刷新重新从首页查询；不提供并发曲库变更期间的快照分页。聚合及自然排序可能使用临时排序，响应数量有界不代表查询工作量有界，大库性能尚待测量。

验证：baka-core 48 项、baka-local-library 54 项通过；baka-ffi 构建通过；更新主机 DLL 后 local_library_service/local_playback/local_folders_page 共 4 项通过；git diff --check 通过。无新增设备证明。

下一步仍为 P0：SAF 目录树适配、目录导航策略、默认本地启动与在线解锁生命周期以及设备离线验证；P1 暂不启动。

## 切片 89：完整目录播放快照接口

状态：Rust、FFI 和 Dart 目录播放快照完成（this commit），继续 P0；目录详情的整目录播放按钮尚未接线。

- folder_playback 在同一 SQLite 读取事务中按来源和完整 directoryId 获取全部直接成员，跨越查询分页，按 assetId 排序，与当前详情成员列表一致。不会按路径前缀混入子目录，也不跨来源。
- 来源离线或资产失联时计入 skipped；最多检查 10,000 个成员，可播放条目的序列化累计预算为 8 MiB，超过时整体返回 local_library_folder_too_large，不返回截断队列。该预算不代表进程内存峰值上限。
- 新增 FolderPlayback 命令和 Dart folderPlayback，复用既有播放快照模型。调用者仍需在实际播放前复查来源可用性，快照不保证稍后的文件仍存在。
- 新增 300 项跨页、精确目录/来源隔离、子目录排除、离线/失联跳过、容量失败后恢复及空目录/无效输入测试；真实 C ABI 测试验证导入目录的完整成员身份和空结果。

验证：cargo test -p baka-local-library --manifest-path rust/Cargo.toml 55 项通过；baka-ffi 构建通过；更新主机 DLL 后 local_library_service/local_playback 3 项通过；服务和测试定向 dart analyze 无问题；git diff --check 通过。

下一步接目录详情的整目录播放与替换队列确认。文件名自然播放顺序、递归目录和听书进度不在本接口承诺内；P1 目录听书未启动。默认本地启动、在线解锁生命周期、SAF 目录树适配及设备离线验收仍待完成，本次无新增设备证明。

## 切片 90：文件夹详情整目录播放接线

状态：目录播放入口、确认流程和生产回调链完成（this commit），继续 P0。

- LocalMusicView → LocalFoldersPage → LocalTrackList 传递队列播放回调；目录详情增加“播放文件夹全部曲目”，调用原生 folderPlayback，包含未加载的分页成员，保留原生顺序和稳定曲目/资产身份。
- 替换队列前显示可播放及跳过数量，取消不改变队列；空快照、超限和确认后来源不可用均保留当前队列。播放前再次读取来源状态，沿用请求代际及播放意图检查，离开页面后的迟到快照不能触发播放。
- 英文、繁体及生成的词条目录同步补齐目录播放、空结果和超限提示。沿用共享 Miuix 按钮与已有确认流程。
- 新增目录 60 项完整快照（超过页面 50 项）、取消/确认、身份顺序、离线/空结果/超限以及离开详情后迟到结果测试。

验证：local_folders_page/local_albums_page/local_track_list 共 17 个不同用例通过（新增迟到测试后文件夹套件 3 项重跑通过）；三组规定导航回归 23 项通过；4 份 Dart 文件定向 analyze 无问题；git diff --check 通过。均为主机测试，无新增设备验收。

范围：整目录播放仅含当前目录直接成员，沿用 assetId 顺序；递归播放、文件名自然播放顺序及听书进度记忆未实现。默认本地启动、在线解锁生命周期、SAF 目录树与设备离线验收仍待完成，P1 暂不启动。

## 切片 91：启动目录核验与原生绑定之间的失联恢复

状态：修复 Android 原目录恢复时的文件系统竞态（this commit），继续 P0。

- 启动恢复先由平台核验目录，再由 Rust 绑定；若卷在两步之间移除、路径失效或被替换为非目录，Rust 返回 local_library_invalid_directory。此前异常中断整个 runtime 恢复，后续正常来源无法绑定。
- 现在仅对这一明确错误把该来源设为 offline，保留记录并继续后续来源分页；重连后再次恢复可以重新绑定。使用核验后返回的最新 generation 更新可用性，仍由 Rust 执行代际校验及失效处理。
- 其他绑定协议、代际或数据库错误仍向上传递，不伪装成卷离线；不扫描、不弹权限、不更改队列。
- 核对现有正式 Android 入口为 AndroidLocalDirectory 原目录路径适配，托管单文件导入是兼容路径；此修复针对原目录恢复，不增加通用 SAF tree 枚举。

验证：android_local_directory 11 项通过，覆盖绑定失败后继续下一页、重连重试和非预期错误传播；local_library_service/android_local_music_runtime/android_local_music_legacy_startup 共 5 项通过，其中真实 Rust C ABI 验证精确错误码、离线持久状态及重建目录后的绑定恢复；3 份 Dart 文件定向 analyze 无问题；git diff --check 通过。没有 Android 拔盘或权限撤销设备证明。

默认本地启动仍为 opt-in，在线解锁后的服务生命周期及工作区切换未接齐，本次未改变默认入口；P1 暂不启动。

## 切片 92：托管副本启动绑定失联恢复

状态：补齐旧托管单文件副本恢复路径的同类竞态处理（this commit），继续 P0。

- restoreManagedCopies 在目录 exists 检查成功后遇到 Rust local_library_invalid_directory 时，将已注册来源标记为 offline 并保留选择及引用；不再因此中断 openLibrary，后续原目录恢复可以继续。
- 仅捕获明确的目录失效错误；绑定协议和数据库错误仍上报。离线更新使用最新来源 generation，实际状态变化及身份保留继续由 Rust 管理。
- 新增确定性故障注入，验证检查后绑定失败、来源离线可见、重新绑定恢复及非预期错误传播；沿用真实 FFI 的托管副本重开、收藏/歌单身份和队列不变回归。

验证：android_local_music_runtime/android_local_directory/android_local_music_legacy_startup/local_library_service 共 18 项通过；2 份 Dart 文件定向 analyze 无问题；git diff --check 通过。首次新增 Fake 字段被接口推断为基类，补充显式类型后全部重跑通过。竞态注入为主机测试，没有新增 Android 设备证明。

默认纯本地启动、在线解锁生命周期及设备离线验收仍未完成，P1 暂不启动。

## 切片 93：重扫严格绑定当前来源并更新失联状态

状态：修复 Android 托管副本重扫的错误回退与静默失联（this commit），继续 P0。

- 原目录适配器未处理当前来源时，只允许 android-managed-audio-v1 进入托管副本重扫；未选择或其他类型来源明确失败，不再误导入另一个目录或改变来源选择。
- 提取 rescanManagedCopies 供运行时使用与主机验证。托管目录缺失时按当前 generation 标记来源 offline、刷新选择并返回失败，不把缺失目录视为成功空扫描。
- 成功导入沿用当前来源标签，避免重扫覆盖用户已有显示名称。来源身份、可用性与扫描事务仍由 Rust 处理。
- 真实 Rust/SQLite 测试验证不支持来源不生成托管来源、不启动扫描；既有副本生命周期测试改为通过显式重扫触发离线，继续验证收藏、歌单、资产身份、队列及重连恢复。

验证：android_local_music_runtime/android_local_directory/android_local_music_legacy_startup 共 16 项通过；2 份 Dart 文件定向 analyze 无问题；git diff --check 通过。没有新增 Android 设备证明。

默认本地启动、在线解锁生命周期及设备离线验收仍待完成，P1 暂不启动。

## 切片 94：启动 owner 的对称关闭生命周期

状态：WorkspaceStartup 增加终止关闭能力（this commit），推进 P0 服务生命周期主线；生产 main 和各服务步骤仍待接线。P0 总进度审计已提交 be07c3c。

- close 合并并发调用，关闭后禁止重新 open；成功启动的在线步骤按逆序停止，本地初始化资源不由此关闭。
- 启动过程中请求关闭会阻止后续步骤，等待当前 start 返回后走既有回滚；同一步骤不重复 stop。失败启动的清理错误在 close 时仍可见。
- 某个 stop 失败时继续清理其余步骤，并通过 WorkspaceStartupFailure 汇总错误；不得据此声称网络已停止。失败关闭不自动重试，重新建立 owner 前需要调用方处理残留资源。
- 此接口不改变 Rust 工作区模式，也不代替传输许可和 socket 取消。挂起的 start/stop 仍可能使关闭等待；生产服务必须提供可结束的生命周期契约。

验证：workspace_startup_coordinator/workspace_startup 共 10 项通过，使用真实 Rust 工作区策略与受控服务回调，新增成功关闭、启动中关闭、重复关闭/禁止重开及停止失败继续清理验证；2 份 Dart 文件定向 analyze 无问题；git diff --check 通过。新增失败夹具首次未实际抛错，修正夹具后全部重跑通过。无设备或生产服务停止证明。

下一步将具体生产服务适配为可启动/可停止步骤，并接工作区切换；默认入口和在线解锁尚未完成，P1 不启动。

## 切片 95：生产 LX 更新轮询的工作区步骤适配

状态：新增 workspaceLxUpdatesStep，连接真实 RustBridge 轮询启停接口（this commit）；尚未纳入 main 的生产步骤列表，继续 P0。

- startLxUpdates 可接收异步 admission，轮询读取前、读取完成后和处理更新队列前复查。stop 清除回调、取消定时器并沿用代际失效，拒绝旧结果回写。
- 适配器捕获 Rust update 能力许可，不自行刷新许可；切回本地再进入在线不会复活旧 epoch。启动前确认许可有效，stop 调用生产 stopLxUpdates。
- 无参数调用保留 legacy 行为。许可检查不是原子提交屏障，不能中止已发送请求或已进入的提交；native 传输策略与其他生产服务生命周期仍须接齐，不宣称全应用零联网。

验证：lx_plugin_updates/workspace_startup_coordinator 10 项通过，workspace_online_steps 1 项通过；调整拒绝许可用例至插件启用并唤醒后，LX 实际回环 HTTP 测试重跑通过，拒绝时更新请求数为 0；真实 Rust 策略加受控 poller 验证 epoch 失效与停止适配。相关 Dart 定向 analyze 无问题，git diff --check 通过。没有新增设备证明。

下一步接其他生产服务及统一工作区生命周期；默认本地入口和解锁 UI 仍未完成，P1 不启动。

## 切片 96：本地工作区接入共享视觉壳层与目录导入主入口

状态：本地首页、底栏和播放器与现有 Baka 视觉系统接续（this commit），继续 P0；已在 Android 16 真机完成预览页与入口的 smoke check，扫描和本地出声仍待验收。

- 本地壳层使用共享玻璃导航栏、透明内容基底和全局壁纸；专辑、艺术家、文件夹、歌单的根页和详情页跟随同一 wallpaper surface。在线导航项/图标默认值不变。
- 首页跟随应用级 LocalMusicSession 的来源与 revision，用 `metadataPage(limit: 1)` 区分空曲库和已有曲目；导入完成或切换来源后重新检查，不再用播放队列是否为空推断曲库状态。空库把“添加音乐目录”放在主位；已有曲目把“浏览曲库”放在主位；会话不可用时保留中性入口。添加目录复用 AndroidLocalMusicRuntime 与现有目录选择/扫描流程，选择后落到曲库页。说明只覆盖已实现的目录导入，不展示尚未支持的单文件导入入口。
- 有本地当前曲目时首页显示继续听；在线曲目不混入本地首页或迷你播放器。迷你栏复用 MiniPlayerBar，打开本地全屏播放器与队列时保留本地工作区上下文，隐藏音质、MV、评论和在线歌曲操作。
- 首页信息卡在窄屏及大字体时改为纵向布局；补齐英文和繁体目录中此前缺失的本地音乐 UI 文案，并保留占位符。没有添加推荐、曲库数量或扫描结果等虚构信息。
- 本次没有接通在线解锁、默认本地启动、双队列隔离、文件级选择器，也没有将在线后台服务纳入统一 startup 生命周期。`BAKA_LOCAL_STARTUP=true` 仍只是预览入口，不作为默认发行行为证明。

验证：本地壳层、听听空库导入/浏览按钮、播放器横屏/大字体/旋转、队列、本地播放、导航转场及本地化共 52 项 Flutter 测试通过；相关 Dart 文件定向 analyze 无问题；本地化 catalog 完整性测试通过；`flutter build apk --debug --target-platform android-arm64 --dart-define=BAKA_LOCAL_STARTUP=true` 成功。已在 Redmi Note 11T Pro / Android 16 安装并启动预览 APK，真机检查首页和曲库入口，直接打开 Android 目录选择器后返回；未授予新目录或启动真实扫描，因此不作为扫描/播放设备验收。

下一步继续 P0：在真机用明确授权的目录完成扫描并验证本地出声/权限撤销恢复，再收口默认纯本地入口、在线解锁与服务生命周期、断网零请求和离线启动。单文件导入及 P0 设备验收仍未完成，P1 暂不启动。

## 切片 97：本地页面复用在线页面组件与布局

状态：按“同一个 App，本地只是一个功能”的要求统一页面（this commit），继续 P0。删除开发过程中的本地专用标题/封面/分类设计组件，没有引入第二套主题。

- 从在线 AppShell 提取 WorkspacePageScaffold；在线页和本地四个根页共用 Miuix 折叠标题、滚动行为、壁纸透明表面、紧凑标题及横屏隐藏标题策略。次级页面仍走 AdaptivePageRoute，保留原有返回和透明背景。
- 从在线 MusicTrackTile 提取 MusicTrackRow，从在线搜索页提取 musicSearchDecoration；两侧直接使用相同的行间距、字重、封面尺寸、搜索框圆角与壁纸取色。本地曲目、歌单曲目和首页曲库预览均接入共享歌曲行。本地播放、收藏、来源可用性和稳定身份检查仍由现有服务负责。
- 分类入口复用在线 LibraryStatCard，可不显示尚未查询的数量；封面复用 TrackArtwork，新增可选文字/图标占位，缺标签时保留音符。文字占位适配大字体，未添加远程图片请求。本地歌曲操作复用 BakaMenu；底栏沿用原有无可见文字的玻璃按钮及读屏/tooltip 标签。
- 来源选择、导入和重扫收进“来源与导入”卡片；失败、进行中的扫描状态仍在折叠区外可见。歌曲搜索与刷新同栏。专辑改为封面网格，艺术家/文件夹仍保留现有分组与分页语义。
- 歌单创建/编辑收进可展开卡片，曲目移位/移出放进共享菜单；保留稳定位置校验和删除确认。设置沿用 AppearancePreferences 与 BakaCard，并复用在线设置标题、副标题及侧距。
- 听听按当前来源和 revision 有界读取 4 条真实曲目作为“曲库一览”，旧请求不可回写；不将其称为最近入库或推荐。继续听只使用当前本地队列，空库保留目录导入入口。

验证：19 份 Flutter 测试合计 141 项通过、1 项既有失败；覆盖本地操作、在线搜索/音乐库、共享标题滚动/旋转/明暗/200% 字体、播放器、dock、本地化及规定的 3 份导航转场回归。唯一失败为 search_landscape_test 的 folding preserves shell search and keeps chrome off the hinge：找不到 navigation-rail-1；将所有本轮修改的既有 lib 文件临时恢复为 HEAD 后，该单项同样失败，随后已完整恢复本轮改动。不能将此轮测试称为全绿。最后更换共享菜单与修复占位文字后，local_track_list/local_playlists_page/local_music_view/player_landscape/localization 共 59 项重跑通过。相关 Dart 定向 analyze 与 git diff --check 通过。

`flutter build apk --debug --target-platform android-arm64 --dart-define=BAKA_LOCAL_STARTUP=true` 成功，已在 Redmi Note 11T Pro / Android 16 安装并检查听听、曲库、歌单、设置的实际页面。设备截图存于忽略目录 artifacts/local-ui-redesign；截图不纳入提交。本轮没有新增扫描、权限恢复或音频出声验收。

仍需继续 P0：本地封面提取结果接入列表、播放/歌词设置的完整共享、宽屏壳层导航适配，以及此前未完成的默认入口、在线解锁/服务生命周期与离线设备验收。此次统一组件不代表这些能力已完成，P1 尚未启动。

## 切片 98：歌单整行点击

状态：本地歌单卡片扩大可操作区域（this commit），继续 P0。

- 参考本地 Halcyon `372524e2` 的 `ui/playlist/PlaylistComponents.kt` 中 PlaylistRow：行级点击打开歌单，尾部保留独立操作入口。此次仅参考已读源码行为，没有运行 Halcyon 或移植其源码/素材。
- Baka 本地歌单复用既有 BakaCard 的 onPressed：点击封面、名称或卡片空白区域可打开详情；添加曲目时同样可点击整卡选择目标歌单。仍调用原有 _choose，忙碌期间禁用整卡与箭头，使用同一身份与错误处理流程。
- 相关测试补充点击歌单名称进入详情，现有添加、编辑、离线、播放确认和大字体检查继续保留。

验证：local_playlists_page_test 共 17 项通过；相关 Dart 定向 analyze 无问题；git diff --check 通过。本切片没有新增 APK 构建或设备验证，上一切片安装的预览包不包含此改动。后续继续本地封面接线和 P0 验收，P1 尚未启动。

## 切片 99：曲目浏览接入真实内嵌封面

状态：歌曲列表、歌单曲目和听听曲库预览接入本地封面（this commit），继续 P0。

- 新增 Rust resolveArtwork 命令，复用 resolveAsset 的来源可用性、目录绑定代际、路径/链接和文件边界校验。只读取内嵌封面并使用既有有界图片缓存，不运行播放解析、不写入曲库标签，也不修改原音频。
- LocalLibraryService 只接受无远程 host 的 file URI。Flutter LocalTrackArtwork 使用现有 TrackArtwork 渲染；可见行首次建立时读取，普通重建不重复请求，资产/owner/版本/可用性变化时重读。旧 Future 不能显示到新资产；离线行跳过读取，异常回退到既有文字或音符占位。
- 内嵌图片解析、大小/像素限制和缓存仍在 Rust。列表不使用 resolveAsset 批量触发标签补全。专辑/歌单总览封面、目录侧车封面和跨滚动复用缓存尚待推进；本次不宣称封面功能完整。

验证：baka-ffi local_library 26 项 Rust 测试通过，其中真实 FLAC 内嵌 PNG 验证独立命令输出、原音频字节不变、浏览封面不保存 metadata、文件缺失拒绝。Flutter local_track_artwork/local_track_list/local_playlists_page/player_landscape 共 41 项通过，覆盖行复用旧结果、普通重建、离线与错误回退；相关 Dart analyze 与 git diff --check 通过。cargo fmt --all --check 检出仓库既有广泛格式差异，没有执行全仓格式改写。未新增 APK 或设备封面证明。

下一步仍为 P0：专辑/歌单封面与宽屏壳层、默认本地入口、在线解锁与生产生命周期接线，以及断网/权限/后台播放设备验收。完整本地音乐目标保持进行中。


## 切片 100：本地工作区复用在线自适应导航

状态：横屏/宽屏导航接入共享组件（this commit），继续 P0。

- 将在线 AppShell 既有侧栏提取为 WorkspaceNavigationRail，在线与本地使用同一 Miuix 样式、选中态、展开控制、壁纸透明表面、间距及读屏标签；没有另建本地视觉体系。在线保留原控件键与布局行为。
- 本地壳层使用既有 AdaptiveLayout：竖屏保留玻璃底部导航，横屏显示侧栏，大横屏可展开；短屏或键盘占据横屏时使用共享 BakaMenu。键盘展开时收起底栏和迷你播放器，给输入内容留空间；横屏本地迷你播放器使用既有 compact 模式。
- 保持 Row/Expanded/IndexedStack 的页面祖先结构稳定，继续只实例化访问过的页面。旋转、导航形式变化和键盘菜单切页不重建已访问页面，不丢失编辑草稿；返回仍优先回到听听。
- 核对默认入口后确认 main 仍通过 BAKA_LOCAL_STARTUP 预览进入本地。正式默认入口、在线解锁与下载/其他在线生产者的模式生命周期尚未完成，本轮没有改写默认入口或将这些接线称为已完成。

验证：local_workspace_shell/workspace_page_scaffold/adaptive_layout/app_page_transitions/secondary_navigation/adaptive_detail_workspace_transition/local_music_view/player_landscape 共 75 项通过，含深浅色、200% 字体、横竖屏草稿保留、键盘菜单切换与规定的导航转场回归。另跑 local_workspace_shell/workspace_page_scaffold/search_landscape 时 12 项通过、1 项失败，失败仍为此前已验证的 folding preserves shell search and keeps chrome off the hinge（找不到 navigation-rail-1）；此次没有修复该既有问题。5 个相关 Dart 文件定向 analyze 无问题，git diff --check 通过。

`flutter build apk --debug --target-platform android-arm64 --dart-define=BAKA_LOCAL_STARTUP=true` 成功。已安装到 Redmi Note 11T Pro（型号 22041216C）/ Android 16 / API 36，实际检查横屏听听、曲库、歌单、设置的侧栏切换与页面比例；截图保存于忽略目录 artifacts/local-ui-redesign/rail-device-*.png。临时旋转设置已恢复。本轮设备检查没有重新验收导入、音频出声、断网或权限恢复，也不证明平板/折叠屏/桌面/iOS 能力完成。

下一步继续 P0：默认本地入口与完整在线模式生命周期，专辑/歌单总览封面，播放/歌词设置共享，以及断网/权限/后台播放设备验收。P1 尚未启动，完整本地音乐目标保持进行中。


## 切片 101：原生 MV 下载工作区闸门

状态：真实 __mvDownload 生产入口使用共享 Rust 策略（this commit），继续 P0；不是完整下载服务隔离。

- WorkspaceTransport 增加同步 admit：在排队前冻结能力/epoch，而非任务未来开始执行时重新取许可；原 run 复用同一实现。模式切换、恢复纯本地或 fault 仍撤销注册的请求，重新在线不能复活旧请求。
- Rust MV 任务使用 Download 能力。完整传输 Future 置于可撤销请求内，重定向和已有 check(job) 检查原许可；备用 URL、HLS 清单/分段/密钥与音视频合并沿用同一任务。撤销丢弃 Future 后，NamedTempFile 自动清理；不能发布未完成结果，也不删除此前存在的用户文件。
- WorkspaceRequestGuard.publish 在策略锁内完成 no-clobber 文件提升和 Job 完成状态发布，封住“校验许可后发生模式切换、随后仍发布文件”的窗口。已在切换前完成的文件和状态保留。未接工作区策略的既有在线启动路径继续使用原 legacy 兼容行为。
- 此次只覆盖已进入原生 MV Job 的请求链；DownloadService 的普通音频 HTTP、来源解析后排队竞态、后处理封面，以及 iOS URLSession 恢复/后台传输生命周期仍需接线。任务租约/暂停恢复 UI、main 默认本地入口与解锁控件仍未完成，不能据此声称默认零网络已实现。

验证：`cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host workspace_transport --lib` 9 项通过（新增入队至首 poll 的 epoch 失效、同步发布拒绝、并发模式提交）；`cargo test --manifest-path rust/Cargo.toml -p baka-ffi video_download --lib` 8 项通过、1 项既有 HLS 回环失败。新增拒绝/取消回环测试通过，覆盖直接传输、待返回重定向和待完成 HLS 清单；HLS 分段取消由下述真实 C ABI 测试覆盖。对失败做基线核对：临时恢复 video_download、hls 和 FFI 入口至 HEAD 后，旧版亦有 HLS/MV 回环失败；已完整恢复本轮改动，未改写旧 HLS 夹具。不能将 Rust 全专项称为全绿。

`cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功，按 BUILD.md 将 debug DLL 复制到根目录（构建输出保持忽略）。`flutter test test/workspace_mv_download_test.dart test/workspace_plugin_transport_test.dart test/mv_download_test.dart --concurrency=1` 4 项通过：真实 C ABI 本地模式拒绝且请求数为 0、在线完成文件、直接传输及 HLS 首分段停滞后切本地/重入取消，无备用 URL/后续分段请求，已完成文件保留；原 MV 质量/合并/HLS/取消和插件 HTTP 回归继续通过。新测试初次运行发现根目录为旧 DLL，更新后以实际 workspace_network_disabled 异常校正断言并重跑通过。新测试定向 analyze 与 git diff --check 通过；未新增 Android/Apple 构建、设备网络或后台下载证明。iOS 状态同步记录共享原生变更和待验证边界。

下一步继续接普通音频下载、后处理和平台后台生产者的许可/停止机制，然后推进默认本地入口及在线解锁。完整目标保持进行中，P1 尚未启动。


## 切片 102：音频下载 owner 的工作区停止与恢复

状态：下载服务及在线启动步骤已提供可用适配器（this commit），继续 P0；main 尚未启用，不是默认入口或完整网络隔离验收。

- WorkspaceDownloadSession 使用现有 Rust Download 许可判定，以原 epoch 绑定 Flutter owner 生命周期。模式切换同步关闭会话；重新在线必须提供新许可，不能恢复旧会话。DownloadService 单例打开过程去重，恢复队列前先绑定管理状态，生产者不可抢跑。
- 管理路径在来源解析前后、请求发送、响应、正文、重定向及后处理检查原许可；取消关闭全部所属 HTTP 客户端。手动重定向跨来源移除 Authorization/Proxy-Authorization/Cookie 等凭据，旧许可失效时不发送下一跳。
- suspendWorkspace 停止新入队/重试/泵送，将运行任务转回 queued 并增加 generation，取消旧 token、等待 runner 和后台事件链、保存检查点。正文保留 .part，恢复沿用 Rust 完整性规则和 Range；文件已完成传输但封面/歌词后处理未结束时保存 transferComplete，恢复跳过重复音频请求。完成状态发布再次检查许可和 generation，避免旧结果覆盖暂停任务。
- iOS URLSession 停止适配器对运行/挂起任务发出取消后重新查询 ledger；未确认停止则保持暂停并支持下次显式重试。受工作区管理的 iOS owner 暂用应用内下载，避免创建尚无原生 epoch 闸门的后台任务；原 legacy 提交行为保留。此策略不提供应用被终止后的后台下载能力。
- workspaceDownloadsStep 可由完整在线生命周期调用，stop 等待 owner 停止。main 默认入口、解锁控件、其他在线生产者及 iOS 原生冷启动恢复策略尚待接入，不能据此宣称默认零网络。

验证：`flutter test test/workspace_audio_download_test.dart test/download_workspace_boundaries_test.dart test/download_service_test.dart test/download_postprocess_test.dart test/download_integrity_test.dart test/download_quality_policy_test.dart test/ios_background_download_test.dart test/ios_download_submission_test.dart test/workspace_online_steps_test.dart test/workspace_online_startup_test.dart test/mv_download_test.dart --concurrency=1` 共 66 项通过。新测试使用真实 Windows Rust 许可/回环 HTTP，覆盖解析未返回、正文 500 字节后停滞、封面处理中切本地，旧会话拒绝、部分文件续传和持久化后处理检查点；另覆盖跨来源凭据移除、重定向拒绝零目标请求，以及 iOS 二次确认/单任务取消异常继续处理其他任务。正文夹具首轮受服务器输出缓冲影响，明确关闭 bufferOutput 后首批字节与 Range 恢复通过。相关 9 个 Dart 文件 analyze 无问题，git diff --check 通过。没有新增 Android/Apple 构建、设备网络或后台下载证明。

下一步仍是 P0：将默认本地入口、在线解锁和各生产者生命周期串起来，然后完成断网、授权恢复、播放/后台与设备验收；P1 尚未启动。


## 切片 103：可重复切换的工作区运行时 owner

状态：共享运行时及真实原生策略回归已实现（this commit），继续 P0；正式入口与切换控件尚未接入。

- 新增 WorkspaceRuntime，复用现有 WorkspaceStartupStep，串行处理在线/本地反复切换、解锁及启动偏好。构造不启动生产者；确认解锁只保存意图，不切模式、不触发在线步骤。记住在线的启动偏好须由 bootstrap 显式 activateRestoredMode。
- 在线激活为每个步骤获取当前能力许可，启动前后检查原 epoch，部分启动也登记资源所有权。重复选择已激活的同一在线 epoch 不重复启动；切回本地先提交 Rust 策略、撤销原生请求，再逆序停止服务；等待停止期间不发布切页成功，下一次在线启动必须等待清理结束。
- 启动失败回到本地并清理全部已尝试步骤，包括失败步骤。停止失败仍尝试其他 owner，保留失败 owner 供显式 retryCleanup；WorkspaceService.fault 使用现有 Rust 终态故障命令关闭当前引擎会话，故障后禁止重新启动。原生确认丢失时明确记录 shutdown 未确认，不把 Dart 状态等同于原生隔离。
- 外部策略变化会排队停止旧 owner，排队中的旧 epoch 不能停止后续新 owner。启动期间外部本地/在线重入不能让旧激活成功；停止期间又进入在线时转入原生故障，避免本地界面背后留下在线传输。close 在尚有 start 等待时立即请求原生撤销，随后等待并清理，保留设备启动偏好；dispose 要求先 close 和完成清理。
- 审计 main 确认 BAKA_LOCAL_STARTUP 仍为 Android 预览开关；PlayerService 的应用内远程音频加载和共享 artwork 请求尚未绑定此运行时。本轮未提前翻转默认入口、未加入不可用的解锁按钮，也没有将控制器测试称为完整应用零网络验收。

验证：`flutter test test/workspace_runtime_test.dart test/workspace_service_test.dart test/workspace_startup_test.dart test/workspace_startup_coordinator_test.dart test/workspace_online_startup_test.dart test/workspace_online_steps_test.dart --concurrency=1` 52 项通过。新运行时 12 项测试使用独立真实 Rust C ABI 引擎，覆盖反复切换、许可失效、记住在线的延迟启动、停止中排队切换、部分启动回滚、外部 epoch 重入、停止失败/清理重试、关闭时正在启动、写盘失败保留原模式，以及原生故障确认失败。三个相关 Dart 文件 analyze 无问题，git diff --check 通过。本轮未改 Rust 算法或 UI 导航，无新增设备/Apple 构建证明。

下一步继续将远程播放与封面生产者接入策略，然后连接默认入口、共享切换 UI 和版本解锁；P0 的断网/权限/后台播放设备验收仍未完成，P1 尚未启动。


## 切片 104：共享封面请求的原生许可与缓存代次

状态：受工作区管理的封面网络链路已迁入 Rust，并在现有 Android 本地预览启动中绑定（this commit）；继续 P0，正式默认入口未改变。

- 新增版本化 __artworkFetch 入口，要求原 Artwork 许可；WorkspaceTransport.admit_permit 在同一策略锁内校验原 session/epoch/能力后注册请求，不在 Flutter worker 延迟执行时取得新 epoch。完整请求、重定向、正文读取及结果发布使用可撤销请求；URL 仅允许无嵌入凭据的 HTTP(S)，连接/总超时与最多 10 次重定向受限，声明和实际正文大小均限制为最多 10 MiB，空响应/非成功状态拒绝。
- Flutter 负责文件读取、解码/显示和共享缓存。ArtworkWorkspaceBinding 在渲染前绑定策略，模式/epoch/故障变化同步撤销远程缓存代次；原生响应返回后再次检查原许可再缓存。本地文件缓存不随在线模式变化丢弃。legacy 在线启动仍沿用原 Dart HTTP 路径，安装管理绑定时会关闭已存在的 legacy 客户端。
- 修复旧 Future 失败可能删掉同 URL 新缓存项的问题，按缓存项身份更新/驱逐。歌曲封面、Flowing 背景与歌单取色共享远程代次；派生图像/颜色计算完成后拒绝旧代次，背景首次显示也不从旧代次取图。缓存仍保留原有条目/字节上限。
- 在线曲库曲目行移除直接 CachedNetworkImage，改用既有 TrackArtwork，共享相同传输与占位样式，并保留活动边框与尺寸。本地文件封面 URI 统一拒绝远程 authority、UNC、编码路径分隔符、查询和片段，避免将文件形式的远程路径误当离线读取。
- main 仅在已有 BAKA_LOCAL_STARTUP 预览分支安装绑定；未提前更改正式默认入口。远程播放器加载、OS 媒体封面、完整模式租约/选择和 iOS 后台恢复仍待接线，不能据此宣称完整应用零网络。

验证：artwork_request 2 项 Rust 测试、workspace_transport 9 项 Rust 回归通过；cargo build -p baka-ffi 成功，按 BUILD.md 复制最新 Windows DLL 后执行真实 C ABI 回环测试。workspace_artwork_transport 新增 8 项，覆盖本地零请求且文件缓存可用、共享/新代次缓存、旧和错误能力许可、停滞正文取消及同 URL 新请求、待返回重定向零目标请求、声明/流式正文上限、空/状态错误及重试、管理绑定不能在在线状态移除、安装时停止 legacy 客户端。最初断言将 RustBridgeException 误写为 StateError，按实际 ABI 异常修正后通过。

封面/本地封面/取色/Flowing/曲库/歌单/合集横竖屏/播放器回归共 64 项通过；增加响应后二次许可检查及 Flowing 显示代次检查后，受影响的 57 项复跑全部通过。7 个 Dart 文件 analyze 无问题，git diff --check 通过。未新增 Android 或 Apple 构建、设备网络/后台证明；iOS 状态同步更新，构建输出与日志保持忽略。

下一步继续接播放器远程流与 OS 封面，随后连接默认本地入口、在线解锁和共享切换控件。完整目标保持进行中，P0 设备验收和 P1 均未完成。


## 切片 105：系统媒体封面的受管理本地发布

状态：音乐/MV 的系统媒体元数据发布已接共享封面闸门（this commit）；继续 P0，远程音频流和完整正式入口仍未接线。

- 新增薄平台适配器 MediaArtworkPublisher：受工作区管理时先发布标题/艺术家等元数据并清除远程 artUri/artHeaders，通过上一切片的共享 Rust Artwork 请求获取字节，再写入应用临时目录，仅将自有本地文件 URI 发布给系统。避免 OS 媒体客户端绕开应用许可自行获取远程封面；非管理 legacy 路径保留原行为。
- BakaAudioHandler 的音乐和 MV 各使用独立发布 owner，迟到的音乐封面不能覆盖 MV 媒体会话；退出 MV 恢复保留的音乐元数据。异步补封面复制当前元数据，保留期间更新的时长和蓝牙歌词标题。请求结果同时检查发布序号、当前媒体 id 与原封面代次，同 id 的新封面也不能被旧结果覆盖。
- 本地文件封面直接发布，复用共享本地 URI 检查；远程 authority/UNC/编码分隔符/查询/片段等文件形式拒绝，清除无用远程 headers。生成文件缓存保持 72 项/24 MiB 上限并驱逐旧自有文件；应用 owner 可调用 closeMediaArtwork 等待待完成发布并清理自身临时目录，不删除原始本地封面。普通暂停/停止不关闭整个发布 owner。
- 现有 Android 本地预览启动已有共享 ArtworkWorkspaceBinding；正式默认入口尚未改变。应用终态生命周期仍需在原生撤销后调用新增 closeMediaArtwork；本轮未将远程音频加载、系统正在播放时的任务租约、iOS 后台策略或完整退出清理称为完成。

验证：`flutter test test/workspace_artwork_transport_test.dart test/media_artwork_publisher_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/mv_media_session_test.dart test/local_artwork_resolver_test.dart test/local_playback_test.dart --concurrency=1` 30 项全部通过。新增发布器 7 项验证及时元数据、本地文件、旧结果拒绝、模式代次变化、源文件保留、legacy 行为、失败/关闭及 24 MiB 驱逐；真实 Rust C ABI/HTTP/BakaAudioHandler 集成覆盖音乐和 MV 本地封面文件、MV 返回音乐，以及本地拒绝系统封面请求。首次集成失败发生在 ControlledAudioPlayer 未完成 load Future 的 teardown，补齐夹具初态后通过，未将该失败误记为媒体请求实现缺陷。5 个 Dart 文件定向 analyze 无问题，git diff --check 通过。

没有 Android 或 Apple 构建、通知/锁屏封面显示、设备零网络或后台证明。下一步继续远程播放请求链及切换暂停/当前曲租约，再连接正式默认入口和解锁 UI；P0 和完整目标保持进行中。


## 切片 106：Android 只引用音乐原件，移除旧复制导入入口

状态：按 2026-10-02 用户要求，移除 Android 新音乐复制通道（this commit）；继续 P0，P1 未启动。

- 当前目录 UI 使用 AndroidLocalDirectory，核验本地卷路径及权限后把原目录绑定给 Rust，扫描建立索引，播放解析到原文件。删除已不被 UI 使用的 AndroidLocalAudioImport、LocalAudioImportPlugin 及 MainActivity 插件注册，从代码中移除 pickAudioCopy 和私有目录音乐写入入口。不能访问的来源继续按离线/需要权限处理，没有复制回退。
- 保留 AndroidLocalMusicRuntime 对历史 android-managed-audio-v1 来源的恢复/重扫兼容，仅读取既有副本，避免破坏已有收藏、歌单和队列；本轮不删除用户旧数据，不将旧副本自动指向猜测的原路径。索引和封面缓存不属于音乐复制。
- 在 AGENTS.md 和 DESIGN.md 固化 Android 原文件政策。替换旧复制导入夹具为真实 Rust C ABI 原目录集成回归：有效 PCM 源文件扫描、重复扫描保持身份及收藏、重启重绑定仍解析同一个原文件、源字节不变、应用库无 WAV 副本或托管目录，以及原件删除后解析失败。Android 平台目录/权限适配另由现有 mock 回归覆盖；主机临时路径不冒充 Android 设备路径。

验证：`flutter test test/android_local_audio_source_test.dart test/android_local_directory_test.dart test/android_local_music_runtime_test.dart test/local_playback_test.dart --concurrency=1` 17 项通过；5 个相关 Dart 文件定向 analyze 无问题；`android/gradlew.bat :app:compileDebugKotlin --console=plain` BUILD SUCCESSFUL（33 秒），保留既有 AppIconPlugin/DesktopLyricsPlugin 弃用警告。git diff --check 通过。新测试首次编译发现夹具使用不存在的 session.sources，改为 library.sourcePage 后通过；没有把首次失败记为通过。没有本轮 APK 安装或真机播放/后台/权限证明。

### 当前交付范围与 P0 缺口

已实现的主干：Rust 曲库/资产索引与扫描、本地元数据和歌词读取、搜索、收藏和普通歌单、目录浏览和整目录播放、本地解析及队列接线、来源失联恢复；四页 UI 已复用在线共享组件、播放器和自适应导航。近期补齐工作区重复启停，以及 MV/下载/共享封面/系统媒体封面的受管理请求链路。这些实现与各自测试不等于完整应用验收。

仍需收尾：远程音频流及切模式暂停/当前曲租约，正式默认本地启动、版本解锁和共享切换 UI，全应用联网生产者/终态生命周期收口；Android 系统媒体入口尚未接线，现有主入口为原目录选择；断网冷启动/导入/搜索/实际出声、权限撤销、外置盘变化、后台/锁屏与大库性能的设备验收。专辑/歌单总览封面及目录侧车封面仍有 UI 覆盖缺口。BAKA_LOCAL_STARTUP 仍为 Android 预览开关，正式默认入口尚未翻转。

继续 P0，下一步优先远程音频流闸门及模式切换策略，随后正式入口和设备验收。P1 的智能歌单、CUE、搬家关联、批量编辑等不以底层局部支持视为已交付。切片数量不是完成百分比。


## 切片 107：播放地址解析与原生预处理的 Stream 许可

状态：正式播放解析/预取入口已接原始工作区许可，并绑定 Android 本地预览启动（this commit）；继续 P0，平台播放器音频流边界仍待完成。

- 发现 __playbackResolve 的缓存命中可绕开工作区检查，软件解码/解密前的 Rust 媒体探测也未统一撤销。新增 WorkspaceTransport.admit_platform：工作区管理的调用必须带原始 Stream 许可，缺失、能力不匹配、旧 session/epoch 均在执行插件/读取缓存/预处理前拒绝；未启用工作区管理的 legacy 引擎保持兼容。
- 整条原生解析（音质降级、换源、探测/预处理）纳入同一个可撤销请求；切模式取消等待中的预处理响应。播放地址缓存键加入不可变原始许可范围，回到在线后重新解析；缓存写入与策略撤销使用同一锁。该范围不持久化，不能从新工作区重新取得许可来复活旧 worker。
- 新增 WorkspacePlaybackBinding，由应用 owner 在 Android 本地预览启动安装；Flutter 只在 worker 调度前取得许可并透传 JSON，Rust 继续拥有解析、缓存和取消逻辑。绑定获得许可期间检查代次及 owner；解绑必须先撤销网络，重复关闭幂等。RustBridge.resolvePlayback 和原生决定的预取共用该路径；playbackProgress 返回可等待的完成 Future，仍静默处理预取失败，不改变普通播放错误展示。
- 新增真实 C ABI Flutter 回归，覆盖本地拒绝且不调用 provider、在线缓存复用、切回本地/重入在线、旧/错能力/缺失许可、预取只执行一次并与正式播放共享同代次缓存，以及绑定生命周期。保留安卓原件引用回归，没有恢复任何音乐复制入口。

验证：Rust `cargo test -p baka-ffi playback --lib -- --test-threads=1` 23 项通过（新增 2 项，含真实 TCP 请求在响应头前被撤销）；`cargo test -p baka-plugin-host workspace_transport --lib` 9 项通过；`cargo build -p baka-ffi` 成功并更新本机忽略的 baka_ffi.dll。Flutter 解析/加载/本地播放/原件回归 14 项通过；扩大工作区/封面/来源回归共 64 项，首次 62 通过、2 个共享封面 HTTP 用例出现 artwork_request_failed；单独重跑曾在系统媒体封面夹具出现 5 秒等待超时，再次单独运行 9 个封面用例全部通过。失败分布变化，尚未确定这些 HTTP/超时波动的根因，未修改无关封面实现或放宽断言。原生首次并发运行中已有元数据独立性夹具的 2 秒等待超时，串行 23 项通过。新预取测试最初使用不同 fallback 策略，不能共享缓存；修正夹具使其与正式默认策略一致并等待真实预取完成后通过，不靠轮询自行填充缓存。4 个相关 Dart 文件 analyze 无问题，git diff --check 通过。

边界：这里完成的是“解析/预取/原生预处理”的许可，不是平台出声全链路。已交给 just_audio 的远程 URL、加密/软件解码 loopback 会话后续 Range 请求、播放地址返回到平台安装之间的切换竞态，以及正在播放时的暂停/当前曲租约仍需处理。旧 getMediaSource 单次 API、完整正式启动和所有其他生产者也不能据此视为全部迁移。没有 Android 新 APK、设备断网/后台播放或 Apple 构建证据。

下一步接远程音频流传输与平台 source 安装/撤销边界，之后再连接默认本地启动、解锁与共享切换 UI；P0 仍未完成，P1 暂不启动。


## 切片 108：受管理远程音频流与解码 Range 撤销

状态：Rust 播放解析已把受管理远程源转换为原始 Stream 许可绑定的 loopback 会话（this commit）；继续 P0，平台播放器暂停和 source 安装竞态尚待接线。

- 普通 HTTP(S) 音频不再把远端 URL 和请求凭据交给平台播放器；Rust 按需转发 HEAD/GET/Range，保留状态和长度/范围响应头。解析本身不读取普通音频，不落盘缓存音乐。本地文件解析路径没有改为代理或复制，Android 继续索引、播放原件，历史托管导入兼容路径保留。
- 会话后续请求继承创建时的能力、session 和 epoch，不从当前在线模式重新取得许可。旧会话在切回本地后拒绝请求，重新进入在线也不能重新授权旧 URL；重定向检查原始许可。加密流和 FLAC/Vorbis 软件解码层、兼容源及嵌套 loopback 层共同绑定许可，PCM 后续原件 Range 读取也受撤销控制。
- 通过两块缓冲的独立流生产任务响应撤销：即使播放器停止拉取响应，上游读取和 PCM 接收器仍会被取消；消费者断开同样释放流。平台或操作系统已经收到的音频缓冲不能由此撤回，需下一步播放器暂停/取消加载。
- HLS 清单改写变体、分片、密钥及初始化片段的相对 URL 和 URI 属性，让子资源继承同一许可；跨源子资源去掉 Authorization/Cookie。兼顾错误 MIME 和分段 BOM/清单前缀。清单输入限制 1 MiB、512 个不同链接，改写输出限制 2 MiB；媒体流沿用 2 GiB 上限，会话数量上限 1024。无效/未加引号 URI、变量清单和 DASH/XML 路由显式拒绝，不退回未经管理的远端加载。复杂 HLS/DASH 完整协议兼容和设备端播放不能据此视为已验收。

验证：`cargo test --manifest-path rust/Cargo.toml -p baka-proxy` 25 项通过，2 个外部样本用例按既有条件忽略；包括新增 6 个真实 HTTP 工作区流用例和 PCM 撤销回归，覆盖旧 URL 重入拒绝、Range 字节一致、HEAD、重定向、HLS 子资源以及背压下上游关闭。`cargo test --manifest-path rust/Cargo.toml -p baka-ffi playback --lib -- --test-threads=1` 24 项通过；`cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host workspace_transport --lib` 9 项通过；`cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功，并更新本机忽略的 baka_ffi.dll。Flutter 工作区播放绑定/加载/本地播放/Android 原件源测试 12 项通过。测试进程为 loopback 配置 NO_PROXY，未修改系统代理设置。C ABI 新测试最初在整组运行中出现 Windows 连接重置，手写 TCP 夹具修补后仍复现；替换为标准 axum HTTP 夹具后整组通过，没有放宽断言或忽略失败用例。git diff --check 通过。

仍未完成：播放地址返回到平台 source 安装之间的竞态、切工作区暂停及当前曲租约；正式默认本地启动/版本解锁/共享切换 UI；旧 getMediaSource 及全应用其他生产者的收口；Android 系统媒体入口；专辑/歌单总览与目录侧车封面 UI 覆盖；断网、权限/外置盘变化、后台锁屏、大库性能与实际出声的设备验收。本轮没有 Android APK/真机或 Apple 构建证据。P0 仍在开发，P1 暂不启动。


## 切片 109：工作区切换时的平台音频暂停与加载取消

状态：默认暂停策略接入 Android 本地预览启动的 PlayerService（this commit）；继续 P0，正式入口和“只听完当前曲”临时租约仍待完成。

- WorkspaceService 增加应用生命周期内的平台播放边界：Rust 提交新策略后同步通知播放器废弃旧请求，再等待暂停/取消加载完成，工作区切换 Future 才完成。存储失败仍保持原策略；遗失原生响应仍按既有机制查询、协调或进入 fault。终态 fault 先发出原生网络关闭，不被未完成的平台暂停阻塞；原生关闭确认与平台暂停失败分别记录/传播，不把网络关闭当作已经停止出声的证明。
- PlayerService 绑定可选的工作区 owner。工作区 epoch 改变或策略失效时，远程当前曲立即递增播放代次、清除原生预取 token、保存当前位置，并暂停平台播放器、取消未完成加载；晚到的 provider、source 加载和元数据回调不能安装/自动播放旧源。本地曲目不重建会话，不因工作区切换暂停。
- 系统播放按钮和共享播放入口等待暂停边界，纯本地或 fault 状态不恢复远程已安装源。重新进入在线保持静默，用户主动恢复时重新解析并从保存断点加载。Rust 仍拥有队列排序/重复/随机策略；Flutter 使用 Rust 返回的 nextIndex，在纯本地模式下阻止自动跳到远程项目并保留当前选择。
- main 在已有 Android 本地预览启动路径把同一 WorkspaceService 传入播放器；既有未受管理启动保持兼容。没有新增本地音乐复制、托管导入或复制回退，也没有翻转正式默认入口。

验证：Flutter 生命周期、工作区服务/播放绑定、平台加载、单曲音质、本地播放、Android 原件源、音频中断/路由、旧启动与工作区启动回归共 65 项通过；新增生命周期测试使用真实 Rust 工作区策略和可控平台播放器，依次覆盖播放中暂停等待/通知按钮/断点保存、静默在线重入、过期解析、安装中取消、本地会话连续性、混合队列自动续播限制及 fault 网络先撤销/暂停失败传播。首次断点断言失败是夹具缺少 restoreFromPrefs，补齐真实启动顺序后通过；扩大测试清单首次误写了不存在的 player_audio_interruption_test.dart，执行用例 46 项通过但命令失败，修正清单后整组通过，没有把失败命令记为成功。4 个 Dart 文件 analyze 无问题，git diff --check 通过。

边界与下一步：这次是默认“暂停联网并切换”的播放器生命周期实现，未实现当前曲许可租约、继续下载决策及联合确认 UI；只听完当前曲必须绑定 session/trackId/请求链，并禁止预取及下一首，不能用重新开启全局网络替代。正式默认本地启动、版本解锁、共享工作区切换和全部生产者收口尚待接线；系统媒体入口、封面 UI 覆盖和 Android 断网/权限/外置盘/后台锁屏/实际出声的设备验收仍未完成。本轮仅为 host 回归，没有新 APK/设备或 Apple 构建证明。P0 未完成，P1 暂不启动。


## 切片 110：当前曲临时许可的 Rust 请求链基础

状态：Rust 策略和传输层的单链临时许可已实现并验证（this commit）；未接平台已安装源确认和产品切换决策，“只听完当前曲”仍未交付。继续 P0。

- 原有 Stream 许可只有工作区 session/epoch/能力，同一代次的不同曲目可以持有相同许可，不能直接拿它作为当前曲白名单。原生每次初始请求分配独立链编号；后续 Range、重定向、解码窗口和 HLS 子资源继承原始链，不重新申请全局许可。缓存代次仍使用原始许可范围，不因新链编号破坏在线解析缓存复用。
- Rust 新增易失 CurrentStream 描述和 continueStream 转换：绑定原始许可、链、播放 session 和 platform/id，转入本地后全局 networkAllowed 仍为 false，普通 permit/check 和新平台请求仍被拒绝。仅保留已持有 guard 的选中链及其必要后续读取；其他音频、预取、插件、封面、歌词、下载和更新请求不被放行。描述不进入设备 preferences；公开快照只呈现播放 session/曲目，不暴露原始许可或链编号。
- 传输层只接受仍由存活原生请求持有的链；过期、外国工作区或失去 owner 的描述不能创建/复活链。releaseStream 按播放 session 撤销，晚到的旧 session 终止不误撤销当前链；普通切本地、回在线、恢复纯本地和 fault 清除例外。释放时计数耗尽也先关闭例外并进入 fault，错误路径同步取消失效原生请求。
- 新增真实 HTTP 回归：同一工作区许可下选中 HLS 链继续，其他音频被拒绝；在本地第一次读取变体时产生的密钥/初始化片段/分片继续继承旧链；释放后全部拒绝且不再访问原端。已经打开的音频 body 随释放取消。
- C ABI 明确拒绝 raw continueStream 描述。平台已安装源尚未原生确认，不能让 Flutter 猜链编号或自行指定曲目身份来授予例外；后续应由原生播放 owner 根据已确认的源和播放代次选链，再提交内部策略。此限制没有改变现有默认暂停行为。没有新增 Android 音乐复制或复制回退。

验证：Rust core 全部 51 项、workspace_transport 11 项、proxy 全部 27 项通过（2 个外部样本用例保持条件忽略）；串行 FFI 播放回归 25 项通过，包括新 C ABI 拒绝用例；cargo build -p baka-ffi 成功并更新本机忽略的 DLL。更新 DLL 后 Flutter 工作区/播放器/原件源/启动回归 65 项通过；git diff --check 通过。最初传输测试发现 releaseStream 的 playbackSession 缺少显式 serde 字段映射，修正协议映射后通过，未放宽断言。测试进程仅为 loopback 配置 NO_PROXY，未修改系统代理设置。

下一步：接原生 source 安装确认及当前播放代次/曲目核验，绑定完成/取消/失败自动释放，再接共享切换确认面板和在线来源标记；继续下载的任务白名单和联合决策仍单独待做。正式默认本地入口、版本解锁、全应用生产者收口、系统媒体入口及 Android 设备验收仍未完成。本轮没有设备播放或 Apple 构建证明，不能把 Rust 单链许可测试当作产品当前曲继续播放验收。


## 切片 111：实际播放源的原生安装确认

状态：受管理播放器已在加载成功后、发出 play 前确认实际选择的源；Rust 已安装记录和 continueCurrent 协议可用（this commit）。当前曲继续播放的 Dart 状态、自动终止事件与切换确认 UI 仍待接入，继续 P0。

- Rust 为正式播放解析记录当前代次、请求曲目的 platform/id，以及代理拥有的主源/兼容源 URL 和原始 guard。预取不建立或替换可安装记录；缓存命中从代理取回缓存源原本的链，不用新解析请求的链重新授权旧会话。
- 新增 __playbackInstalled：核验确认代次、曲目身份、精确 URL、当前工作区许可及仍有效的原生选择记录，拒绝错误源、错误曲目、预取源、旧代次和撤销后的确认。BakaAudioHandler 在 setAudioSource 成功并选出实际兼容源后执行同步确认，再允许 play；确认失败不能自动出声。PlayerService 在已有工作区绑定的远程路径使用原始请求身份确认，本地文件和未受管理旧启动不进入该路径。
- C ABI 的 continueCurrent 只接受原生已确认播放 session；Rust 根据记录生成内部单链描述，原始 continueStream 仍被拒绝。prepare 不改真实策略；commit 与原生 begin/确认共用选择锁，避免核验旧曲后被新选曲抢先、再提交旧许可的竞态。授予前再次核验 URL 仍存在于代理，不能只靠保留的 guard 让过期 URL 获得例外。
- 新选曲/取消通过现有 __playbackBegin 同步清除安装记录、释放旧 session 的例外。新增 __playbackReleased 终止匹配 session，旧回调不能释放新曲；未安装或加载失败的会话终止也废弃代次，晚到的解析/确认不能重新安装。此 API 的完成/失败事件接线仍需下一步完成，不能把 API 测试当作播放器所有终态已经接入。
- 保留 Android 原件索引与播放，没有新增音乐复制、复制回退或音乐落盘缓存。正式默认入口未翻转，没有新增当前曲继续播放按钮。

验证：串行 cargo test -p baka-ffi playback --lib -- --test-threads=1 28 项通过；workspace_transport 11 项及真实代理 workspace_streaming 8 项通过。新增真实 C ABI/HTTP 用例覆盖预取拒绝、精确身份/源确认、在线缓存源重用、prepare/commit、当前链继续/其他链拒绝、旧 session 终止、再次进入在线、begin 自动释放和加载失败后的迟到确认；12 轮并发选择/提交检查不存在遗留旧许可。cargo build -p baka-ffi 成功并更新本机忽略的 DLL。Flutter 播放/工作区/原件源/中断路由/启动回归 68 项通过，包括加载后确认先于 play、拒绝确认不播放，以及实际原生桥接确认；3 个 Dart 文件 analyze 无问题，git diff --check 通过。

测试过程：HTTP 集成夹具首次错误地给 prepare 携带 commit 的 revision 字段，被严格协议拒绝，修正后通过。一轮整组 cargo 测试停在已有并发 FFI 用例，进程仍存活而不再输出；核对可执行文件路径后终止该测试进程，单独用例和整组二进制诊断运行通过，后续 cargo 整组及最终 28 项通过。该次停住的根因仍未确认，未把停住或被终止的运行记为通过。没有放宽断言或忽略失败用例。

下一步：WorkspaceSnapshot 接入当前曲例外呈现；播放器只在匹配的已安装 session 下保留当前曲，不重新解析、不预取/自动跳远程下一首；完成/停止/取消/失败释放并更新工作区呈现，然后接共享切换确认面板、在线来源标记及下载任务决策。正式默认本地启动、版本解锁、全应用生产者收口、系统媒体入口和 Android 真机验收仍未完成。本轮为 host 验证，没有 APK/实际出声/后台锁屏或 Apple 构建证明，P0 尚未完成。


## 切片 112：当前曲继续播放的播放器生命周期

状态：完成共享播放器与原生当前链的生命周期接线（this commit），继续 P0。上一切片 111 已签名提交 b0e8ff7。

- WorkspaceSnapshot 呈现原生 currentStream 的 session 与曲目身份；WorkspaceService 提供 continueCurrent 和串行 snapshot 刷新。临时例外不写入设备偏好，不随冷启动恢复。
- PlayerService 仅在原生确认的 session、队列选中曲目与已安装源一致时，允许切回本地继续当前曲；没有重新解析、重新安装或暂停现有源。重复请求幂等，修改启动偏好也不打断该曲。其他工作区变化沿用默认暂停行为。
- 当前曲暂停/通知栏恢复沿用已安装源；自然结束（包括单曲循环）、通知栏停止和运行期错误通过现有同步 __playbackBegin 清除原生记录并撤销链，随后刷新工作区呈现。该步骤使用现有 begin 终止路径，没有将独立 __playbackReleased API 接为新的 Dart 事件入口。恢复纯本地模式也撤销例外。播放失败仍保留错误提示，取消旧加载产生的错误不触发重复停止。
- Flutter 本地模式不发送预取进度，Rust progress 入口也拒绝本地模式预取，不能通过直接调用 ABI 绕过 UI。当前曲结束前先停止，不能循环当前远程曲或自动跳远程下一首。停止后的通知栏播放不能重新联网解析。
- Android 继续直接索引/播放原件，没有新增音乐复制、复制回退或音乐落盘缓存；旧托管导入的兼容路径保留。

验证：cargo test --manifest-path rust/Cargo.toml -p baka-ffi playback --lib -- --test-threads=1 28 项通过；cargo build -p baka-ffi 成功，更新本机忽略的 DLL。Flutter 串行执行 workspace_current_stream_test、workspace_player_lifecycle_test、workspace_playback_binding_test、workspace_native_bridge_test、workspace_service_test、workspace_startup_test、workspace_online_startup_test、playback_loading_test、local_playback_test、android_local_audio_source_test、android_local_directory_test、android_local_music_runtime_test、audio_interruption_policy_test，共 67 项通过。新增真实 Rust C ABI/回环 HTTP 集成验证已安装源在本地继续可访问、终态后 403、无额外安装/解析、直接 ABI 预取拒绝、偏好不保存例外及上述终态；音频平台使用夹具，不代表实际出声或设备证明。3 个 Dart 文件 analyze 无问题，git diff --check 通过。

测试过程：新增夹具先修正当前 just_audio 的 PlayerException 第三个参数；Flutter 测试绑定默认 HTTP 返回 400，改用夹具内的真实 HttpOverrides 后再验证原生代理实际响应，未放宽 200/403 断言。初次 analyze 提示 if 缺少花括号，修正后复检。

下一步：接入复用应用组件的共享切换确认面板（默认暂停 / 只听完当前曲 / 取消）、在线来源标记及下载任务决策；继续正式默认本地启动、版本解锁、全应用生产者收口、系统媒体入口和 Android 真机验收。正式入口没有翻转，本轮没有新增按钮、导航/主题变化、APK、后台锁屏或 Apple 构建证明，P0 尚未完成，未启动 P1。


## 切片 113：运行时拥有当前曲继续播放切换

状态：完成共享 WorkspaceRuntime 的当前曲切换入口（this commit），继续 P0。上一切片 112 已签名提交 2b00dc5。

- WorkspaceRuntime.continueCurrent 与普通模式切换使用同一个串行队列；先提交原生已安装 session 的单链例外，再按逆序等待在线生产者停止，完成后才发布本地可见模式。清理期间 busy 保持为 true，不能让界面将尚未完成的清理呈现为已完成切换。
- 无效 session 的原生拒绝保留在线模式与现有音频，不调用生产者停止。停止失败沿用故障关闭和资源所有权保留规则：原生撤销当前曲例外、播放器停止、失败的服务留待 retryCleanup，不启动替代服务。
- PlayerService 暴露只读 continuablePlaybackSession，统一排除未安装/加载中、本地曲、暂停和 MV；运行时仅接收会话身份，许可、原始 URL 和授权核验继续属于 Rust。原直接策略方法复用该就绪判断。
- 真实 C ABI/回环 HTTP 播放测试改为通过运行时创建/停止在线生产者。人为阻塞 stop 验证全局网络已关闭、当前音源仍返回 200 且继续播放、可见模式和 busy 等待清理；补充精确无效会话错误以及停止失败撤销/清理重试。原生命周期、单曲循环和通知栏边界继续验证。

验证：workspace_current_stream_test 与 workspace_runtime_test 共 13 项通过；共享播放/工作区/启动/Android 原件/中断策略回归 79 项通过。3 个相关 Dart 文件 analyze 无问题，git diff --check 通过。本轮没有 Rust 改动，使用切片 112 构建的本机 DLL。无效会话测试首次误预期 Dart StateError，实际是原生 RustBridgeException(playback_installation_expired)，改为核验精确原生异常后通过。

范围与下一步：确认面板所需的运行时切换入口已接通，但正式 main 尚未持有反复切换运行时，界面入口仍待接入。继续组合共享切换面板、下载任务选择与来源标记，然后接正式入口/解锁/启动策略。没有新增 UI、导航、主题或 Android 音乐复制；没有 APK/实际音频输出/后台锁屏或 Apple 设备证明，不能把 host 夹具当作真机验收。P0 尚未完成，P1 未启动。


## 切片 114：本地当前曲的迷你播放器与来源提示

状态：完成本地壳对当前曲例外的真实 UI 呈现（this commit），继续 P0。上一切片 113 已签名提交 3d44d05。

- 提取 LocalWorkspaceMiniPlayer 并用于 LocalStartupHome；订阅选中曲目和真实 WorkspaceService 状态。本地曲沿用现有显示规则，远程曲只在原生当前曲例外与实际已安装 session 匹配时显示。普通在线曲目不会暴露在本地壳；例外撤销后自动隐藏。
- 共享 MiniPlayerBar 同时订阅工作区状态，在当前曲继续播放期间显示“在线音源 · 只听完当前曲”，明确该状态仍使用网络音源。保留原玻璃底座、圆角、封面、进度和播放/队列控件，不建立另一套本地播放器样式；暂停时来源提示仍保留。添加英文和繁体中文文案，重新生成 catalog。
- 扩展现有真实原生播放集成为 widget 测试，原生/文件/HTTP 操作用 runAsync 执行。核验无选中/普通在线曲目的本地迷你栏隐藏、继续当前曲后显示、暂停保留、完成撤销后隐藏；明暗主题、320×600 纵向和 844×390 横向及 200% 字体无布局异常。原终态/生产者清理检查保留。

验证：当前曲 UI、local_workspace_shell 与 localization 共 22 项通过；共享播放/工作区/启动/Android 原件/中断策略/本地壳/语言回归共 100 项通过。4 个相关 Dart 文件 analyze 无问题，git diff --check 通过。没有修改导航路由、根主题或 Rust 算法；使用切片 112 的本机 DLL。测试使用音频平台夹具，明暗/布局和原生 HTTP 的 host 验证不是 Android 实际播放或后台证明。

下一步：正式入口接入运行时和共享切换确认面板，补齐下载任务例外选择、隐秘解锁与默认本地启动。现有本地预览壳已经消费当前曲例外呈现，但目前仍没有切换按钮，不能将该 UI 修复记为完整模式入口已交付。Android 继续直接使用源文件，没有新增音乐复制或复制回退。P0 尚未完成，P1 未启动。


## 切片 115：共享工作区切换控件与当前曲确认面板

状态：共享控件及真实运行时交互完成（this commit），正式启动入口接线仍待完成，继续 P0。上一切片 114 已签名提交 8544381。

- 新增 WorkspaceModeControl，复用 MiuixButton、BakaCard 与 showAppAdaptiveSheet。未解锁不显示；切换/等待确认期间禁用重复请求。无远程播放和下载时直接切换；活动任务使用同一张自适应确认面板，默认主操作“暂停联网并切换”，当前曲次操作“只听完当前曲”，以及取消。
- 面板取消或点击遮罩不改变工作区、epoch 或服务；恢复纯本地后隐藏控件。模式显示和忙碌状态跟随 WorkspaceRuntime，继续当前曲通过 runtime.continueCurrent 提交，保留原生权限与在线生产者停止边界。错误使用可读、可翻译的内联提示，不显示原生诊断或路径。
- 面板捕获展示时的已安装 session，确认时不改用后来选中的曲目；原生拒绝过期 session 后保留原有模式，不能悄悄批准替代曲。下载数量通过应用提供的 ValueListenable 实时呈现，明确切换后暂停且保留进度；本轮没有提供“完成这些下载”按钮，因为下载任务级原生例外还未接通，不能把数量提示当作下载授权实现。
- 现有真实 Rust C ABI/HTTP/播放器 widget 集成改为实际点击控件、取消和确认当前曲，仍验证权限收紧先于在线服务停止、当前源继续可访问、结束及失败撤销。新增控件用例覆盖未解锁隐藏、无任务直接切换、重复点击、取消/遮罩关闭、下载数量变化、捕获会话身份、过期拒绝与恢复纯本地隐藏。明暗、纵横屏、200% 字体和键盘占位下所有面板操作可滚动到达。添加英文/繁体文案并重新生成 catalog。

验证：workspace_mode_control_test、workspace_current_stream_test、localization_test、app_page_transitions_test、secondary_navigation_test、adaptive_detail_workspace_transition_test 共 44 项通过；相关 3 个 Dart 文件 analyze 无问题，git diff --check 通过。共享底部弹层沿用现有呈现器，三个导航回归组同时执行；host 测试不是 Android 设备音频/后台/手势证明。本轮没有 Rust 改动或音乐复制，使用既有忽略 DLL。

测试过程：控件测试首轮停在首个用例清理。诊断输出证明交互已经完成，停住发生在 runtime.close 的清理等待；核对命令行后终止该测试进程，改用 runAsync 并在测试体显式关闭后正常结束。一次关闭后的 runner 报 Cannot close sink while adding stream，仅终止已核对的同任务 runner；不将被终止的运行记为通过。真实异步测试再修正“模式切换方法已返回”与按钮 finally 完成之间的等待，最终所有断言通过，没有忽略失败或放宽原生权限检查。初次 analyze 补齐 ValueListenable 的 foundation 导入和 if 花括号后复检通过。

下一步：正式 main 的空插件引擎仍缺少可反复启停、受工作区约束的插件恢复所有者，尚未挂载本控件；不能把共享组件/集成夹具记为正式入口已交付。继续插件生命周期、壳层模式/两侧路由状态、下载任务例外、版本隐秘解锁、默认本地启动与工作区设置卡片。Android 继续原件索引和播放，未新增复制回退。P0 尚未完成，P1 未启动。


## 切片 116：原生插件上下文的显式终止机制

状态：完成 Rust PluginHost 的终止取消基础（this commit），工作区注册表与正式启动接线仍待完成，继续 P0。上一切片 115 已签名提交 58293f1。

- 新增上下文级 Lifecycle，终止标记与活动调用注册表独立于 HTTP 请求许可。PluginHost.shutdown 幂等取消正在等待的调用并停止后台驱动，旧调用仍持有宿主引用时也能停止；终止后的新调用不能执行脚本或恢复旧上下文。
- eval、脚本加载、LX 初始化、call_entry、JSON 求值、全局检查与 LX 源解析均经过取消边界。QuickJS 中断同时读取终止标记，运行中的死循环可以从另一线程打断；取消不只对正在等待网络的 Promise 生效。重新进入在线应创建新宿主，不能复活被终止的上下文。
- 后台驱动注册与 shutdown 使用同一后台槽锁，终止后迟到的驱动注册立即取消；终止注册表先取出句柄再唤醒调用，避免取消时的 Drop 重入锁。宿主 Drop 也执行终止，保留现有资源释放行为。
- 新增宿主集成验证未完成 Promise、长计时器中的脚本加载、持有 Arc 时打断死循环、LX 后台计时器停止及迟到驱动注册；验证另一插件继续正常执行。生命周期单元测试验证尚未轮询的后续任务不执行、重复终止及终止与完成相遇时拒绝结果。

验证：baka-plugin-host 的 lib 53 项、host_shutdown 4 项、lx_background 3 项、lx_lifecycle 4 项，共 64 项通过。baka-ffi playback 28 项通过，plugin 筛选 20 项通过、1 项既有忽略；忽略项未计入通过。cargo build -p baka-ffi 成功并更新本机忽略 DLL；workspace_current_stream_test、workspace_mode_control_test、workspace_runtime_test、playback_loading_test 共 28 项 Flutter 测试通过。git diff --check 通过。新文件经 rustfmt 格式化，没有大范围重排既有 Rust 文件。

测试过程：首次宿主回归的两个旧回环 HTTP 用例出现 Windows 10054 连接重置；设置 NO_PROXY、移除进程代理和临时禁用测试客户端代理均未消除，未误记为代理问题或实现通过。只在诊断期间打印底层错误，生产网络代码已恢复原状。旧 TCP 夹具完整读取请求头、关闭写端并有界收尾后通过；改动只在 test 模块，保留真实 200/正文/头断言。新 LX 后台夹具首次缺少 request handler，补齐 LX 协议后通过。最终测试未忽略失败或降低权限检查，所有进程环境改动在命令结束恢复。根目录 DLL 首次复制因遗留的本仓库 flutter_tester 占用失败，该次 Flutter 通过不作为新 DLL 证明；核对测试进程路径、命令行和加载模块后清理，待进程退出再次复制，并核验目标与构建 DLL 的 SHA-256 相同，再运行最终 28 项通过。

下一步：将显式终止接入原生注册表与工作区停止所有者；为正在初始化的旧代次提供原始许可/取消和发布核验，防止切回本地后迟到安装。随后接 Dart 插件恢复/停止步骤与正式壳层控件。当前没有将 shutdown 挂到正式工作区生命周期，不能据此声称插件已完整随模式启停或正式入口已交付。Android 仍直接使用原件，无新增音乐复制或复制回退；没有 APK/设备音频/后台或 Apple 构建证明。P0 尚未完成，P1 未启动。


## 切片 117：原生插件注册表随工作区停止与惰性重建

状态：完成原生注册表生命周期接线（this commit），继续 P0。切片 116 已签名提交 ea4218b。

- 工作区命令在原生权限锁内同步更新插件代次。切回本地、故障或撤销在线许可时，终止已运行与正在初始化的上下文，保留源描述、元数据、顺序与目录；不删除持久插件配置。普通传输命令保持原有请求链分配行为。
- 插件在执行用户源代码前登记其原始代次。恢复/重载在等待操作锁前捕获代次，注册表发布与排序更新核验原始许可；被取消的加载不能安装到新注册表。通用插件调用返回结果时再次核验，停止后的宿主也不再供后台更新采集读取。
- 重新进入在线只创建新的惰性槽位，首次调用才加载。旧宿主及旧初始化槽位不能复活；同一在线代次的快照/prepare 命令不重建插件。状态查询在释放注册表锁后读取代次，避免与模式切换形成反向锁序。
- “只听完当前曲”的可信原生切换经过相同注册表停止步骤，保留已安装音频的原始请求链，不因终止插件而使当前音频失效。播放生命周期测试继续覆盖当前源 200、非许可源 403、结束/通知停止/错误撤销及循环单曲停止；进入新在线代次验证 pending 和新上下文计数。
- 新增真实 ABI 测试：停止后目录不变、本地拒绝恢复、重新在线仅按需重建；长计时器中的并发注册表重载被取消，旧结果不能覆盖原目录。新增代次测试验证旧宿主终止、旧代次不能发布及初始化取消。播放夹具改用与生产一致的工作区观察回调，不再绕过注册表生命周期；跨代次计数改为验证新上下文，并保留缓存命中/旧许可拒绝断言。

验证：baka-plugin-host workspace_transport 11 项通过；baka-ffi playback 28 项、workspace 8 项、plugin 22 项通过，另 1 项既有在线服务 smoke 忽略（不计通过）。cargo build -p baka-ffi 成功；根目录忽略 DLL 更新并与构建 DLL 的 SHA-256 核验相同。workspace_current_stream_test、workspace_mode_control_test、workspace_runtime_test、playback_loading_test 共 28 项 Flutter 测试通过；修改的 Dart 测试 analyze 无问题，git diff --check 通过。本轮无导航/主题修改，无 Android 或 Apple 设备证明。

测试过程与限制：最初工作区筛选中的视频 HTTP 夹具在 Windows 未可靠完成响应，出现 HEAD 重定向断言收到 GET 的失败；响应收尾修正保留为独立变更，生产请求代码未改。相关筛选最终通过。扩大至整个 baka-ffi lib 时，视频夹具及并发延迟断言仍曾失败，随后停在 WebDAV 回环夹具；核对路径、命令行和父进程后结束该次测试，未将全库运行记为通过。两个失败用例单独复检及相关完整筛选复检通过，WebDAV 挂起仍待独立排查。新增并发夹具首次调用签名参数错误、Flutter 新状态断言首次缺少 Map 类型转换，均修正后重新运行通过，未忽略失败或放宽权限检查。

下一步：Dart 延迟派发的插件恢复仍须携带派发时的原始许可，不能仅在抵达 ABI 时捕获当前代次；LX 更新候选验证的临时宿主也需要同一生命周期边界。之后接可反复启停的正式 runtime 所有者、模式控件与两侧路由状态、下载任务例外、隐秘解锁和默认本地启动。当前注册表工作不能代表正式主入口已交付或所有在线生产者已完整隔离。Android 本地音乐继续索引和播放原始源文件，无新增音乐复制/复制回退；历史托管导入保持兼容。P0 尚未完成，P1 未启动。

提交过程：代码与相关检查完成后的最初两次签名尝试，仓库配置的 1Password SSH 签名程序返回 `failed to fill whole buffer` / `failed to write commit object`，未产生提交。保留签名配置，未改用无签名提交或推送；注册表生命周期与视频测试夹具修正分别处理。


## 独立修复：回环视频探测夹具

原始裸 TCP 夹具假定请求始终到达并可能无界等待。改为本机 axum 服务，明确检查 HEAD /video → HEAD /target → GET /video、Range 头与 2.0 KB 结果，并在探测结束后执行有界优雅停止。没有修改生产视频探测行为。cargo test -p baka-ffi --lib video_request::tests::workspace_online_probe_follows_redirect_and_range_fallback 通过；验证时临时设置回环 NO_PROXY 后恢复。与插件/工作区功能分开提交。

## 切片 118：插件注册表派发携带原始许可

状态：完成插件许可的 Rust ABI 与 Dart 恢复/修改/排序边界，尚未挂载正式主入口。签名提交仍未落盘；保留切片 117 的暂存边界，本切片作为后续独立变更。P0 尚未完成，P1 未启动。

- 受管理引擎的注册表恢复与排序信封必须携带 workspacePermit。原生在等待注册表操作锁前验证 Plugin 能力的原始许可，并在同一策略锁内捕获对应插件代次；缺失、错误能力、过期或其他会话许可不能借用当前代次。未接入工作区的历史引擎保留无许可数组 ABI 兼容。
- 新增 WorkspacePluginBinding，为主 isolate 派发提供临时许可，并允许 runtime/startup 步骤传入其已经捕获的许可进行恢复。runtimeStep 已接可重复启停的 WorkspaceRuntime：停止钩子要求策略先撤销，再通过原生状态确认注册表停止；真实桥接连续两次在线→本地验证新上下文惰性恢复、计数重置和无待清理所有者。绑定重复创建与在线时直接解除被拒绝；停止宿主继续由原生工作区命令负责，绑定本身不复制或销毁插件配置。
- RustBridge 在读取插件偏好/派发工作线程前捕获许可；恢复的逐项坏插件定位、修改失败回滚和排序失败回滚均沿用原始许可。工作区取消直接抛出，不进入坏插件降级或在新代次重试，不将插件标为 disabled、不写回权限错误、不将取消记为 startupPluginError。
- 接纳线程结果、恢复读取的偏好及持久化前复核原始原生许可。被拒绝的初次恢复不提前接纳 prefs 清单。许可只存在调用信封，不混入插件记录、快照或备份。正式 runtime 仍须串行拥有平台持久化和启动/停止顺序，不能将这些边界检查描述为所有平台写入与模式切换已原子化。
- ABI 测试增加重新进入在线后提交旧许可及缺失许可，证明在脚本执行前拒绝且目录保持不变。Flutter 新测试覆盖本地拒绝插件修改、旧 permit 的恢复拒绝、延迟许可派发跨模式后拒绝、插件偏好与启用标记不变、新许可恢复正常和绑定解除限制。受管理播放集成夹具显式创建插件绑定，保留真实播放器终止/续播断言。

验证：baka-ffi workspace 8 项、plugin 22 项（另 1 项既有忽略）、playback 28 项通过；cargo build -p baka-ffi 成功，根目录忽略 DLL 更新并与构建 DLL 校验相同。workspace_plugin_binding_test、workspace_current_stream_test、workspace_playback_binding_test、workspace_mode_control_test、workspace_runtime_test、playback_loading_test、lazy_plugin_bridge_test、lx_plugin_activation_test、plugin_order_test 共 37 项 Flutter 测试通过；bridge、绑定和四个受影响测试共 6 个 Dart 文件 analyze 无问题。没有导航/主题修改，没有 Android 或 Apple 设备证明。

测试过程：两项原生目录测试首次仍按旧数组返回值比对新的注册表对象，修正为对象的 catalog 断言后通过；权限拒绝断言保留。视频探测旧 TCP 夹具的半关闭修正仍有间歇性失败，独立夹具变更改用 axum HTTP 服务，保留 HEAD 重定向、405、GET Range、总大小及完整请求序列断言，最终工作区筛选通过，生产探测代码未改。新增 Dart 延迟夹具首次替换绑定回调后又调用受身份检查的旧回调，提前拒绝造成等待 marker 超时；改为测试回调直接捕获策略许可，复检全部 37 项通过，没有降低生产身份检查。此前全库 WebDAV 挂起仍待独立排查，不报告全库通过。

提交过程：重新尝试切片 117 的签名提交时，1Password 再次返回 failed to fill whole buffer / failed to write commit object。未更换签名方式、绕过签名或推送；两个实现切片及 HTTP 夹具修正仍待签名恢复后分别提交，现有最新提交仍为 ea4218b。

下一步：把已验证的插件 runtime 步骤挂载到正式入口，并补齐 LX 更新临时验证宿主的原始许可与上下文终止。随后继续两侧路由状态、下载任务例外、隐秘解锁和默认本地启动。Android 本地音乐继续使用原始源文件，未增加音乐复制或复制回退，历史托管导入继续兼容。


## 切片 119：LX 更新临时宿主与安装使用原始代次

状态：完成更新收集、临时验证宿主和 Dart 更新安装的工作区边界；正式主入口仍未挂载完整运行时，P0 尚未完成，P1 未启动。

- __lxUpdates 在进入收集前验证派发时的 Update 许可，整个收集/下载/验证过程由同一原始请求持有；下载使用原始请求的 follow-up，不在新在线代次重新获取许可。受管理引擎缺失许可、错误能力或旧代次均在读取更新提醒/发出请求前拒绝；历史未管理引擎保留兼容。
- 临时 LX 验证宿主在执行候选源代码前登记到原生插件生命周期。切回本地时同时终止已运行插件与验证候选；临时宿主没有进入注册表也能被停止。候选结果发布在槽位原始许可锁内复核注册表指针，更新不能回灌被删除、替换或撤销的槽位。
- workspaceLxUpdatesStep 向轮询传入启动步骤的原始 Update 许可。Dart 每轮在收集前捕获 Plugin 许可并随候选队列保留，安装和失败回滚沿用该许可；不会在等待下载后重新获取新代次。重新启动轮询递增代次并清空旧候选，停止清理许可和计时器，工作区取消不覆盖已有更新错误。
- 原始许可只保留在调用与内存候选中，未写入插件记录、快照或备份。继续遵循原生 Rust 解析/策略与 Flutter 生命周期适配分工，没有新增音乐复制或复制回退。
- 新增真实引擎验证：Update 能力/缺失/过期许可拒绝；候选脚本进入死循环后切回本地并立即重新在线，三秒内终止，旧收集不能发布，目录不变，新槽位仍为 pending，HTTP 请求只有一次。新增真实 Flutter 桥接验证更新在服务端响应尚未返回时被取消，重新进入在线后原配置/版本/错误保持，旧轮询不请求；新许可可完成版本更新且身份不变，许可字段不进入持久配置。

验证：baka-ffi lx_update 4 项通过；workspace 10 项、plugin 22 项（另 1 项既有忽略）、playback 28 项通过。cargo build -p baka-ffi 成功，根目录忽略 DLL 更新并核验与构建 DLL 相同。workspace_lx_updates_test、workspace_online_steps_test、lx_plugin_updates_test 和切片 118 的九个回归文件共 40 项 Flutter 测试通过。bridge、online_steps 和两个新/修改的更新测试共 4 个 Dart 文件 analyze 无问题；新 Rust 测试文件经 rustfmt 格式化，未大范围重排现有 Rust 文件。没有导航/主题改动、设备音频或 APK/Apple 构建证明；此前全库 WebDAV 挂起不因这些筛选通过而视为解决。

测试过程：首次 analyze 报许可检查缺少花括号，补齐后通过。首次 managed LX 夹具按已启用音源处理新导入导致 selectedLxId 为 null；改为与真实导入策略一致，显式启用并唤醒惰性宿主后复检全部 40 项通过，没有改变生产导入默认禁用行为。构建与测试过程的 NO_PROXY 临时值在命令结束恢复。

提交状态：切片 117 的暂存边界仍保留；118、119 与独立 HTTP 夹具修正保留为工作区后续变更，签名恢复前不宣称已经提交或推送。本次再次请求切片 117 的原子签名提交，1Password 仍返回 failed to fill whole buffer / failed to write commit object，未产生提交；现有最新提交仍为 ea4218b。

下一步：把已验证的插件/更新/下载步骤与封面/播放绑定组合为应用启动所有者，再接正式两侧页面与状态保留、隐秘解锁和默认本地入口；下载任务白名单例外与真实设备验收仍待完成。Android 本地音乐继续直接索引和播放原始源文件，历史托管导入保持可读兼容。


## 切片 120：应用启动所有者组合与失败清理

状态：现有 BAKA_LOCAL_STARTUP 本地入口已接入统一 WorkspaceApplication；正式默认入口、两侧页面切换和隐秘解锁仍未交付，P0 尚未完成，P1 未启动。

- WorkspaceApplication 统一持有封面、播放与插件绑定、共享 QualityResolver 和可重复启停的 WorkspaceRuntime。在线步骤按插件恢复→LX 更新→下载组合；下载仍使用已有 workspaceDownloadsStep/WorkspaceDownloadSession。构造要求原生本地策略已经就绪，不读取插件/网络偏好，不启动在线生产者；构造过程中若绑定冲突，清理本次已创建的绑定并保留既有所有者。
- main 的本地入口在 PlayerService/UI 初始化前发布应用所有者，并让播放器与下载共用其解析器，保持既有本地队列命名空间和同一个应用播放器。没有改变默认启动开关、Android 入口限制或页面/主题；普通模式切换保留应用绑定，避免释放共享播放与封面状态。
- 启动工作经 WorkspaceApplication.bootstrap 管理。初始化失败先关闭该次已发布的运行时，再释放绑定；关闭失败同时保留原始启动错误和清理错误，不移除未清理的所有者。终止关闭后才能 dispose；清理重试继续由 runtime 执行，成功后才能解绑。没有用无条件清空字段掩盖停止失败。
- 新增真实核心/策略桥接的应用所有者测试：本地构造不解析损坏插件偏好、原生注册表为空；绑定冲突的部分构造回滚、重复所有者拒绝；在线步骤启动、模式往返惰性重建、绑定身份与本地封面缓存键保留；启动失败回本地、关闭时清理失败保留所有者、重试成功后解除绑定。该测试使用注入的下载步骤来验证组合顺序与失败清理，不作为真实 DownloadService、Android 音频或系统后台证明。

验证：workspace_application_test 单独通过；它与切片 119 的十二个回归文件、startup_tasks_test、startup_bridge_test、android_local_music_legacy_startup_test 共 45 项 Flutter 测试通过。main、应用所有者及新测试共 3 个 Dart 文件 analyze 无问题，相关代码经 dart format 格式化。没有导航/主题更改，没有新 Rust 生产逻辑；继续使用切片 119 已核验 DLL。此前 Rust workspace 10 项、plugin 22 项、playback 28 项及 LX 4 项通过记录保持各自范围，不把主机组合测试说成 APK/设备启动证明。

测试过程：首轮 analyze 提示初始化形式参数与花括号；改用私有字段初始化形式参数后，调用处必须使用其公共参数名，修正再次分析通过。新测试与最终组合回归均通过，没有忽略失败或放宽工作区/清理检查。

下一步：把运行时接到共享模式控件、隐秘解锁与工作区设置卡片，组合本地/在线两侧页面及各自保留的路由状态，再切换正式默认本地入口。在线网络设置恢复、播放命名空间切换、下载任务白名单例外及真实设备验收仍需完成。Android 原始源文件策略保持不变，无新增音乐复制或复制回退。

提交状态：已有暂存切片 117 的签名仍受 1Password failed to fill whole buffer 阻止。保留各切片与独立 HTTP 夹具的变更范围，没有包含用户未跟踪文档、无签名提交或推送；最新已提交记录仍为 ea4218b。


## 切片 121：进入在线工作区时恢复网络设置

状态：补齐 core-only 启动后在线网络偏好恢复，继续 P0；正式默认本地入口及两侧 UI 尚未完成，P1 未启动。

- WorkspacePluginBinding 在恢复插件之前，使用同一原始 Plugin 许可恢复已保存的 LX 代理与媒体探测设置。纯本地构造仍不读取这些偏好或创建 HTTP 客户端；损坏 JSON、非法代理继续使用已有默认值处理，并保留原偏好供设置页修复。
- Rust __lxNetwork 在修改配置前验证原始许可，并在原生策略锁内发布配置，拒绝缺失、错误能力与旧代次许可。未管理的旧入口保持兼容。Dart 网络设置保存也携带派发前的许可，撤销后不采用旧结果或通过新代次回滚配置。
- 新增真实 ABI 配置测试：缺失/错误许可不修改探测开关；在线→本地→在线后旧许可不能覆盖配置，当前许可可正常修改。新增 Flutter 核心引擎/真实策略测试：本地不恢复网络偏好且拒绝保存，进入在线恢复设置，非法代理和损坏 JSON 回退但不改写原偏好，旧恢复许可拒绝、在线设置可保存。

验证：baka-ffi lx_update 筛选 5 项通过（包括新增原生配置测试）；cargo build -p baka-ffi 成功，根 DLL 与构建 DLL SHA-256 匹配。workspace_network_restore、lx_network_settings、workspace_application、workspace_plugin_binding、workspace_lx_updates、workspace_online_steps、workspace_current_stream、workspace_runtime、workspace_playback_binding、playback_loading 共 34 项 Flutter 测试通过。修改的 bridge、插件绑定及新测试 analyze 无问题，dart format 与 git diff --check 通过。没有导航/主题更改，没有 Android 音频、APK 或 Apple 设备证明；既有全库 WebDAV 挂起仍未解决。首轮分析的两处 null-aware map 提示已修正后复检。

下一步：共享模式控件、关于页解锁、工作区设置卡片与两侧路由状态保留，随后正式默认本地启动；队列命名空间切换、下载任务白名单与设备验收仍待完成。Android 继续直接索引、播放原始源文件，无音乐复制或复制回退。

提交状态：保持切片 117 的原子暂存边界；118–121 和独立 HTTP 夹具修正尚在工作区，本轮再次签名提交 117 时，1Password 返回 failed to fill whole buffer / failed to write commit object，未生成提交；最新已提交记录仍为 ea4218b。没有暂存用户未跟踪文档，没有绕过签名或推送。


## 切片 122：共享关于页解锁入口与可访问激活

状态：本地设置已进入共享 AboutPage，七次版本激活及显式确认已接应用运行时；顶部工作区切换、设置卡片和两侧路由树仍待组合。继续 P0，P1 未启动。

- 本地设置复用原有关于页，通过 AdaptivePageRoute 打开，使用同一背景、Miuix 卡片与偏好项。版本信息集中到关于页的应用卡片，避免顶部装饰区与交互项显示重复版本。既有在线设置关于入口也使用同一个页面；预览应用绑定存在时自动获取 WorkspaceApplication 的运行时，测试可显式注入。
- 新增共享 WorkspaceVersionPreference。七次激活、相邻间隔不超过两秒时弹确认；间隔超限、取消或更换运行时重置计数。计数属于 Flutter 手势状态，解锁与持久偏好仍由 Rust 工作区策略及既有服务管理。触摸、键盘 Enter/空格与读屏语义激活走同一入口；正式帮助说明见 WORKSPACE_HELP.md。
- 确认仅通过 runtime.unlock 保存开启意图，不切换模式、不启动插件/更新/下载或上传曲库；重复激活已开启状态不再弹确认。保存失败显示错误，在策略仍可用时允许重试；不可用时提示重新打开应用且禁用确认。取消不保存开启。新增字符串提供英文/繁体翻译，由现有生成工具更新 catalog。
- 新增真实原生策略控件测试：六次不弹、七次确认、取消后重新累计、确认保存而网络仍关闭、再次激活不弹、超时重置、键盘及读屏、共享 AboutPage 的卡片内入口、偏好写入失败保持未开启与恢复后重试；在线生产者计数始终为零。本地设置导航测试确认进入共享关于页。

验证：workspace_version_preference、local_workspace_shell、about_page 以及规定的 app_page_transitions、secondary_navigation、adaptive_detail_workspace_transition 六个测试文件共 45 项通过。导航套件覆盖起始/中间帧、推入/返回及 Android/iOS 手势、明暗与横竖屏的既有范围；没有声称主机测试是真机证明。六个新增/修改 Dart 文件 analyze 无问题，dart format 与 git diff --check 通过。截图测试另一次通过；最初未提供 QA 字体的截图为默认测试字体，仅可检查布局。使用 Windows 微软雅黑与 Flutter MaterialIcons 后重新生成并查看 light-390-hero.png，核对关于页版本卡片与既有背景/间距；不将主机字体作为设备排版证据。

测试过程：首轮控件夹具使用 Material Scaffold，Miuix 弹层未挂载；改为生产使用的 MiuixScaffold 后出现弹层。初始偏好恢复会保存默认值，取消断言改为核对恢复后的原值，不要求存储键不存在。控件操作进入 Flutter 虚拟执行域后，测试结束阶段等待关闭曾挂起；核对各测试进程路径、命令和父进程后终止相应测试进程，在测试执行域内有界泵帧并验证运行时完整关闭，再释放夹具。分析提示、读屏句柄释放时机、关于页动画背景的 settle、横屏版本项滚动及顶栏遮挡的触摸坐标分别修正后复检。新增保存失败夹具最初错误期待原生故障，但真实服务在 commit 前写入偏好，写入失败保留原状态；改为验证未开启、继续可重试并在恢复存储后完成确认，没有放宽生产策略。

下一步：组合两侧保留路由的正式壳、顶部模式控件与工作区设置卡片，再切换默认本地启动。队列命名空间切换、下载任务白名单和 Android 原始源/后台/权限/卷状态的设备验收仍需完成。Android 不新增音乐副本或复制回退，历史托管导入保持兼容。

提交状态：再次尝试已暂存切片 117 的原子签名提交，配置的 1Password 返回 failed to fill whole buffer / failed to write commit object，未生成提交；最新已提交记录仍为 ea4218b。117 暂存边界保持，后续切片与独立 HTTP 夹具在工作区；未暂存用户的未跟踪文档，没有绕过签名或推送。


## 切片 123：两侧独立保留路由的工作区壳

状态：WorkspaceShell 组件与真实策略/运行时的主机回归完成；尚未在 main 中组合生产 AppShell 与 LocalStartupHome。继续 P0，不能将组件测试视为正式双工作区入口已交付。

- 工作区分别持有一个 Navigator，基础路由使用 AdaptivePageRoute，模式本身不进入路由历史。复用现有 RetainedTabView 的首次挂载、状态保留、指针/焦点/语义隔离与持续绘制；增加可选 duration，工作区使用 220ms，原在线标签页默认 460ms 保持既有行为。
- 运行时完成在线生产者启动后才首次构建在线页面；启动中或失败回滚保持本地，不创建在线页面树。只有当前工作区处理系统返回；对 NavigatorPopHandler 的返回回调再次检查当前模式，避免隐藏侧详情被一起弹掉。未定义的命名路由不静默替换为根页面。
- 解锁后顶部容纳共享模式控件，模式改变将焦点移到工作区标题并提供读屏 live region。两侧路由、编辑状态与滚动位置保留；切换不新建播放器，不修改 Android 原始源文件策略。控件由组合者传入，组件本身不负责新建在线服务。
- 新增真实原生策略/运行时的路由测试：Android/iOS 目标平台、明暗与横竖屏八种组合中，两侧详情和输入互不干扰；当前系统返回不弹隐藏栈；返回根页后草稿、滚动偏移和首次构造次数保持。挂起及失败的在线启动不创建页面树。帧零验证原页仍在原位、目标页从外侧进入，中间帧核对相邻绘制几何及真实 RGBA 像素，没有主题底色空隙；切换后标题获得焦点。

验证：workspace_shell_test 的 10 项及 retained_tab_view、app_page_transitions、secondary_navigation、adaptive_detail_workspace_transition 五文件合计 35 项通过；修改的两个壳文件与新测试 analyze 无问题，dart format 与 git diff --check 通过。本次没有 Rust 生产代码变化或 Android/Apple 构建、设备证明。跨平台主机导航目标不作为 iOS 真机验收。

测试过程：新测试生成字符串插值错误先修正后编译。路由回归最初发现隐藏侧详情收到系统返回，补当前模式回调守卫后八种组合全部通过；首个文本替换未匹配已格式化的回调，读回发现后按完整跨度修正。中间帧像素断言最初用 MaterialColor 与 Color 对象比较，实际字节相同但类型不同；改为精确 ARGB 数值比较后完整回归通过，没有放宽颜色边界。

下一步：通用插件调用（包括 search 的独立 worker 路径）目前仍在抵达原生时捕获当前许可，Dart 派发前原始许可及在线页面延迟偏好恢复的生命周期仍待接入。HomePage 首次挂载会恢复偏好并加载推荐，须完成这些准入/取消边界后再将生产两侧页接到 WorkspaceShell、模式控件与设置卡片，随后默认本地启动。播放命名空间、下载任务白名单和设备验收仍未完成。

提交状态：保持已暂存切片 117 的原子边界并再次请求签名，1Password 返回 failed to fill whole buffer / failed to write commit object，未生成提交；最新已提交记录仍为 ea4218b。后续切片及独立 HTTP 夹具在工作区，没有暂存用户未跟踪文档、绕过签名或推送。


## 切片 124：通用插件调用携带原始派发许可

状态：通用 callEntry、独立 search worker、直接媒体地址和远程歌词 worker 的原始许可已接线；在线页面跨偏好读取/延时任务的生命周期仍待补齐，正式双工作区入口尚未挂到 main。继续 P0。

- Rust 平台调用接受严格的 args + workspacePermit 信封。managed 引擎在访问插件槽位、初始化或执行脚本之前验证原始 Plugin 许可；槽位选取在原始策略锁内完成，避免快速本地→在线期间旧请求取得新槽位。初始化、执行、媒体代理准备与返回发布由同一个可取消请求覆盖，并保留槽位代次检查。
- 新 plugin_call 模块接纳既有插件、歌单/分享导入、按 ID 播放、音质、评论、视频与歌词分派逻辑，行为保持原分支。无插件的纯分享元数据解析仍走原本无需联网的分支。未管理的旧数组协议保持兼容；原生工作区、播放及其他内建命令保持各自已有许可契约，未改用泛化 Plugin 许可代替 Stream 租约。
- Dart 在派发 worker 前捕获许可，原生接收同一个不可变 token，结果采用前再校验。callEntry/search 支持传入更早捕获的原始许可，供页面生命周期下一步接入；空平台内建元数据调用不触发 Plugin 许可获取。worker 捕获与 provider Future 分开，避免把不可发送的 Future 带入 isolate。
- 直接 getMediaSource 与远程 getLyric 原来分别绕过通用入口，现同样携带原始许可。歌词 Future 缓存键加入许可代次，命中和新结果都在采用前校验，在线重入重新请求，不借用旧代次缓存。真实本地歌词仍直接读取本地 loader，不进入在线许可或插件路径。没有新增音乐复制/复制回退。
- 新增真实 ABI 测试验证缺失/错误/旧许可不唤醒惰性插件，未知信封字段拒绝，旧长任务撤销后不发布，新代次首次调用从新上下文计数，未管理数组协议仍可用。新增 Flutter 测试对通用调用、搜索、媒体、歌词四条路径人为延迟许可派发，再执行本地/在线往返；旧任务全部拒绝且新槽位保持 pending。另验证显式旧许可、正常搜索/媒体、歌词同代次缓存与跨代次重取、纯元数据不申请许可以及缺失绑定不能绕过原生闸门。

验证：新增原生 plugin_call 3 项通过；baka-ffi plugin 筛选 25 项通过、1 项既有在线 smoke 忽略（不计通过），workspace 11 项、playback 28 项通过。cargo build -p baka-ffi 成功；根 DLL 与构建 DLL SHA-256 匹配。workspace_plugin_calls、rust_bridge、workspace_plugin_binding、workspace_application、workspace_lx_updates、workspace_network_restore、workspace_current_stream、workspace_playback_binding、playback_loading 九个 Flutter 文件共 20 项通过。修改的 bridge 与新测试分析通过，进一步核对 API 签名后 dart analyze lib test 全部无问题。新 Rust 文件经 rustfmt，Dart 经 dart format；git diff --check 通过。无导航/主题变化，没有 Android/Apple 构建或音频/设备证明；旧全库 WebDAV 挂起未因此宣称解决。

测试过程：提取插件分派的首次定位使用了错误分享入口名，未找到目标时停止编辑并读回改用真实 __musicShare。将 String 参数改成借用 str 后，两处 HashMap 查找须同步改为 get(platform)，首轮编译错误修正后构建通过。现有 managed 原生测试调用夹具补原始 Plugin token，保留直接缺失/旧 token 的拒绝测试。第一次 workspace 筛选的回环 HTTP 视频探测夹具失败；该次未设置回环 NO_PROXY，临时排除 localhost/127.0.0.1 并恢复环境后完整 workspace 与 playback 筛选通过，没有更改生产探测行为或放宽断言。

下一步：HomePage 的偏好恢复、SearchPage 的延迟搜索及其他在线页面在保留于隐藏工作区时仍须具有活动/代次边界，不能在旧 Future 结束时重新申请新许可。补齐后组合生产 AppShell/LocalStartupHome、顶部模式控件与工作区设置卡片，再默认本地启动。播放命名空间、下载任务白名单与真实设备验收继续保留为未完成范围。

提交状态：本轮再次尝试原子签名提交已暂存切片 117，1Password 返回 failed to fill whole buffer / failed to write commit object，未生成提交，最新已提交记录仍为 ea4218b。117 暂存边界保持，后续切片及独立 HTTP 夹具仍在工作区；没有暂存用户未跟踪文档、绕过签名或推送。


补记：1Password 签名恢复后，原生上下文生命周期已签名提交为 eec742e，独立视频夹具提交为 3fb01fc。切片 118/119/121/124 的原始许可接纳、插件绑定、网络设置恢复与更新/通用请求采用按同一插件操作隔离功能合并入本提交；应用所有者与 UI 仍分开提交。当前再次验证 plugin 筛选 25 项通过、1 项既有 smoke 忽略，lx_update_workspace_tests 3 项通过；相关八个 Flutter 文件 19 项通过。

## 切片 125：首页与搜索页的工作区任务周期

状态：生产 HomePage/SearchPage 已接入 WorkspaceApplication 的运行时，主机集成回归完成；详情、云库等其他在线页面生命周期与正式双工作区入口仍未交付。继续 P0，不启动 P1。

- 新 WorkspacePageRequests 仅负责 Flutter 页面生命周期。偏好恢复、用户请求与分页在开始时获取原始许可 Future；任务周期随原生策略 epoch 或可见在线模式变化而失效。许可获取错误立即接管，避免调用者仍等偏好时产生未处理异常。请求采用前检查周期；页面释放后永远不可再采用。实际网络准入、撤销与结果发布继续由 Rust 执行。
- 首页偏好恢复和平台选择持有开始时的任务；推荐与榜单的派发、成功/失败结果和 loading 更新均检查页面代次。退回本地时停止 loading，隐藏页不响应目录通知继续加载，保留平台与滚动控制器。重新在线后才重新加载；未完成的偏好恢复重新开始。
- 搜索偏好恢复、热搜、初始查询与分页同样携带原始许可，隐藏页停止远程请求与 loading，不把取消误报为错误。保留输入、已完成结果、筛选和控制器；被切换打断的查询或追加页在再次在线后以新任务恢复，完整查询不重复执行。许可等待期间已被新查询/平台取代的任务在派发前退出。
- PluginDiscovery 的搜索、热搜、榜单可接受原始 token；推荐标签和推荐歌单两段请求复用同一 token，不能在第二段重新获取新代次许可。令牌不写偏好/备份。未管理的旧入口保留兼容，没有改音乐源文件策略。
- 真实策略回归覆盖偏好/延时任务跨在线→本地→在线失效、缺失活动期拒绝捕获、延迟准入、页面 dispose、等待期间许可异常及推荐单次许可获取。真实生产页 + WorkspaceApplication + 本机 Rust 插件的集成测试保留首页与搜索页，验证本地阶段目录通知不派发、旧许可结束不执行额外插件调用、重新在线恢复初始搜索以及输入保留。下载生产者使用测试替身，未声称完整下载/设备行为已验收。

验证：workspace_discovery_pages、workspace_page_requests、search_page、home_platform、home_landscape、home_discovery_dock、discovery_and_large_collection、workspace_plugin_calls 八个文件共 26 项通过。dart analyze lib test 无问题；Dart 经格式化，diff 检查通过。无 Rust 生产代码、导航路由或主题变更；没有重建 DLL，也没有新 Android/Apple 设备证明。

测试过程：首轮测试命令用了不存在的发现测试文件名，改用实际 discovery_and_large_collection；同一测试文件中关闭单例引擎后再次恢复原生策略不可行，将相关真实策略断言放入同一个生命周期。替换绑定 provider 后原 provider 的身份检查按设计拒绝，测试替身改为直接向同一策略申请原始许可，生产身份检查未放宽。真实页面首次测试混合 runAsync 与 FakeAsync 队列产生等待，确认指定测试进程后结束该任务；改为有界 pump 驱动每个工作区动作，最终完整回归通过。

下一步：为 CollectionPage 等详情与云库页面补齐跨阶段原始任务边界，再组合生产 WorkspaceShell、两侧页面树、分段模式切换与共享设置卡片。默认本地/记忆启动迁移、播放器命名空间、下载白名单及安卓源权限/外置卷/后台/重启实机验收仍未完成。

提交状态：本轮审阅既有切片 117 暂存路径和 diff 检查后再次按现有配置签名提交，1Password 返回 failed to fill whole buffer / failed to write commit object，命令退出 1，没有生成新提交。117 暂存边界保持，切片 125 及此前后续工作仍未提交；最新签名基线仍为 ea4218b。没有绕过签名、暂存用户未跟踪文档或推送。


## 切片 126：远程详情与在线音乐库的页面任务周期

状态：生产 CollectionPage 远程歌曲/艺术家专辑，以及 LibraryPage 数据读取/封面预热已接工作区生命周期，真实页面与本机插件/SQLite 回归通过。导入歌单同步服务的排队、数据库读取及提交原始代次仍待处理；正式双工作区入口尚未交付。继续 P0。

- 远程详情在恢复排序偏好之前捕获原始页面任务，并将同一个 Plugin token 传给后续详情加载。歌曲与艺术家专辑分页在原始许可等待后、结果采用前以及错误/loading 更新前检查周期和页面代次。停止时失效两条分页链、停止 loading 和筛选计时器；再次在线只恢复被打断或尚未开始的页，不重新获取已完成页。过滤文本、排序、已完成歌曲、专辑与滚动控制器保留。
- PluginDiscovery.collection/artistAlbums 支持原始许可输入。详情解析的 isolate 结束后仍由页面检查任务，旧结果不回灌。纯 localLoader 详情不绑定在线生命周期，既有本地库修订通知在本地模式照常重新读取，未申请插件许可；原文件读取策略未改。
- WorkspacePageRequests 增加 needsPlugin:false，只保留模式/epoch/释放边界，供本地数据库读取及呈现任务使用；不会为纯读取创建插件许可。LibraryPage 在开始数据库查询时捕获该边界，本地阶段不响应在线页标签刷新；返回在线重新读取当前数据库。旧读取结果不能更新保留树、详情容器或启动新代次的封面预热队列。
- 封面预热队列每个下一项复查原始页面周期；共享 warmCollectionCover 与详情封面字节/色调采用也检查请求开始时的 artworkCacheKey，防止旧请求完成后把旧字节当作新周期数据。原生封面请求准入仍走既有 Artwork 许可。同步完成/失败提示与页面后续刷新加入原始页面边界，但没有把同步服务的数据提交宣称为已隔离。
- 真实集成夹具使用 WorkspaceApplication、Rust 插件、SQLite 与生产远程详情/本地详情/音乐库。人为延迟原始许可，执行本地/在线往返；旧歌曲和专辑请求不产生额外脚本调用，新周期恢复所需页面。验证过滤保留，本地详情修订在本地照常更新、音乐库本地阶段不刷新在线数据、返回在线读取最新收藏，纯本地读取不申请 Plugin 许可。下载启动使用替身，不算下载/设备验收。
- 专辑分支的回归发现原 ListTile 与着色容器之间缺少 Material，点击背景/反馈可被遮盖。为专辑行增加自身透明 Material，没有改变列表布局或路由；实际异常不再出现，规定导航回归一并通过。

验证：workspace_collection_pages、collection_sort、collection_orientation_regression、collection_header_layout、discovery_and_large_collection、workspace_discovery_pages、workspace_page_requests、artwork_cache、artwork_palette、workspace_artwork_transport 与规定的 app_page_transitions、secondary_navigation、adaptive_detail_workspace_transition 十三个文件共 72 项通过。测试期间临时设置回环 NO_PROXY，完成后恢复环境。Dart 格式与 dart analyze lib test 通过，diff 检查通过。没有 Rust 生产代码变化或 DLL 重建，没有新增安卓/Apple 构建和设备证明。

测试过程：统计卡 value 的返回类型为可空，首次夹具编译调整为 String?；首轮实际专辑展示在 takeException 检查发现 Material 结构异常，修复生产行后完整回归通过，未忽略异常。追加封面周期检查与同步提示边界后再次运行完整上述回归，72 项通过。

下一步：导入歌单同步必须在数据库读取与排队之前持有原始许可，队列缓存不能合并旧/新周期；最终数据提交也应由 Rust 策略约束，不能只在 Dart 事务前检查一次。随后核对其他在线延时生产者，组合 WorkspaceShell/两侧正式页面树、分段模式切换与工作区设置卡片，再迁移默认本地和记忆启动。播放器命名空间、下载白名单、源权限/外置卷/后台/重启设备验收及 P1 仍为未完成范围。

### 签名恢复与提交归档

1Password 签名已恢复，原先失败记录保留为对应切片的历史过程，当前已无签名阻塞。已检查签名状态为 G 的提交：eec742e（原生插件生命周期）、3fb01fc（独立视频夹具）、199d1f1（原始插件操作许可，合并相关 118/119/121/124）、9928ad5（应用所有者）、2b31654（共享关于页解锁）、87664b4（保留工作区路由）。本提交归档同一页面任务周期功能的切片 125/126，包含首页/搜索/远程详情/音乐库读取及封面采用边界、对应回归和 P0 状态。

签名恢复后再次验证：原始许可插件筛选 25 项通过、1 项既有 smoke 忽略，LX 工作区原生 3 项通过，相关 Flutter 19 项通过；应用所有者 1 项通过；解锁与规定导航 45 项通过；工作区路由与规定导航 35 项通过。页面任务周期的 72 项完整回归以及 dart analyze lib test 通过。各组有重叠，不能把次数相加当作独立测试数，也不代表全库原生测试或设备验收完成。没有推送，用户未跟踪文档仍未暂存。


## 切片 127：导入歌单同步的原始许可与 Rust 提交边界

- WorkspaceApplication 接管 WorkspaceLibraryBinding 的 CloudLibrary 准入与代次提供者。开始同步时，在首次数据库读取和来源队列等待之前同时捕获原始 Plugin、CloudLibrary 许可；绑定被替换、模式往返或插件配置变化均使旧任务失效。失败接线保留外部所有者的绑定，正常关闭先撤销再清理自己的绑定。
- Native playlist_sync 会话保存原始策略与注册表 Arc 身份，只允许一次提交。源请求缓存仅在同一原始策略和插件上下文内合并；不同歌单共享同一来源时仍只调用一次提供者。旧周期同步不阻挡新周期任务，旧任务的完成清理不能移除新任务。会话和许可只保存在内存，不写入元数据或备份。
- 远程刷新改用 Rust SQLite 事务：只打开已有绝对路径的应用歌单 v5 数据库，不创建/迁移数据库。写锁等待（最多 5 秒）、当前行读取、Rust 差量规划和 SQL 暂存在策略锁之外；最终 COMMIT 在原始策略锁内再次核对注册表身份。撤销先于 COMMIT 时整笔回滚；COMMIT 先于切换则保留合法已提交数据，旧页面不得采用过期结果。当前来源列表变更、歌单删除、插件槽替换均拒绝写入。手工添加与 pin、行身份、原始 JSON 和无变化零写入语义保留。纯本地备份/追加导入仍使用已有本地事务，不启动远程刷新。
- 安卓音乐依然直接索引和播放源文件。本切片只变更歌单索引库，不复制音乐、不增加不可用来源的复制 fallback，不删除或重定向旧托管导入。

验证：Rust playlist_sync 6 项通过（缺失/错误/旧许可拒绝、真实 ABI 提交与 pin/行身份保留、SQL 暂存后撤销回滚、写锁等待期间模式往返、插件/来源变化拒绝、缓存上下文稳定性）；workspace 筛选 11 项通过。cargo build -p baka-ffi 成功，根 DLL 与构建 DLL SHA-256 匹配后执行真实 FFI 测试。同步/迁移/应用所有者四个 Flutter 文件 9 项通过；导入存储、排序/迁移、隔离编码、备份、菜单、插件绑定/派发、当前流和真实集合页面十一文件 38 项通过。Dart 格式、dart analyze lib test 与 diff 检查通过。测试临时排除回环代理并恢复环境。没有新增导航/主题变化，没有 Android/Apple 构建或设备证明，没有宣称全 Rust 库通过或修复旧 WebDAV 挂起。

测试夹具修正：同步写入计数使用数据库级触发器，以观察 Rust 独立连接，继续断言无变化零写入和单曲增量一次 INSERT；同步菜单改为有界等待真实异步失败提示，保留插件缺失提示断言。扩大验证还发现 v3 排序迁移夹具缺少真实旧曲目表并仍断言旧目标 v4，补齐后保持原排序断言，已独立签名提交为 1a430a0。

下一步：继续核对其他在线延时生产者；组合正式 WorkspaceShell 两侧页面树、复用原版样式的顶部分段切换与工作区设置卡片，再迁移默认本地和记忆启动。播放器命名空间、下载白名单、源权限/外置卷/后台/重启设备验收仍未完成。继续 P0，P1 未启动。本提交不推送。


## 切片 128：Android opt-in 的正式两侧页面组合与顶部分段切换

- main 的 Android 本地 opt-in 入口改挂 WorkspaceHome，使用已有 WorkspaceApplication/runtime 和同一个 PlayerService。本地继续使用 LocalStartupHome 四页与迷你播放器，在线使用原版 AppShell 首页/搜索/音乐库/设置、玻璃 dock 和播放器，不复制在线 UI。两侧交给已验证的 WorkspaceShell 独立 Navigator 与 RetainedTabView；在线服务完整启动后才首次创建 AppShell，往返保留页面树和输入/滚动/详情状态。外层复用 ThemeWallpaper，使解锁后顶栏也在同一壁纸体系内；两侧原有壁纸和透明基底不移除。
- WorkspaceModeControl 改成明确的本地音乐/在线音乐分段选择，使用在线集合页已有的 SegmentedButton，并从共享 Miuix 主题读取配色和文字。选中状态跟随可见工作区，启动过程中保持旧选中态；忙碌或运行时不可用时禁用选择，失败显示可重试提示；重复选择当前侧不改原生代次。保留取消、暂停并切换、只听完已安装当前曲的既有确认流程与 Rust 策略。顶栏最多宽 420，不在桌面铺满整行；48 像素触控高度、原生键盘焦点和单选读屏语义保留。
- 首页只在在线启动完成后读取已启动 DownloadService 的 tasksNotifier，不在本地/解锁时打开下载服务。队列/传输中的任务参与切换提示，已完成/失败项不计入；确认表单实时响应队列变化，切回本地或所有者失效后移除监听，卸载时清理监听和计数。UI 计数不替代原生下载撤销。

验证：workspace_home、workspace_mode_control、workspace_shell、local_workspace_shell、app_startup_logo、workspace_application 与规定的 app_page_transitions、secondary_navigation、adaptive_detail_workspace_transition 九个文件共 57 项通过。首页容器使用实际 WorkspaceHome/runtime/原生策略、替身下载步骤与页面 State 夹具，验证锁定/解锁均不启动在线、等待启动时不创建在线页、不读取下载所有者、成功后惰性创建、失败回退本地、页面只初始化一次、输入保留、实时下载提示及监听释放；不能据此宣称真实 Android 生产页或下载实机验收完成。分段控件原有取消/当前曲/失败回归保留，增加键盘 Tab/Enter 和读屏选择状态检查，200% 字体的明暗/横竖可达性通过。导航守卫保持帧零/中间 push-pop、嵌套路由及手势取消/完成的既有覆盖；设备证据分开。Dart 格式、dart analyze lib test、diff 检查通过，无 Rust/DLL 改动，无新增 Android/Apple 构建或设备证明。

测试过程：Material 按钮 shape 需要 OutlinedBorder，MiuixSquircleBorder 不满足类型约束，改为主题内圆角边框后编译通过。原生测试夹具同步 call 包装为 async 以匹配服务 API。首页夹具最初把 builder 重建误当页面创建，改为 State.initState 统计，仍要求两侧只初始化一次。新增语义句柄需在测试主体检查结束前释放，改为 try/finally 后整组通过。

范围与下一步：BAKA_LOCAL_STARTUP 仍是 opt-in，默认入口尚未迁移，本地入口仍限 Android。共享工作区设置卡片与记忆启动实际接线、播放器状态命名空间、下载白名单、其他延时生产者核对及真实源权限/外置卷/后台/重启验收仍待完成；安卓只使用原始音乐源文件，未增加复制。继续 P0，P1 未启动。

提交状态：已检查本切片八个暂存路径及 diff，未包含用户未跟踪文档或产物。签名进程在观察期间仍存活，持续轮询同一执行句柄后终止并返回 1Password: failed to fill whole buffer / failed to write commit object；未生成本切片提交，HEAD 仍为 589c4bc。本切片保留在工作区与暂存区，没有绕过签名、推送或把整个功能标记完成。签名恢复后使用同一原子边界提交。


## 切片 129：共享工作区设置与不丢失记忆的本地停驻启动

- 两侧设置页都接入同一个 WorkspacePreferences/BakaCard，模式选择与记忆启动开关都在卡片内，复用共享 Miuix 标题、间距、分隔线和模式确认控件。WorkspaceControlsScope 只传递应用运行时、播放器与下载计数，不打开任何服务；未解锁或非托管旧入口不显示工作区卡片。启动偏好只在持久化及 Rust 提交成功后改变显示值；保存前失败保留旧值、提示并允许重试；运行时不可用时控件禁用。修改偏好不立即切换或启动在线服务。翻译更新 en/zh_Hant 源 JSON 并重新生成 catalog。
- 修正 main 原先 restore → switch(local) 会覆盖 lastMode 的问题。Rust 增加 restoreLocalDeferred 与快照 startupTarget：初始化期间 activeMode 固定本地、网络能力关闭，同时保留经过验证的设备 startupMode/lastMode。设备持久化确认仍需 activateRestored；确认本地启动也不直接放行在线能力。WorkspaceService.localBootstrap 使用该协议，并发 open 只创建同一所有者，拒绝更换启动策略。旧 restoreDeferred 行为保留；缺失/损坏/不合法偏好仍回到纯本地。
- main 在应用绑定、单一播放器本地状态恢复完成后调用 WorkspaceApplication.activateStartup，再按 Rust 的启动目标进入工作区。记忆在线失败只有在所有者仍可用、原生确认本地/断网且清理完成时回退本地，保留运行时错误供模式控件显示通用可重试提示；清理失败或不确定状态仍向 bootstrap 抛错，不假装本地成功。失败回退记录实际停留本地，下次不反复自动尝试在线；startupMode 偏好仍保留。
- WORKSPACE_HELP 记录开发入口里的切换、启动偏好、回退和保存失败行为；Android 默认发布入口仍未迁移，不能把 opt-in 的记忆启动接线当作所有升级/旧队列/备份/深链迁移完成。没有音乐文件 I/O 或复制兜底变化。

验证：baka-core workspace 24 项通过（新增本地停驻/原始目标、缺失损坏偏好、旧协议兼容测试），baka-ffi workspace 11 项、playlist_sync 6 项通过。cargo build -p baka-ffi 成功，复制根 DLL 后 SHA-256 匹配。workspace_local_bootstrap、workspace_preferences、workspace_application_bootstrap、workspace_startup_fallback、workspace_startup_cleanup_failure、workspace_runtime、workspace_service、workspace_startup_admission、workspace_application、workspace_home、workspace_mode_control、workspace_shell、local_workspace_shell、app_startup_logo、规定导航三文件、localization、settings_keyboard_layout 共十九个 Flutter 文件 125 项通过。新增真实应用所有者的成功启动、回退/重试及拒绝清理失败；共享设置卡片实际点击、持久化等待、失败重试、旧值保留、下载确认取消，以及 200% 字体窄竖/窄横布局；启动准入用真实回环 HTTP，持久确认前零请求、原始许可确认后一次请求。各筛选只代表其范围，不是全部原生库通过。Dart 格式、dart analyze lib test 与 diff 检查通过；回环测试临时 NO_PROXY 并恢复。没有 Android/Apple 构建或设备证据。

测试过程：首次设置夹具错误预期持久化前失败会 fault，读回既有事务确认写失败不改变状态后改为验证旧值/可重试，无生产事务弱化。旧启动 HTTP 夹具在 ensureCore 后无许可导入插件，已不符合原始许可协议；现在先验证 core 拒绝导入，再用仅带待初始化来源的独立 ABI 引擎经过相同 snapshot 准入边界，工作线程持原始 Plugin token 发真实请求。测试辅助 invokeAt 只存在于测试代码，没有给生产增加绕过入口。Isolate.run 嵌套闭包会捕获服务器，提取独立参数作用域；JS 回环 fixture 限定 2 秒 HTTP 超时，等待工作线程完成后释放引擎。大字体确认层需要滚动到取消，夹具使用 ensureVisible 后真实点击，没有关闭命中告警。回退夹具对原生拒绝的异常类型改为精确 RustBridgeException/network_disabled 断言。

提交状态：本轮检查切片 128 八个暂存路径后重试同一原子提交，Git/1Password 最终仍返回 failed to fill whole buffer / failed to write commit object，未生成提交，HEAD 保持 589c4bc。128 暂存边界保留；129 完整功能、相关测试和文档留在工作区，未混入 128 暂存区，没有绕过签名或推送。用户未跟踪文档、DLL/构建/测试产物不进入提交。

下一步：优先实现播放器两侧队列/状态命名空间与跨工作区恢复，核对下载任务白名单和其他延时生产者，再完成 Android 默认本地入口和升级/旧队列/备份/深链迁移及源权限/外置卷/后台/重启设备验收。继续 P0，P1 未启动，完整目标保持未完成。



签名恢复（2026-10-03）：切片 128 已按原子边界签名提交为 04993ad，包含对应当前流测试的明确分段点击修正。上述签名失败为当时的历史记录；本提交仅包含切片 129 的共享设置与本地停驻启动、相关测试和文档，没有音乐复制或设备验收声明。最终后续组合回归 34 文件 216 项通过，dart analyze lib test 无问题；后续队列变更仍单独提交，未推送。

## 切片 130：Rust 双侧队列草稿与按来源保存

历史边界：本节当时的「启动只采用本地草稿／从曲首等待播放」已由下方 2026-10-11 的启动队列与进度修复替代。双侧独立存储、静默恢复及工作区页面切换不采用另一侧队列的规则仍保留。

- 修正托管入口只向本地键保存播放器状态的问题。Rust 的 workspace_queues 管理本地/在线两份草稿及单一实际队列所有者；原在线 player.state.v1 与本地 player.local.state.v1 各自保留。启动只采用本地草稿，读取旧在线草稿不调用插件、加载音源或自动播放。普通歌曲冷启动仍从曲首等待用户播放。损坏结构或不合法本地身份不触发复制、同名重定向或覆盖旧档，直到用户明确编辑该侧。
- 页面切换不调用队列采用动作。明确点歌/替换列表才选择目标来源草稿；Rust selectTrack 按 platform 与原始 JSON id 精确查找，数值 1 与字符串 "1" 不合并。播放另一侧前保存原侧队列和进度；恢复空草稿不清空当前队列。编辑另一侧草稿不安装音源或替换实际会话，清空当前侧也不清空另一侧。旧在线队列内已有本地曲目仍可读取和播放，不静默迁移其命名空间。
- FFI 的队列操作通过 WorkspaceTransport.local_effect 与策略变更共用锁；原生检查实际选中曲目的来源，在本地模式拒绝远程 play/repeat/seekStart，并在变更队列前返回错误。此同步检查不取得网络许可；后续解析/安装仍经过原有播放许可和会话代际。原非托管队列协议保留兼容。
- Rust workspacePersist 在异步工作开始前捕获目标键及序列化内容；Flutter 只写入返回的允许键。保存队列仍串行，失败不影响音频，脏草稿保留以便后续重试；两个偏好键是分别保存，不宣称跨键平台事务。PlayerService 的 workspaceQueues 只在 Android opt-in 托管入口开启，公开显式恢复草稿与读取草稿接口；旧入口、定制持久化键和其他平台不自动迁移。没有新增音乐文件 I/O、应用目录导入副本或不可用来源的复制兜底。

验证（2026-10-03）：cargo test -p baka-ffi workspace_queues 七项通过；baka-ffi workspace 筛选 17 项、playback 筛选 28 项通过（其中 workspace 筛选先覆盖六项队列测试，后独立补验清空/失败重试）；baka-plugin-host workspace 单元筛选 12 项通过。cargo build -p baka-ffi 成功，根 DLL 复制后 SHA-256 匹配再运行 Flutter。新增 workspace_queue_drafts 的真实桥接/播放器保存集成与 playback_state_persistence 的延时写入捕获测试；原队列、恢复、加载、质量、设置、当前流、队列面板，以及切片 129 十九文件和规定导航三文件，共 29 个 Flutter 文件的 176 项最终通过。首轮扩展命令为 175 通过/1 失败；唯一失败为旧当前流测试点击整个分段控件中央，改成明确点击本地段后，该文件单项回环 HTTP 回归通过，最终重新运行完整 29 文件命令，176 项全部通过。没有放宽当前流准入或删掉验证。Dart 格式与 dart analyze lib test、diff 检查通过。筛选结果不是完整原生库测试，也没有 Android/Apple 构建或设备证明。

提交状态：再次检查原切片 128 八个暂存路径并尝试签名提交，1Password 返回 failed to fill whole buffer，Git 返回 failed to write commit object，HEAD 仍为 589c4bc；未绕过签名、未推送。128 原暂存边界保持，当前流测试的分段点击修正暂留工作区，签名恢复后应与 128 一起提交；129 与 130 留在工作区，需按各自功能拆分提交。已在忽略的验证目录保留 129 文档/main 的内容边界，避免后来把 130 混入其提交。用户未跟踪文档和构建产物均未暂存。

下一步：补齐共享队列面板的两侧草稿查看、明确采用及跨侧插入反馈，复用原版面板组件；公开接口/主机测试不等于这部分 UI 已交付。再核对下载任务白名单与其他延时生产者，完成 Android 默认入口、新装/升级/旧队列/备份/深链迁移及源权限、外置卷、后台、重启的设备验收。继续 P0，P1 未启动，完整目标未完成。


队列提交恢复（2026-10-03）：切片 128 已签名提交 04993ad，切片 129 已签名提交 bdbbf57。上述签名错误为历史记录；本提交按切片 130 边界保存 Rust 队列管理器、来源命名空间与对应测试，不包含随后新增的共享草稿面板 UI。未推送；P0 与设备验收仍未完成。

## 切片 131：共享队列面板的两侧草稿与明确采用（主机验证完成）

- 复用 PlayerQueuePage/PlayerQueueRoute、BakaCard、TrackArtwork、现有曲目行、SliverReorderableList、QueueSwipeTile、定位器、清空弹层和模态焦点/返回路线。托管入口在同一面板卡片里增加本地/在线队列分段；未解锁时不显示在线草稿、标签或歌曲。切换分段仅查看，标明当前队列或已保留的队列；空草稿仍保留选择卡片。采用通过独立“播放这份队列”或明确点击草稿行，远程播放未放行时禁用并说明需切到在线工作区。此面板不自行切换模式、初始化生产者或取得网络许可。
- Rust 支持按目标草稿移除、排序和清空，编辑非当前草稿永不采用实际队列、安装音源或停止当前播放。明确行采用可选择原索引并从曲首开始；播放/移除/排序携带原 platform/id，过期或无效选择在修改前拒绝，不把索引夹到另一首。原始在线命名空间及本地 assetId 保留。原生插入回执说明目标侧及是否草稿，音乐库和共享歌曲菜单使用同一反馈文本；不再把跨侧草稿插入说成已改变当前播放。
- 查看和连续整理不等待磁盘保存；播放准备独立标记忙碌，仍可查看另一侧。播放失败显示通用可重试提示且保留两侧内容。缓存同一队列版本的只读草稿快照，避免忙碌/错误 UI 重建时重复取数据或替换行 State；队列通知会失效缓存。非当前草稿用书签标记保留的选择，不冒充当前出声，随机/循环控件只用于实际队列。本地模式仅显示本地身份的安全文件封面，远程封面及歌曲菜单继续受策略和本地入口限制。
- 保留本地模式“只听完当前曲”的现有音源租约：共享队列当前行可暂停/继续，其他远程行仍禁用；回环 HTTP 的真实面板点击确认继续后安装次数不变，结束后租约撤销、旧音源返回 403，未重新进入插件解析。
- 修正错误类型的设备偏好可能在 Native restore 前抛错而使托管面板没有初始化状态的问题：UI 偏好安全取默认值，队列原值交给 Rust 判断无效并保留旧档，直到用户明确编辑。测试覆盖 bool/数值队列键、错误启动/点歌/音质类型，初始化静默且空面板可用。Flutter 仍只渲染/转发，不实现来源分类、队列排序或身份修复。没有新增音乐文件复制或不可用来源复制回退；封面读取仍使用既有有界缓存。

验证（2026-10-03）：Rust workspace_queues 11 项通过，cargo build -p baka-ffi 成功，复制根 DLL 后 SHA-256 匹配。新 workspace_queue_panel 四个真实 UI/桥接测试通过，包含未解锁隐藏、只查看零音源安装、关闭网络能力时整理/滑动移除/清空草稿仍继续本地音频、明确行采用及按钮采用、故障提示/重试、错误类型存档保留，以及简中/英文/繁中 200% 字体窄竖与简中窄横；可选主机雅黑/MaterialIcons 字体的实际明暗截图已生成并人工查看，属于主机渲染证据，不是 Android/Apple 字体或设备证明。先前首轮面板验证暴露整理被保存等待阻挡，已解除，旧 queue_panel 拖动/边缘滚动/滑动和确认回归恢复；播放准备期间查看草稿也保持可用。最终 34 个 Flutter 文件共 216 项通过，包含规定导航三文件、旧队列手势/侧栏/弹层、当前音源继续与撤销、共享草稿、恢复/质量/设置、启动准入及英文/繁中大字体音乐库；dart analyze lib test 无问题，Dart 格式和 git diff --check 通过。当前流新增面板点击的首轮等待缺少 Flutter 帧导致超时，补 pump 后原完整断言通过，未关闭命中检查或弱化来源许可。verify-change 工具输出仅作辅助（未覆盖 Dart、计数有限），实际依据人工差异复核、Dart 分析与 Rust/Flutter 测试。

后续：继续核对下载任务白名单、延时生产者、Android 默认入口和新安装/升级/旧队列/备份/深链迁移，补源权限、外置卷、后台和重启设备验收。P0 继续，P1 未启动。


提交恢复：切片 128、129、130 已分别签名提交为 04993ad、bdbbf57、d033671。此前失败记录保留历史；本提交只包含切片 131 面板与所需 Rust 目标草稿操作、回执、测试、翻译和说明。用户未跟踪文档及忽略的 DLL、缓存、截图、验证产物不进入提交；未推送。


## 切片 132：实际下载服务初始化撤销时的所有者交接（2026-10-03）

- DownloadService.open 在记录恢复完成后、工作区激活前，把同一个实例交给启动步骤并保留为全局下载所有者。workspaceDownloadsStep 不再仅在 open 全部成功后取得实例；后续原始许可检查失败时，WorkspaceRuntime 的回滚仍能 suspendWorkspace、等待已拥有工作及保存队列。没有创建替代运行器、重新取得旧任务许可或修改 Rust 工作区决策。
- 并发 open 优先等待正在进行的初始化，不因实例已交接就把原启动当作成功。失败后普通旧入口可以读取保留的下载记录，但不重新启动托管任务；下一次明确进入在线由新 WorkspaceDownloadSession 激活原实例。测试同时验证原任务 ID、队列记录及文件结果保留。
- 新 workspace_download_startup 使用生产 workspaceDownloadsStep、实际 DownloadService、真实 Rust C ABI 与回环 HTTP：在原始激活检查等待时，由第二原生客户端提交本地切换，旧请求为零，失败清理后的记录为 queued；并发调用等待相同失败；重新进入在线完成同一任务，解析一次、请求一次、文件字节一致。原代码运行同一测试复现 DownloadService.open() not called，修复后通过。验证目录留 before-fix/startup/regression 日志，属于忽略的主机产物。
- 原生 DLL SHA-256 与构建输出匹配。17 个 Flutter 文件共 85 项通过：新启动测试、workspace_audio_download、workspace_mv_download、download_workspace_boundaries、download_service、download_integrity、download_postprocess、download_quality_policy、quality_download_ffi、mv_download、workspace_application、workspace_application_bootstrap、workspace_runtime、workspace_current_stream、library_workspace、secondary_navigation、playback_settings。Dart 格式、dart analyze lib test（无问题）和 git diff --check 通过；静态提示修正后的新测试再次通过。本轮未改 Rust、导航或主题，不重复声明完整原生库/设备验收。不会复制已有本地音乐源或增加来源不可用时的复制回退。

生产者入口核对（代码状态，不等同于全请求路径已验收）：

| 生产者 | 启动/请求入口与停止边界 | 当前证据与未完成项 |
|---|---|---|
| 插件注册及恢复 | WorkspaceApplication.attach → WorkspacePluginBinding.runtimeStep；Rust 策略撤销停止运行时，stop 读原生 startupProfile 确認 stopped | 原始 Plugin 许可已接线，本轮应用生命周期回归通过；URL 导入/备份重新下载另见下一行 |
| 插件 URL 导入/备份恢复 | RustBridge.reloadPluginsFromUrls → _downloadPlugin；PluginsPage 和 SettingsPage 使用此入口 | 已确认 _downloadPlugin 直接创建 Dart HttpClient，缺少工作区原始任务准入及撤销；待优先修复，不能宣称插件全部网络路径已隔离 |
| LX 更新轮询 | workspaceLxUpdatesStep → startLxUpdates 原始 Update 许可；stopLxUpdates 取消计时器、清理待处理事件并递增代际 | 生产接线已有，Native transport 必须仍拒绝旧请求；本轮没有单独复跑完整 LX 网络测试 |
| 音频解析/流与预取 | WorkspacePlaybackBinding、PlayerService 与 Rust playback；切换时撤销原始请求、暂停远程或保留已安装的当前链 | 当前音源回环 HTTP 回归通过；锁屏/后台/焦点与外置卷仍需设备证明 |
| 远程封面与在线歌词 | ArtworkWorkspaceBinding → __artworkFetch；RustBridge.getLyric 捕获原始插件许可并在返回时复查 | 已有接线和既往主机测试；本轮没有独立新增设备证据，全部调用来源还需核对 |
| 导入歌单同步 | PlaylistSyncFetcher 排队前捕获 Plugin/CloudLibrary 许可；Rust 歌单事务 COMMIT 闸门 | 切片 127 的同步原子性及主机证明保留，本轮不把其当作全云扫描验收 |
| 音频/MV 下载 | workspaceDownloadsStep → WorkspaceDownloadSession → DownloadService；原始 session 失效取消、保存断点、等待任务退出；MV 另受原生 job 闸门 | 传输/解析/封面、重入和本次初始化撤销主机通过；目前本地模式暂停全部下载，“继续明确下载任务”白名单尚未实现 |

提交进度：切片 131 共享面板已签名提交 7cfea5e；切片 132 只涉及下载实例交接、对应回归及本记录。下一步优先修复已确认的插件 URL 网络闸门缺口，再推进下载白名单、默认入口迁移和设备验收。P0 未完成，P1 未启动。


## 切片 133：插件 URL / 订阅源下载沿用原始 Rust 许可（2026-10-03）

切片 132 已签名提交 05b53fd。其生产者清单确认插件 URL 导入及备份重新下载仍由 Dart HttpClient 直接发起；本切片关闭这条已确认的网络闸门缺口。

- Rust 新增保留入口 `__pluginSourceFetch`：托管引擎必须提交原始 Plugin 许可，准入、重定向与结果发布受同一代际约束，工作区撤销会中止在途传输。仅旧非托管引擎保留无许可兼容；不能给旧任务重新获取许可。
- HTTP(S) 源禁止 URL 用户名/密码，响应头及流式正文均限 5 MiB，使用严格 UTF-8，拒绝空文本、失败状态和非法重定向，并限制超时与重定向次数。下载入口只返回文本，脚本注册继续使用现有原生事务路径。
- Flutter 批次入口先捕获一次许可，根源、相对订阅子项、后续脚本注册均沿用该许可。返回本地或重新进入在线后，旧批次不能继续子项、注册或更新持久插件记录。订阅形状解析与第三方适配保持现有契约，不宣称整个导入流程迁移完成。
- 更新两个实际网络回归夹具，接入生产 WorkspacePluginBinding；旧请求允许在取消或受保护发布阶段拒绝，只接受明确的 cancelled/expired 错误，仍验证无新增 HTTP 与新周期恢复。

验证：`cargo test -p baka-ffi plugin_source_request` 3 项、`cargo test -p baka-ffi plugin_call` 3 项通过；`cargo build -p baka-ffi` 成功，复制 DLL 后 SHA256 与构建结果一致。21 个 Flutter 文件合计 48 项通过，覆盖真实 FFI 的本地/仅解锁零请求、缺失和过期许可、相对订阅、重定向、正文限制、无效文本、在途取消、旧注册拒绝、新周期及备份/插件 UI 兼容。日志位于忽略目录 `artifacts/local-ui-redesign/slice133-*`。

安全与变更审查：使用 verify-change、verify-security 辅助脚本；通用目录扫描不支持 Dart/Rust 扩展，因此其零扫描结果不作为安全证明。对 4 个实现/测试文件的通用敏感信息规则检查无发现，许可边界由人工差异审查及真实 native/回环传输测试验证。DESIGN.md 明示威胁模型：关闭旧任务与本地模式的许可绕过，不证明插件文本可信，不宣称通用 SSRF 防护；显式用户 HTTP / 私有自托管地址继续支持。

状态：本提交仅完成上述已确认路径；其余生产者调用来源、明确下载任务白名单、Android 默认入口迁移、升级/恢复/深链与设备离线验收仍待完成。Android 始终直接索引和播放原始源文件，未新增音乐副本或不可用时的复制回退。P0 未完成，P1 未启动。


## 切片 134：Rust 下载任务级白名单与传输租约

切片 133 插件源下载闸门已签名提交 f90ad03。本切片推进 DESIGN.md 的“继续当前任务”下载部分，完成原生策略与传输层能力；它尚未接入实际 DownloadService、任务解析/后处理和单次切换决策界面，不把基础能力当作用户功能完成。

- 新增 CurrentDownload 原生描述符，以原始 Download 许可、请求链、任务 ID 与代际识别任务。continueTasks 一次原子选择可同时保留播放链与下载链；快照只提供任务身份与代际，设备偏好/备份不持久化描述符或许可。
- WorkspaceTransport.admit_download_task 在线时创建任务所有者，current_download 从准入记录导出身份；普通 Download 请求不能伪装任务。选择前及 commit 时验证原生所有者仍在、原始链仍有效，禁止改名、改代际、外来/过期/失去所有者的描述符。最多 128 项，禁止同任务或同链重复。
- 所选任务仅可在同一链下读取、重试和受保护发布；通用 permit/check 仍在本地拒绝，不能创建新任务或打开其他能力。未选下载、插件请求及普通下载请求继续取消。任务完成/取消按 ID + 代际释放，旧代际释放不会影响重入后的同名任务；暂停、在线重入、锁定及故障清空白名单。
- 计数器耗尽时释放播放或下载均故障关闭，清空混合租约。平台 ABI 拒绝原始 continueTasks，与既有 continueStream 原生安装确认边界一致；后续需由真实原生下载所有者与已安装播放所有者选择任务，再开放确认入口。

验证：baka-core workspace 29 项、baka-plugin-host workspace_transport 17 项、baka-ffi workspace 23 项通过（合计 69 项）。真实 loopback HTTP 测试验证所选正文在本地完成、未选正文取消；覆盖普通许可仍拒绝、子请求继承身份、prepare 后失去所有者、伪造/重复/外来/过期任务、旧代际释放及混合播放/下载租约。18 个 Flutter 文件、81 项回归通过，覆盖现有播放保留、工作区切换与下载/插件/封面生命周期。Rust 构建成功，测试前复制 DLL 并校验 SHA256 一致。

一次 FFI 广域回归的既有 MV loopback 探测受环境代理影响返回 unknown；设置仅对当前命令生效的 NO_PROXY=127.0.0.1,localhost 后原命令通过，未改变生产请求或测试断言。日志在忽略目录 artifacts/local-ui-redesign/slice134-*。本轮没有改变导航或主题，没有新增设备证明。

审查：使用 verify-change 与 verify-security 技能辅助，通用 Rust 敏感信息规则检查 6 个实现/测试文件无发现；脚本不具备 Rust 任务准入语义分析，不能据此宣称边界安全。人工核对准入/选择/后续/发布/释放与故障路径，并在 DESIGN.md 记录威胁模型、原生所有者边界及未接线范围。改动不涉及音乐文件复制，Android 原始源文件策略保持。

下一步：把持久下载任务及其代际绑定原生所有者，覆盖插件解析、传输重试、封面/歌词后处理和本地写入的完整任务链；停止未选任务而保留已选任务；接入一次切换决策和非纯离线来源提示。完成后再验证 DownloadService 实际传输、应用重入及设备行为。P0 未完成，P1 未启动。


## 切片 135：生产下载 runner 绑定原生任务所有者

切片 134 已签名提交 dec83ee。本切片将真实 DownloadService 的运行任务和代际接入 Rust 引擎所有者，而非只保存服务级 Download 许可；“继续下载”完整生产决策仍待后续接线。

- __workspaceDownloadTask 严格版本化 start/check/release 协议，不接受 URL、文件路径或多余字段。start 使用原始 Download 许可准入原生任务根，保存任务 ID 和规范十进制代际，生成引擎会话范围的单调租约。重复任务、外来/旧许可、128 所有者上限及计数器耗尽均拒绝。
- 实际 runner 在目录访问/解析前建立原生所有权，解析、传输和后处理的既有检查点校验这一原始任务根。检查不重新获取一般许可。finally 释放任务根，释放完成前保留 running 槽，重试不会与旧任务所有者并行。同一个取消 token 只绑定当前运行代际，租约不写入任务数据库或备份。
- 失效所有者在新 start 前清理；旧租约 check 返回 false，迟到/重复 release 不影响新租约。同名任务在线重入后使用新代际和原始新许可，旧结果不能复活。纯旧非托管 runner 保持兼容。

验证：baka-ffi workspace 27 项通过（包含 4 项所有者协议/生命周期/容量测试）；9 个工作区 Flutter 文件 15 项及 8 个普通下载兼容文件 63 项通过，合计 17 文件 78 项。真实生产下载回归在解析等待、正文传输、封面后处理三阶段尝试同 ID 再准入均被 native task_active 拒绝，之后切本地暂停并按原路径恢复，证明实际 runner 持有原生根。新 C ABI 回归覆盖缺失许可、重复代际、未知租约、在线重入、旧许可和迟到释放。dart analyze lib test 无问题，Rust 构建成功，DLL 复制后 SHA256 一致。日志在忽略目录 artifacts/local-ui-redesign/slice135-*。

边界审查：按 verify-change / verify-security 辅助脚本及人工差异检查核对持有根、每个检查点和退出释放。通用脚本不支持 Rust/Dart 的请求语义，不能将无敏感信息规则命中当作完整安全证明；DESIGN.md 明示所有权与实际网络派发的区别。现有 Dart HTTP、MV 与插件/后处理的独立 native 请求尚未由同一任务链派发，租约检查并不证明这些 I/O 和最终发布已与切换原子化。没有开放原始 continueTasks ABI 或新的 UI 继续按钮；切本地仍暂停下载。

范围：不改变音乐来源与导入策略，Android 仍直接读取原始音乐文件；旧非托管后台下载主机兼容测试通过，不代表新增 iOS 平台能力或设备证明。下一步将解析/传输/后处理的真实原生子请求绑定所选任务链，接入所选任务保留、一次决策与来源标识，然后验证全生产生命周期。P0 未完成，P1 未启动。


## 切片 136：原生 MV 请求沿用下载任务链（2026-10-04）

切片 135 已签名提交 27d4728。本切片完成已有源 MV 的原生传输接线，不把其作为全部下载白名单已完成。

- 实际 DownloadService 的 MV runner 把原生租约传入 downloadVideoFile 和 __mvDownload。Rust Owner 确认租约仍在、原始任务仍有效，并对每个代际只允许一次 MV job；非法/未知/过期租约拒绝，不能回退到一般 Download 准入。重试走新代际和新租约。旧非托管/直接 API 的普通准入保持兼容。
- 原生 MV job 用任务根的 admit_followup 获取同一请求链和原始许可，不重抓当前工作区许可。现有直接文件、重定向、HLS 清单/密钥/片段、备用源、音视频合并及无覆盖文件发布全部沿用这个 job guard；不把视频数据带回 Flutter。
- 父子请求共享终止标记。任务释放先终止并取消同链子请求，再清理白名单；仍在线也不能继续孤儿传输、重试或发布。释放若导致策略故障，则取消全部受影响请求。策略锁内已完成发布的结果保持有效，不覆盖既有用户文件。

验证：native MV 11 项、workspace_transport 17 项、FFI workspace 27 项通过（合计 55 项）；11 个 Flutter 文件 26 项通过；dart analyze lib test 无问题。Rust 构建成功，测试前复制 DLL 并核对 SHA256 一致。真实 native HTTP 回归验证所选任务在本地完成直接文件、重定向及 HLS 子请求，一般 Download 准入仍拒绝；在线/本地释放均取消正文、不派发备用源、不产生最终文件。真实 C ABI/Flutter 回归验证单次派发、未知/旧租约拒绝和在线释放取消，并保留既有播放、插件、封面和普通 MV 兼容检查。日志在忽略目录 artifacts/local-ui-redesign/slice136-*。

回归夹具：裸 TCP 回环服务器在 Windows 出现明确的 ConnectionReset / 10054，简单 FIN 处理不足以稳定旧 HLS、备用源与正文夹具。改为现有 Axum 测试服务器，保留/强化 Referer、字节范围、AES 输出、精确请求计数和正文保留/取消断言；plugin-host 仅新增 Axum dev-dependency，复用已有锁定版本，无新增生产依赖。临时错误诊断已移除。没有放宽原生策略或将失败结果改为成功。

审查：verify-change / verify-security 辅助脚本结合人工准入、锁顺序、终止标记、任务独占、重定向/子请求及文件发布审查。通用 Rust/Dart 敏感信息规则无命中不能代替功能性安全证明；边界和未接线部分已同步 DESIGN.md。Android 本地音乐仍直接读取原始源，无新音乐复制或复制回退；没有新 UI、导航/主题变化或设备证明。

下一步：音频 HTTP 原生任务传输、插件解析与封面/歌词后处理子请求接线；再实现实际服务的所选任务保留、一次决策、来源标识和完整任务状态提交验证。目前切本地仍暂停下载，raw continueTasks 仍不可由 Flutter 提交，P0 未完成、P1 未启动。


## 切片 137：实际音频 runner 原生任务传输（2026-10-04）

切片 136 已签名提交 631fa9a。本切片继续 P0，将受工作区管理的实际 DownloadService 音频传输接入原生任务链，保留旧非托管和后台下载兼容路径；不开放继续任务产品决策。

- 新 __audioDownload 只允许持有原始任务根的租约启动，没有普通 Download 准入回退。音频与 MV 共用每租约一次传输限制，poll/cancel 也核对该 job 的原始租约；非法/未知/重复派发拒绝。Flutter 只传源与路径、轮询进度/结果，不接收音频字节。
- Rust 手动处理重定向并移除跨 origin 凭据；请求、正文等待和发布复用任务 followup guard，在线释放与切本地均能终止原始链。创建/截断与每块正文写入受原许可闸门保护，旧代际不能在释放后继续写入同路径。
- 原生稳定断点名沿用 Dart UTF-16 codeUnits 哈希，旧断点无需迁移。206 校验范围起点/长度/总量；200 重写。响应媒体类型、长度和历史魔数/扩展名家族规则已迁入 Rust；拒绝超过 Dart/FFI 有符号整数上限的头长度，不把溢出数字带回 UI。临时网络失败/取消保留断点；完整性错误仅允许有效原任务清理其断点。
- 最终文件在策略锁内无覆盖发布并同时记录 native job 结果；迟到取消不删除已发布结果。Flutter 先提交 transferComplete 检查点再处理暂停，后续恢复可直接后处理。

验证：选定原生回归共 40 项通过（音频 2、workspace 27、MV 11）；15 个 Flutter 文件 61 项通过，dart analyze lib test 无问题。最终 Rust 构建成功且无生产编译警告，测试前复制 DLL 并核对 SHA256 一致。真实原生 HTTP 验证本地内部选中链续传、重定向和无覆盖发布；真实音频 ABI 验证未知/重复租约拒绝、跨 origin 凭据移除、在线仅释放根即可取消正文并保留 500 字节断点、200 忽略 Range 时重写、格式纠正与坏媒体拒绝。实际生产 runner 在解析/正文/后处理三个阶段暂停并重入，其中正文按 bytes=500- 续传，后处理使用 transferComplete 检查点，不重复下载。普通下载、质量、歌词、元数据和 MV 兼容回归通过。日志在忽略目录 artifacts/local-ui-redesign/slice137-*。

回归夹具：旧 MV 取消 fixture 没有明确声明停住响应的媒体类型，服务端 flush 也不证明原生收到正文。夹具显式声明 MP4/TS、禁用输出缓冲；直接下载等原生收到正文，HLS 按分段完成进度语义等待第一分段请求。保留精确请求序列、无备用请求和无最终文件断言，没有放宽生产验证。

审查：采用 verify-module / verify-change / verify-security 辅助检查与人工锁序、准入、重定向、代际写入/清理及发布审查。新模块文档位于 rust/crates/baka-ffi/src/audio_download；模块扫描识别到文档，但其命名规则不识别 tests.rs，测试存在与运行证据需人工补充。通用 Rust/Dart 敏感信息扫描只作辅助，不代表完整语义安全证明。

范围：这是远程下载的原生传输迁移，不新增 Android 本地源音乐复制、托管导入或失联复制回退，也不删除/改指旧托管资产；无 UI、导航/主题变更，无新增 iOS 平台能力或设备证明。插件源解析、封面/歌词后处理、完整任务完成状态、一次决策/来源提示、默认入口与设备权限/卷恢复验收仍待完成。当前产品切本地仍暂停下载，raw continueTasks 仍封闭。P0 未完成、P1 未启动。


## 产品收尾重排与扫描表达（2026-10-04）

用户要求将复盘记入文档并重新规划、开始开发。本提交将产品交付纪律写入 AGENTS.md，新建 PRODUCT_DELIVERY_PLAN.md，重排 P0_STATUS.md 并从 DESIGN.md 链接；明确近期下载/隔离微调的优先级失衡、组件复用与整体体验的区别、Halcyon 源码参考与实际观察的区别。后续按完整用户流程/UI、必要生产接线、默认入口迁移、Android 设备验收推进，不扩充 P0 或用切片数量表示进度。

第一项产品改动：扫描面板统一准备/暂停/取消/错误状态和取消按钮；统计为“已加入曲库”，不冒充逐首可播放验证，移除常驻候选文件免责声明。取消保留记录与失败重试仍明确可操作，并继续隐藏原生错误的私有路径。Android 目录入口用普通用户语言说明直接播放原文件、不复制音乐及目录授权。英文/繁中同步且重新生成 catalog。WORKSPACE_HELP.md 改为操作指南，适用版本和交付状态通过 P0_STATUS 链接说明，工程接线/协议细节移出用户操作正文。

验证：flutter test test/local_import_panel_test.dart test/local_music_view_test.dart test/localization_test.dart 共 27 项通过；覆盖扫描命令确认/去重、取消保留、错误重试/私有路径隐藏、所有阶段明暗/320 与 844 宽度/200% 字体，以及目录交互和翻译目录占位符/生成一致性。针对修改的两组件、catalog 与测试执行 dart analyze 无问题；dart format 与 git diff --check 通过。初次命令误列不存在的 local_listen_page_test.dart，14 项实际用例通过但整条命令失败；更正清单后以上 27 项全部通过。没有新增设备证明、导航/主题改动或音乐复制逻辑；P0 尚未完成，P1 未启动。

上一轮未完成的下载源解析改动独立保留在工作区，未纳入本提交，也不计为完成。整体 UI/Halcyon 实际体验审查是下一工作包，本次文案修正不能代替它。


## 产品体验收尾：听听预览直接点歌（2026-10-04）

依据 PRODUCT_DELIVERY_PLAN.md 工作包 2，读取原版 AppShell/搜索/音乐库与本地四页、Halcyon 372524e2 DashboardHomeScreen.kt 的 recent 歌曲点击流程，记录 UI_REVIEW.md。未运行 Halcyon，不将源码观察当作视觉实测；其余完整用户流程仍待验证。

修正“预览歌曲行点击只打开曲库”的流程断点：整行或尾部播放按钮派发所选 trackId/assetId，复用对应本地会话和共享 PlayerService 的单曲队列行为，不自动推新页面。播放前检查来源，等待返回时校验页面意图、库读取代际和会话身份；忙碌去重、离线失败可重试且不暴露私有路径。有音乐时移除欢迎卡片中的装饰占位、缩小标题/内边距，保留空库引导；缺失艺术家标签不留空行。没有音乐复制或来源不可用复制回退，没有更改 Rust 资产、队列、导航路由或全局主题规则。

验证：针对两个修改组件及 player_landscape_test.dart 的 dart analyze 无问题；最终 flutter test test/player_landscape_test.dart test/local_workspace_shell_test.dart test/workspace_home_test.dart 共 21 项通过。新首页用例覆盖所选曲目的本地身份/会话、离线失败与恢复重试、重复点击、等待来源时切页撤销，以及明暗/390×844 和 844×390/200% 字体滚动到歌曲并播放。既有真实 FFI 播放器/歌词及页面保留、侧栏、设置回归通过；新预览的具体点歌身份测试使用受控回调，不冒充该曲真实出声证明。格式与 git diff --check 通过。

主机截图存放 artifacts/local-ui-redesign/product-home（忽略、不提交），已查看普通竖屏和大字体暗色横屏，检查卡片层级及滚动可达。Windows msyh.ttc/Flutter MaterialIcons 环境仍有部分汉字缺字，不能声称 Android 字体或整机效果已验证。P0、完整 UI 流程与设备验收未完成，P1 未启动；下载源解析未完成改动继续独立保留。


提交前辅助检查：verify-change 的 change_analyzer.js 已尝试执行，但宿主 package.json 的 type=module 与脚本 CommonJS require 冲突，未生成报告。未修改外部技能文件或因此跳过验证；实际依据限定暂存文件的人工差异检查、上述 Flutter/Dart 回归和 git diff --cached --check。该辅助脚本本来也不识别 Dart 为代码，不能代替本次检查。


## 产品体验收尾：首页搜索直达（2026-10-04）

修正听听顶部搜索与普通浏览共用切页回调的问题：独立 onSearchLibrary，LocalStartupHome 保留递增搜索请求，经 AndroidLocalMusicPage/LocalMusicView 传递到已有 LocalTrackList。后者拥有并释放 FocusNode，显式请求才在可见当前路由布局后滚动/聚焦搜索框；同一请求重建、普通切页与隐藏页面不重复抢焦点。查询、分页和原生搜索不变；未选来源仍保留手动来源选择，不自动打开选择器。更新 UI_REVIEW.md 和 DESIGN.md；不将当前来源/收藏搜索写成全曲库跨来源搜索完成。

验证：dart analyze lib/features/local_music test/local_music_view_test.dart test/player_landscape_test.dart 无问题；flutter test test/player_landscape_test.dart test/local_music_view_test.dart test/local_track_list_test.dart test/local_workspace_shell_test.dart test/workspace_home_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart 共 66 项通过。新增用例验证搜索入口与浏览分离、聚焦/可见、查询保留、同请求不重复搜索/抢焦点、隐藏页抑制和选来源后承接。既有搜索去抖/分页、队列身份、页面保留和导航帧回归通过。初次静态分析指出弃用 TickerMode.of 和缺少条件块，改为当前 valuesOf.enabled 并加块后无问题。格式、暂存差异检查通过。

adb devices -l 无连接设备。本轮生产 Android 入口接线有源码检查和组件行为证明，无法在 Windows 主机绕过 AndroidLocalMusicRuntime 的平台限制做整机验证；未新增设备、权限、键盘或出声证明。没有新页面、音乐复制或复制回退；P0 和整体流程仍未完成，下载源解析未完成改动独立保留，不纳入提交。


## 产品体验收尾：来源选择与失联恢复（2026-10-04）

来源列表用原版设置的 MiuixArrowPreference 替换“名称/状态/按钮”三行结构，整行选择传递原 sourceId，当前项不可重复选择且有选中语义/状态。曲库管理区改为“音乐来源”，当前来源标签附离线/权限状态；当前来源不可用时，在收起状态也显示卡片内的恢复解释与用户按钮，按页面既有选择/重扫动作派发，不自动授权/重扫。跨来源收藏不显示当前来源的无关警告。搜索框明确当前来源或全部本地收藏范围，当前来源名称显示在搜索前；没有伪装成所有来源搜索。

同步英文/繁中并重新生成 catalog，更新 DESIGN、UI_REVIEW 和用户指南。53 项测试通过：flutter test test/local_source_browser_test.dart test/local_music_view_test.dart test/local_track_list_test.dart test/localization_test.dart test/local_workspace_shell_test.dart。覆盖整行选择与当前离线标记、分页/过期响应、恢复按钮的正确动作、收藏范围、私有路径隐藏、翻译一致性和明暗/窄竖/横屏/200% 字体来源选择；dart analyze lib/features/local_music lib/l10n/catalog.dart test/local_music_view_test.dart test/local_source_browser_test.dart 无问题；格式/差异检查通过。没有导航路由或全局主题变化；原有搜索去抖和播放身份保持不变。

本轮是用户表达和操作路径修正，未新增 Rust 全来源聚合/搜索；这一范围及设备权限/卷失联/恢复的验收仍待推进。没有音乐复制、不可用源复制回退、新实验页面或设备证明。下载源解析未完成改动继续独立保留，P0 未完成、P1 未启动。


提交前 verify-change 辅助脚本通过：以进程内 CommonJS 加载器兼容宿主 type=module，未修改外部技能文件。脚本识别 12 个文件但行数显示 0，且不识别 Dart 为代码；报告仅作辅助，验证结论仍依据手工差异复核、实际测试与静态分析，不能用脚本“通过”代替这些证据。


## 产品体验收尾：全部来源歌曲浏览与搜索（2026-10-04）

Rust Library 新增 all_metadata_page，FFI 增加严格 allMetadataPage 协议，Flutter service 只转发查询。按资产 ID keyset 分页，每页 Rust 允许 1..256 项、UI 使用 50 项，标题/索引路径查询沿用非空、长度限制与字面通配符转义。跨来源同名文件不合并身份，离线和缺失索引可见，读取索引不授予权限、不解析或复制音频。

曲库在现有页面选择当前/全部来源，全部来源行沿用来源状态、歌曲行和播放/收藏/歌单动作；不可用来源不能播放。收藏与全部来源分别查询，切换范围拒绝过期结果并保留查询；更换具体来源仍按原行为重置查询。全局分类与全库快照未实现，因此不开放这些操作，也不称完整跨来源曲库已完成。没有改变导航路由或全局主题。

验证：cargo test --manifest-path rust/Cargo.toml -p baka-local-library --lib：56 项通过；cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library:: --lib：27 项通过；cargo build --manifest-path rust/Cargo.toml -p baka-ffi 成功。新动态库更新到主机测试目录且 SHA256 一致，真实 C ABI facade 验证分页、来源/曲目身份、收藏、离线索引和无效输入。原生测试覆盖跨来源 keyset、同名文件、标题/路径搜索、字面通配符、范围限制和重开索引。构建包含既有未完成下载改动，仅本轮全库协议/索引改动进入本提交，不能据此称下载解析已交付。

flutter test test/local_library_service_test.dart test/local_music_view_test.dart test/local_track_list_test.dart test/localization_test.dart test/local_source_browser_test.dart test/local_workspace_shell_test.dart：60 项通过。新增全部来源 UI 搜索分页游标、范围切换、晚到结果、来源状态及真实 FFI 用例。首次组合回归发现“当前来源”缺少翻译，补齐英文/繁中并重新生成 catalog 后全部通过。dart analyze lib/features/local_music lib/services/local_library_service.dart lib/l10n/catalog.dart test/local_track_list_test.dart test/local_music_view_test.dart test/local_library_service_test.dart 无问题，格式及差异检查通过。

这属于主机验证，不提供 Android 出声、权限、SD 卡恢复、默认入口或完整视觉验收证明；P0 未完成，P1 未启动。产品流程、参考边界和支持范围同步到 DESIGN、UI_REVIEW、WORKSPACE_HELP 与 P0_STATUS。


## 产品体验收尾：共享后台播放设置（2026-10-04）

源码核对发现本地设置缺少原版播放卡片中的通知/电池入口。抽出 BackgroundPlaybackPreferences，在线 SettingsPage 替换原有行和重复方法，本地 LocalSettingsPage 增加同样的播放 BakaCard。组件只响应用户动作，不在挂载时请求权限或打开系统页面；等待时拒绝重复派发，卸载后的结果不更新 UI；本地错误在卡片内显示，打开成功清除旧提示。没有在线服务初始化、新路由、音乐复制或音频策略变更。

验证：flutter test test/background_playback_preferences_test.dart test/local_workspace_shell_test.dart test/localization_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart 共 47 项通过。新增用例覆盖显式系统调用、重复操作抑制、false/平台错误、离开后的迟到错误、成功重试清理、卡片归属、320px 明暗/200% 字体。初次测试手动平台覆盖的清理触发框架结束检查，改用平台测试 variant 后通过；静态分析发现并移除多余导入后无问题。暂存差异检查通过。

本轮生产核对和剩余初始化缺口同步到 P0_STATUS.md：本地启动仍 opt-in 且静默恢复两侧队列；蓝牙歌词初始化在本地分支尚缺。系统设置打开、锁屏/后台出声与所有默认入口验收仍需 Android 设备证明；本轮不能把这些目标标完成。未完成下载源码独立保留。


## P0 生产接线：本地启动共享蓝牙歌词（2026-10-04）

main.dart 原本在本地分支返回后才 initialize BluetoothLyricService。现在用 StartupTasks.restorePlaybackServices 编排两种入口：播放恢复与可选下载并发开始，等待两者完成并检查失败，再初始化蓝牙歌词。main 本地分支不提供下载回调，初始化后再激活工作区。恢复失败仍等待已有下载任务收束，不初始化歌词；原有 bootstrap 清理仍负责已发布的工作区 owner。

服务从损坏的开关偏好安全恢复默认值，防止 getBool 类型异常阻断本地启动；真实服务实例保留初始化去重、同一播放器与原生时间线。LocalSettingsPage 播放卡片复用已有 BluetoothLyricPreference，保存成功清除旧错误，失败使用用户文案。没有新蓝牙扫描、第二音频会话、音乐复制或重写歌词算法。

验证：flutter test test/startup_tasks_test.dart test/bluetooth_lyric_startup_test.dart test/bluetooth_lyrics_test.dart test/bluetooth_lyric_preference_test.dart test/background_playback_preferences_test.dart test/local_workspace_shell_test.dart test/localization_test.dart test/workspace_application_bootstrap_test.dart test/workspace_local_bootstrap_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart 共 74 项通过。新增启动编排及真实服务测试；本地歌词加载器没有捕获插件许可、晚到歌词关闭后不更新标题、开关保存、音频源未重载、无 play/seek/stop。真实服务测试使用 Windows native DLL/Rust 时间线、主机 SQLite、模拟平台音频，不是 Android 出声证明。首次组合失败为 fixture 未打开 LibraryService 及关于项在屏外尚未构建，完善真实依赖 fixture 和滚动动作后通过。

分析：dart analyze lib/core/startup_tasks.dart lib/main.dart lib/services/bluetooth_lyric_service.dart lib/features/local_music/local_settings_page.dart test/startup_tasks_test.dart test/bluetooth_lyric_startup_test.dart test/background_playback_preferences_test.dart test/local_workspace_shell_test.dart 无问题；格式与暂存差异检查通过。本项已实现/主机已验证，车载、锁屏、后台实机与默认入口迁移仍待验证。未完成下载源码未纳入提交。


## P0生产请求隔离：下载源解析（2026-10-04）

受托管的音频/MV源解析走__downloadSource，Rust从原任务lease派生HTTP/LX请求和加密媒体探测；每次解析重新加载选定插件源码/变量/实际kind，停止时销毁上下文，不捕获普通插件许可。旧task、非法kind和本地音乐下载被拒绝；线上恢复用新上下文继续原任务。常驻插件不改变后台驱动；一次性上下文停止后台驱动，前台解析设置30秒总预算。

修正了真实LXfixture误用native加载、Flutterfixture缺WorkspacePluginBinding和错误iOS沙箱目录结构。重复运行定位临时LX上下文的前台/后台执行等待，单靠超时定时器唤醒会在30秒后才成功，不能视为正常解析。新增3秒内完成断言；停止临时后台驱动后正常解析与全组合通过。另测永不完成Promise，以80ms注入预算验证超时并在同任务下重新解析成功。fixture服务器有关闭预算并限制worker线程；未改变生产代理配置。

验证：
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi download_source_tests --lib：3项通过。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib -- --skip webdav::tests：216通过、1忽略、4过滤。全量运行WebDAV出现失败/等待，终止了已确认的测试子进程；本轮不能称FFI全套通过。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib -- --test-threads=1：最后一轮59项通过。此前并行及串行轮次出现127.0.0.1请求发送/响应解码失败，单例也出现过失败；NO_PROXY和临时移除进程代理没有稳定消除，原因未定，不宣称已修复。
- cargo test --manifest-path rust/Cargo.toml -p baka-proxy --test workspace_streaming：10项通过，包含任务绑定的加密探测/读取和撤销。
- cargo build --manifest-path rust/Cargo.toml -p baka-ffi通过；Flutter测试DLL与构建DLL SHA256一致。
- flutter test test/workspace_download_source_test.dart test/workspace_audio_download_test.dart test/workspace_download_startup_test.dart test/workspace_download_task_owner_test.dart test/workspace_audio_task_chain_test.dart test/workspace_mv_task_chain_test.dart test/workspace_mv_download_test.dart：9项通过。真实插件+HTTP验证切回本地不发备用请求、原任务排队、返回在线新解析、输出字节和generation；关闭后处理以单独验证此链路。
- 对上述3个生产Dart文件及3个改动测试运行dart analyze无问题；差异检查通过。

以上均为Windows主机验证，iOS存储fixture不是iOS设备证明。本次不覆盖下载封面/歌词后处理的完整隔离、Android实际断网/后台及默认入口迁移。Android仍直接使用原音乐文件；P0未完成、P1未启动。

提交前采用verify-change工作流核对22个暂存文件、文档理由与测试范围。技能脚本因用户目录type:module与CommonJS入口不兼容未成功生成报告；没有修改技能安装文件，已人工审阅暂存差异和文件清单，git diff --cached --check通过。主README模块职责与用户操作未改变，已有P0/工作区文档入口保持有效。


## P0冻结清单与WebDAV传输隔离（2026-10-04）

新增REQUEST_LIFECYCLE_MATRIX.md，对现有生产启动、页面、插件/轮询、歌单、云备份、播放/歌词/封面、下载、本地资源和外部入口记录实际准入、生命周期、已有证据及缺口。此清单属于工作包3，不引入新增功能门槛。源码发现设置WebDAV调用独立baka_webdav ABI，无法随应用工作区撤销；生产Flutter现改走RustBridge/__webdav同引擎CloudLibrary。用户点击前捕获许可，等待配置保存/数据库导出不重取许可；每个MKCOL/PUT/GET派发沿原根，撤销中断等待和正文，返回结果再验原许可。保留旧独立ABI兼容，当前Flutter无调用。

未修改设置卡片、导航、音乐文件导入或离线JSON备份流程。云操作撤销提示“云备份操作已停止。切换到在线后重试。”，补齐英文/繁中，避免向用户显示workspace错误。云备份传输之后的SQLite导入仍按原流程执行，没有云提交闸门，本项不能称完整云恢复隔离。

验证：cargo test --manifest-path rust/Cargo.toml -p baka-ffi webdav --lib：4项通过；cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib：220通过、1忽略、无过滤。旧手写TCP fixture曾失败/等待，改为Axum真实HTTP、严格方法/路径/Basic认证/PUT正文检查，5秒请求及关闭预算，保留全部原协议断言。中途尝试非阻塞accept时Windows继承非阻塞导致WouldBlock，修正后仍不稳定，因此使用项目已有Axum fixture，不修改生产代理策略。

cargo build --manifest-path rust/Cargo.toml -p baka-ffi通过，测试DLL与构建DLL摘要一致。flutter test test/workspace_webdav_test.dart test/workspace_application_bootstrap_test.dart test/workspace_application_test.dart test/workspace_page_requests_test.dart test/workspace_plugin_source_test.dart test/backup_v3_test.dart test/backup_file_service_test.dart test/settings_keyboard_layout_test.dart test/localization_test.dart：39项通过。新增真实FFI/HTTP测试覆盖本地和缺许可/错误能力零请求、正常备份、404旧路径恢复、MKCOL等待和GET正文取消、旧许可重入拒绝、新许可恢复，以及捕获期间跨epoch等待；另测用户错误映射。首次组合命令误列不存在的workspace_library_binding_test.dart，改用实际workspace_application_test.dart后通过。错误映射初次替换误命中外部文档catch，静态分析发现，已恢复该路径并仅调整WebDAV catch。

对3个生产Dart文件及新增测试dart analyze无问题；格式与差异检查通过。verify-change按文档职责、设计理由、测试和暂存清单人工核对；技能脚本的CommonJS/ESM兼容问题已在上轮记录，本轮不改技能安装。主README现有职责/使用入口不变。均为Windows主机证据，不是Android/iOS设备验收。默认入口仍false，云数据库提交、下载后处理、支持范围及整机验收待完成；P0未完成、P1未启动。


## P0 用户流程：创建歌单并加入歌曲（2026-10-04）

对应 PRODUCT_DELIVERY_PLAN.md 工作包 2 和既有普通歌单验收条件。LocalPlaylistsPage 的歌曲目标选择器此前只创建空歌单，用户还要再找目标并点击加入；现增加 createPlaylistWithTrack 原生动作，Rust IMMEDIATE 事务校验 track/asset 对应并写入目标及首个成员，失败回滚，失联索引可整理，无音频文件 I/O。LocalLibraryService 成功后才通知修订；页面复用已有卡片和控件，一次“创建并添加”返回原搜索列表。空名就地校验，失败保留名称与展开状态，等待防重复，晚到完成不退出别的页面；原空歌单创建/重命名保留。

回归发现错误提示插入后编辑卡片重建并收起，已给外层卡片稳定 Key 保留展开状态；既有标签切换测试原用默认桌面视口却寻找手机标签，现明确 390×844 手机视口并在退出时重置。未改变生产导航或新增实验页。Halcyon 仅源码参考，版本/位置及采纳边界见 UI_REVIEW.md。

验证：
- cargo test --manifest-path rust/Cargo.toml -p baka-local-library --lib：57 项通过。新增测试包含无效名称、错误身份、强制写入失败不留目标、失联资产及重开数据库成员顺序。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib：27 项通过，194 项过滤；已有 video_download 测试帮助函数出现 2 条 dead_code 警告。此结果不称 FFI 全套通过。
- cargo build --manifest-path rust/Cargo.toml -p baka-ffi 成功，更新主机测试 DLL 后执行真实 C ABI 服务回归，覆盖动作、稳定身份、失败无通知/目标和成功一次通知。
- flutter test test/local_playlists_page_test.dart test/local_library_service_test.dart test/local_track_list_test.dart test/localization_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart：78 项通过。覆盖搜索→目标页→创建并添加→返回、查询/State 保留、失败重试、忙态抑制、离开后的完成、离线整理，以及明暗/窄竖屏/横屏/200% 字体；包含项目要求的三个导航回归文件。
- dart analyze lib/features/local_music/local_playlists_page.dart lib/services/local_library_service.dart test/local_playlists_page_test.dart test/local_library_service_test.dart：无问题。新增英文/繁中已生成目录并通过本地化回归。

以上为 Windows 主机证据，未运行 Halcyon 或新增 Android/iOS 设备验收。不把单条主机流程等同完整产品体验；完整生产听歌/重启、默认入口迁移、冻结清单剩余接线、SAF 支持范围及发布设备验收继续待完成。复盘经验与重新排序已同步 PRODUCT_DELIVERY_PLAN.md；P0 未完成、P1 未启动。


## P0 用户流程：共享播放器加入本地歌单（2026-10-04）

对应工作包 2 的共享播放器/普通歌单整合条件。源码发现 showTrackActions 本地收藏已接原生库，但 playlist 分支仍使用旧在线 LibraryService.playlists/createPlaylist/addToPlaylist，造成整理结果不出现在本地歌单页。现以 localLibraryFor 验证绑定和非空稳定引用，打开已有 LocalPlaylistsPage（AdaptivePageRoute），通过 addTarget 身份记录复用原生加入及原子创建；旧 addEntry 调用保持兼容。Rust 校验身份和事务，不为歌曲操作重新解析媒体、不在 Flutter 构造索引元数据、无音乐复制。

本地菜单隐藏歌曲下载、在线歌词/封面搜索及远端身份/分享/MV；保留现有收藏、下一首、偏移/倍速和歌词/封面保存。缺本地绑定给用户返回曲库重试的提示，操作错误不输出 native 标识或路径，补齐英文/繁中。在线分支与既有动作保持；真实菜单测试滚动到长菜单项目检验可达性。

新增 local_track_actions_test.dart 的 6 项回归使用真实 Rust C ABI/索引、独立本地与旧在线数据库和受控音频 sink，覆盖收藏、失联加入、原子创建与重开库成员、错误身份无空目标/草稿保留、缺绑定无在线回退及在线原菜单。测试音频调用为零、队列为空保持，不把此条件声称为设备正在播放时的连续性证据。

验证：flutter test test/local_track_actions_test.dart test/local_playlists_page_test.dart test/local_playback_test.dart test/local_all_favorites_test.dart test/workspace_queue_panel_test.dart test/track_identity_navigation_test.dart test/track_identity_menu_test.dart test/localization_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart：80 项通过。dart analyze lib/widgets/track_actions.dart lib/features/local_music/local_playlists_page.dart lib/services/library_service.dart test/local_track_actions_test.dart：无问题。原生生产代码未改变，本轮没有重新构建或声称 Rust 全套验证；FFI DLL 沿用上一提交已构建版本。

回归搭建中修正了 fixture 的数据库目录创建、真实 isolate/sqflite 的 runAsync 等待、快捷图标实际点击目标和长菜单懒加载滚动。此前失败测试等待未结束，确认进程与命令后终止本次测试子进程以释放 sqlite3.dll，再修正 fixture 重跑；最终组合成功。两个数据库在 fixture 退出时显式关闭，避免 Windows 文件占用。均为 Windows 主机证据；未新增 Android/iOS 或 Halcyon 运行证据。完整产品流程、默认入口迁移和冻结清单剩余发布条件保持待验。


## P0 用户流程：正式本地播放器和队列菜单可达（2026-10-04）

对应工作包 2 的生产播放器→普通歌单→返回。发现 68cc8c6 仅闭合共享菜单内容：实际 PlayerPage 的 localWorkspace 分支仍隐藏更多按钮，PlayerQueuePage 本地行只展示移除。现本地歌曲暴露原歌曲选项；远程保留歌曲/不可联网的远程草稿仍按原限制。队列的移除回调携带原 workspace/expectedTrack，不因查看非活跃草稿而误删当前队列。

showTrackActions 增加可选页面反馈回调，用于加入、插播、移除及相关错误；默认保持 Material 提示，队列复用 MiuixSnackbarHost。新增正式入口回归定位两处真实反馈问题：添加成功提示在 Miuix 队列不可见；移除最后一首时内容上下文销毁导致反馈被 mounted 检查跳过。现由队列 State 上下文发起菜单并用本页宿主反馈。首次正式队列用例失败后测试退出等待未结束，核对本次进程后终止；未删除构建目录或影响其他进程。修复后的针对用例与最终组合通过。

local_track_actions_test 新增两项真实页面流程：用正式 openPlayerPage/openPlayerQueue（含原队列 PopupRoute）、390×844、静默恢复的原生稳定队列，操作更多→本地目标→返回；验证当前歌曲/队列不变、受控 audio source 未安装/plays 为零、本地数据库成员正确及添加提示。队列还验证从菜单移除最后一首后空状态和完成提示。此前真实索引/重开库回归仍保留。使用受控 sink，不声称真实正在出声的设备行为。

flutter test test/local_track_actions_test.dart test/player_landscape_test.dart test/workspace_queue_panel_test.dart test/player_queue_test.dart test/local_playlists_page_test.dart test/workspace_queue_drafts_test.dart test/localization_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart：最终 87 项通过。dart analyze lib/player/player_page.dart lib/features/queue/player_queue_page.dart lib/widgets/track_actions.dart test/local_track_actions_test.dart：无问题；git diff --check 通过。仅 Flutter 呈现/接线改变，Rust 规则与 Android 原文件政策不变，无音乐复制。本轮为 Windows 主机证据，无 Android/iOS 或 Halcyon 运行证明。

## 2026-10-04：云备份恢复的数据库发布闸门

对应冻结P0验收“模式隔离与恢复”：设置点击捕获原cloud/plugin许可，WebDAV下载沿旧cloud传输根；LibraryService.importCloudBackup使用现有备份兼容解析/Track投影，Rust __cloudBackupCommit处理单SQLite IMMEDIATE事务，复用playlist_sync归属计划恢复。SQLite writer等待与规划在策略锁外，最终COMMIT共享策略锁；拒绝会回滚歌单、成员、收藏及插件登记全部暂存行。保留顺序、去重、数值/字符串ID、收藏原JSON、插件私有字段及历史数据，不创建/迁移不存在或不兼容的数据库。

插件URL恢复新增显式原许可参数；云恢复传入原plugin许可，不重新获取新epoch。已下载插件的版本登记也经过原cloud提交闸门。普通本地JSON导入和旧插件恢复默认调用保持原行为。数据库提交和后续插件网络注册不是一个跨网络原子事务；合法提交后模式切换不会回滚已导入记录。设置沿原卡片/入口，无新实验页面或音乐复制。

真实服务回归发现createBackupPayload向Map校验器传BackupPlugin对象，导出插件列表为空；改为先toJson再校验，增加插件版本/URL往返测试。首次组合回归为28通过/1失败（插件登记为空），修复后7文件30项通过；追加新原plugin许可真实HTTP恢复断言后该集成单项再次通过。原生暂存撤销、旧epoch重入、整批SQL/校验失败、ID顺序/去重/历史、缺库不创建、原writer阻塞后撤销测试均通过，具体最终结果见本次提交验证记录。

没有设备验证；默认opt-in入口、下载后处理、SAF/外部入口支持边界和完整Android原文件使用验收继续待完成。参考Halcyon仍仅源码证据。P0未完成，P1未启动。

本次提交最终验证：`cargo test --manifest-path rust/Cargo.toml -p baka-ffi cloud_backup --lib` 5项通过；`cargo build --manifest-path rust/Cargo.toml -p baka-ffi`成功，主机DLL与构建DLL SHA256一致。`flutter test test/workspace_cloud_backup_test.dart test/workspace_webdav_test.dart test/workspace_plugin_source_test.dart test/backup_v3_test.dart test/backup_file_service_test.dart test/playlist_sync_test.dart test/settings_keyboard_layout_test.dart` 30项通过；其后新增原plugin许可成功HTTP恢复断言，workspace_cloud_backup单项通过。`dart analyze lib test`无问题；Dart格式及`git diff --check`通过。Rust构建仅有既有video_download测试辅助函数unused警告。所有结果为主机范围，未运行参考App或提供设备证明。

## 2026-10-04：首页继续听的失败恢复

LocalListenPage原继续听按钮直接调用togglePlayPause，PlayerService捕获错误后Future可成功，导致首页不显示恢复提示。现观察同一trackId/assetId的结果，失败呈现已有本地播放文案与浏览曲库操作；继续听/预览等待互斥防重复，过期页面/工作区意图不接收旧错误。仅Flutter呈现与交互变化，解析、来源校验、队列和身份仍由Rust负责。

新增local_listen_recovery_test通过真实Rust目录扫描/原生数据库与保存队列建立首页交互，平台音频sink受控。初轮fixture缺索引目录、模拟观察用相对locator、复用来源旧generation、音频stop未模拟idle、Tooltip误当IconButton等问题已修正；最终采用真实目录迭代器、恢复后的新generation与重新绑定，按文件身份断言原文件。测试等待同时推进Flutter帧与真实isolate，避免UI读队列的fake-zone回调阻塞后续写入，不削弱原生路径/代际检查。

验证：`flutter test test/local_listen_recovery_test.dart test/player_landscape_test.dart test/local_playback_test.dart test/local_playback_button_test.dart test/workspace_queue_drafts_test.dart test/playback_state_persistence_test.dart test/local_workspace_shell_test.dart test/local_track_actions_test.dart test/localization_test.dart` 50项通过；`dart analyze lib test`无问题，Dart格式和`git diff --check`通过。无Rust算法/导航/主题修改，复用现有主机DLL。结果为主机范围，不是完整生产App冷启动或Android出声/授权/后台证据，Halcyon未运行。P0继续收尾，P1未启动。

布局证据复核：最终fixture直接提供MiuixThemeData.light/dark，与Material主题一致，避免仅设置Material亮度却沿系统Miuix主题；这一调整后local_listen_recovery两项再次通过。未把此检查称为截图视觉评审或设备证明。

## 2026-10-04：首次导入完成前的原生标签索引

对应 P0 资产/索引、浏览搜索和 PRODUCT_DELIVERY_PLAN 工作包2/5。Android 正式 opt-in App 扫描真实带 RIFF INFO 标签 WAV 后仍显示未读取标题，只有 resolveAsset 播放时才落库。此次在同一 Rust 目录会话加入第二阶段，枚举事务先完成、原文件立即可解析；directoryStep随后按资产 keyset 每调用最多补全一首，沿用有字节/操作预算的标签读取、根/授权/来源代际校验、读前后文件时间/大小与 SQLite 原子元数据/搜索/分类发布。只补缺失或 stale 元数据，不重复读取已有效标签。无音乐文件写入或复制，无网络、播放装载和封面缓存生成。

协议 complete 现在表示枚举与补全阶段均结束，enriching 表示标签阶段；数据库 progress.complete 仍只表示枚举的持久检查点。序列/预算回放同时覆盖两阶段，SQL失败不推进补全游标，可原序列重试；文件不可读、坏标签不清空旧数据，来源代际失效拒绝写入。补全游标是会话内状态，进程重启后通过明确重扫补缺失/stale条目，不宣称永久补全断点。现有每文件 I/O 预算不是慢盘读取的墙钟超时保证。

Flutter保持原控制器/共享进度卡，标签阶段可暂停/继续/取消；枚举已完成时只暂停调度，不伪造一个仍在枚举的数据库状态。新增“正在补全歌曲信息”含中英繁体文案，原扫描数量仍是已登记项，非已验证可播放数量。无导航/主题改动。

最终验证：`cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib` 30项通过；`cargo test --manifest-path rust/Cargo.toml -p baka-local-library` 57项通过。新增真实原文件标签→播放前搜索/艺术家/专辑、序列回放只发布一次、SQL失败原序列重试、来源失联/会话释放无迟到写入回归。`cargo build --manifest-path rust/Cargo.toml -p baka-ffi`通过，主机DLL与构建DLL SHA256一致。`flutter test test/local_import_controller_test.dart test/local_directory_import_test.dart test/local_import_panel_test.dart test/localization_test.dart test/local_music_session_test.dart test/local_music_view_test.dart test/local_source_browser_test.dart test/local_albums_page_test.dart test/local_artists_page_test.dart test/local_listen_recovery_test.dart` 54项通过；控制器真实WAV回归覆盖补全前可见文件、暂停/继续/取消、重复扫描revision不变、坏文件保留及原字节无修改。`dart analyze lib test`无问题，Dart格式与diff检查通过。

验证过程曾误用Library私有db字段和不存在的Dart search方法，已更正为独立SQLite连接和searchMetadata；组合命令曾含两个不存在的测试文件，不能算通过；最终使用实际存在的上述10文件重跑通过。专辑断言初次把坏文件占位组计入正常组，已改为检查目标专辑成员。既有Rust video_download辅助函数unused、Android proxy unused及package_info_plus KGP警告未在此项修改。

`build-plugin-android.ps1`成功构建arm64/x86_64，`flutter build apk --debug --target-platform android-x64 --dart-define=BAKA_LOCAL_STARTUP=true --dart-define=BAKA_STARTUP_TRACE=true`成功。保留模拟器现有数据覆盖安装后复测，首次播放前标题/艺术家、按标题搜索修复，断网冷启动/明确播放/收藏歌单保持已观察。环境与限制见 ANDROID_RUNTIME_REVIEW.md；不是默认发行入口或真机完成证明，P0未完成、P1未启动。

提交前按verify-change核对职责、协议、测试与文档，README和DESIGN已同步。技能脚本在用户目录因type:module不能直接运行，将原脚本及共享库按原相对布局复制到忽略目录并声明CommonJS后执行通过；其报告行数为0，不能作为diff统计依据。实际变更以git diff/staged审查为准，语言JSON仅新增补全提示并通过目录生成一致性测试。

## 2026-10-04：目录专辑候选与旧索引升级

对应P0四页浏览/专辑详情及整张专辑播放。正式Android运行已记录同目录Original Album两首WAV无albumArtist时显示两张单曲卡。核对现有baka-core::local_album和Halcyon源码后确认：规则允许来源/目录候选，不能用track artist代替album artist；缺口是albums::build_candidate没有使用已存目录证据。本提交在Rust数据库接通该上下文，album_candidates_page和持久group key使用相同规则；目录批次在写asset_directories后同事务重建候选，覆盖已有资产/标签未变化的目录证据补齐或修正，失败原批次可重试。

schema10升级在原SQLite IMMEDIATE事务内按128资产页重建已有候选，先建立旧版本需要的标签/目录表，再统一回填。没有文件访问、权限请求、扫描、资产重建或音频复制。已知专辑标签仍跨目录聚合；缺albumArtist仅使用来源隔离的真实目录与可用专辑/发行线索，未知URI父级不推断。候选不是永久ID；已有专辑key可能变化，收藏/手动歌单仍引用独立歌曲身份。迁移会在首次开库同步执行；本次未测10k/50k迁移耗时，不称大库性能达标。

新增回归覆盖同目录缺专辑艺术家合并、不同来源/目录/专辑分离、合辑跨碟、未知URI无目录证据仍独立、目录补齐/修正与SQL失败/回放、140首跨keyset页的v9升级在末尾失败整批回滚及恢复；离线收藏和手动歌单身份/顺序/metadata revision保留。真实FFI目录标签测试在播放前生成1张2曲专辑及完整播放候选。

最终验证：`cargo test --manifest-path rust/Cargo.toml -p baka-local-library`61项；`cargo test --manifest-path rust/Cargo.toml -p baka-core local_album --lib`6项；`cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib`31项通过。`cargo build --manifest-path rust/Cargo.toml -p baka-ffi`成功，主机DLL复制后SHA256一致。`flutter test test/local_import_controller_test.dart test/local_directory_import_test.dart test/local_import_panel_test.dart test/localization_test.dart test/local_music_session_test.dart test/local_music_view_test.dart test/local_source_browser_test.dart test/local_albums_page_test.dart test/local_artists_page_test.dart test/local_listen_recovery_test.dart test/local_library_service_test.dart test/local_workspace_shell_test.dart test/android_local_music_runtime_test.dart test/android_local_music_legacy_startup_test.dart`14文件71项通过，`dart analyze lib test`无问题。新Rust代码格式与git diff检查通过；没有Flutter生产导航/主题改动。

验证过程先修复迁移Result类型转换和测试误用playlist_entries方法，改用playlist_page后测试通过；保留既有video_download测试辅助函数unused、Androidproxy unused和package_info_plus KGP警告，不在本项扩大修改范围。Android arm64/x86_64构建及x86_64debug opt-in APK构建成功。

Android10模拟器保留上一轮v9数据覆盖升级，未重新选择/重扫目录便显示1张Original Album/2 tracks，详情保留两首及收藏标记；播放整张专辑确认2首/跳过0，明确确认后正式共享队列包含两首。schema9→10诊断对比assets/tracks/track_metadata/favorites/playlists/playlist_entries/asset_directories全部逐行不变，仅专辑候选由2组变1组；原WAV哈希不变、私有文件清单无音频副本。安装前后READ/WRITE_EXTERNAL_STORAGE均granted=true，本次未复现上轮需重授现象，原待验不因此关闭。截图和诊断在忽略artifacts/local-p0-runtime目录，不提交设备数据。完整环境及限制见ANDROID_RUNTIME_REVIEW.md。

Halcyon本轮读取本地HEAD372524e2的LibraryAlbumAggregator.kt，参考缺albumArtist不替换为track artist的规则；没有运行参考App或获得参考视觉证据。P0继续收尾、P1未启动；英文文案、授权/默认迁移及完整真机矩阵仍待完成。

### 2026-10-04：正式本地页面漏译与覆盖检查修复

共享en/zh_Hant目录补齐17条来源恢复、目录选择、歌单/收藏成功或失败文案，重新生成并格式化catalog.dart。没有修改源文件访问、Rust索引、页面结构或导航。翻译AST检查解包当前analyzer的Argument.argumentExpression，并递归收集条件/switch/括号结果臂；独立回归证明条件字符串、switch模式和动态用户标题不被误收集。实际LocalSourceBrowser、LocalMusicView和LocalPlaylistsPage英/繁路径覆盖选择、权限恢复、默认按钮、创建并加入及中文用户名称保持。

验证：flutter test test/localization_test.dart test/local_source_browser_test.dart test/local_playlists_page_test.dart test/local_music_view_test.dart test/local_track_list_test.dart --reporter expanded，79项通过。针对lib/l10n及4个改动测试文件的flutter analyze无问题；全仓flutter analyze返回7条third_party/just_audio已有use_super_parameters信息，未修改第三方。初次新增测试使用错误addTrack参数和错误既有英文按钮预期而失败，修正为真实addEntry及Switch music location后组合通过。debug x86_64 APK构建成功，沿既有原生库、opt-in开关覆盖安装；设备证据单列ANDROID_RUNTIME_REVIEW.md，不算默认发布验收。

### 2026-10-04：升级数据保留提示

补齐DESIGN“现有用户升级”的实际提示：LocalStartupHome在LocalListenPage既有可滚动内容中注入WorkspaceUpgradeNotice，沿共享BakaCard/主题/语言，三语中性提示不含在线标题、插件或开发状态。WorkspaceUpgradeNoticeStore只管理设备本地确认偏好；原生__workspaceUpgradeNotice在只读模式下检查LibraryDb固定表及已有JSON数据，绝不建立/改写数据库、加载插件、执行源脚本或改变工作区。原在线player.state.v1与本地player.local.state.v1不互换；默认入口开关未改。

主机验证：cargo test -p baka-ffi upgrade_notice --lib，3项通过（空/损坏偏好、各旧表/队列/插件存在、逐字节只读、缺失/坏数据库不创建）。host release构建成功，重载本轮DLL；13个相关Flutter文件67项通过，包含真实device store/Rust/SQLite、损坏工作区偏好回退、原队列隔离、正式首页继续听、保留Shell、三语/200%窄屏明暗、确认写失败/重复点击/离开晚回调及3个转场守卫。改动范围flutter analyze无问题。Android arm64/x86_64构建与运行结果见ANDROID_RUNTIME_REVIEW.md；未经验证的条件仍记待验。既有baka-proxy未使用变量编译警告未在此项改动。

最终修正卡片内边距后，通知与本地化24项Flutter回归通过，6个改动Dart文件分析无问题；此前相关13文件67项及原生3项均通过。Rust arm64/x86_64 release、debug x86_64 APK（build-number4001、opt-in）构建成功。用户提供Android15/API35模拟器原位升级成功，实际确认/冷启动不再提示、旧队列/插件偏好原字符串与旧库原字段保持；既有LibraryDb结构迁移另作区分，详见ANDROID_RUNTIME_REVIEW.md。

### 2026-10-04：原文档句柄的Rust索引/解析基础

local_library新增documents模块及importDocument/bindDocument/releaseDocument协议和精确asset读取；仅OS已授予的描述符进入平台边界，原生复制FD所有权，持久索引只存原content URI。原件读标签、技术信息、嵌入封面及富歌词沿原解析预算，文字翻译/罗马音/逐字时序与原歌词选择共用；单文档不猜侧车或目录。重复索引沿既有身份/代际保留收藏、歌单成员与顺序；坏输入/无音频格式不登记来源，绑定缺失/过期/观测变化明确拒绝，句柄显式释放/来源不可用/关闭释放及32个上限。不修改播放器队列或默认入口。

新增原生主机回归覆盖精确URI、标题/技术信息、重复导入集合保持、格式/协议拒绝、绑定过期与释放、观测变化、MP3/FLAC富内嵌歌词、不读相邻LRC及持有句柄上限。Windows运行local_library原生38项通过；两个既有video_download测试辅助函数unused警告保留。首次测试的set_favorite参数和空PCM WAV fixture错误已修正；拆分测试后修正include_bytes相对路径，最终测试通过。实际Android FD复制与双ABI构建结果另登记，不把Windows File helper验证当作Android ContentResolver授权或系统入口证据。

质量技能扫描提示既有歌词/metadata/tests文件长度，不为这项改动扩大无关重构；新documents生产与测试已拆分。安全技能脚本对该路径扫描0个文件，不作Rust安全通过证据；另检查描述符所有权、整数/协议边界、授权责任、名称只作回退、原URI保持、句柄上限和文件不写入。新增libc仅用于Android/Linux F_DUPFD_CLOEXEC。仍需平台Intent与ContentResolver、授权恢复、Flutter服务/正式播放器接线及设备完整流程，不能宣布“打开方式”完成。

最终验证：Windows local_library 原生38项通过；Android arm64/x86_64 release构建成功；x86_64原生测试ELF在用户提供Android15/API35模拟器直接运行local_library共39项通过，新增平台专用测试验证F_DUPFD_CLOEXEC所有权、原FD关闭后仍可读取与管道拒绝。未安装新APK或接入系统Intent，不能将该CLI证据计为ContentResolver授权、系统“打开方式”或播放器出声验收。

重载当前debug DLL后，6个相关Flutter测试文件13项全部通过。回归发现local_playback_test仍预期仅播放过的一首歌具有标签、专辑/歌手成员为1及asset候选；这与已提交的目录导入前置标签和目录专辑证据不符。确认元数据payload与revision在解析前后未变，更新为两首歌在播放前已解析、同目录专辑/歌手成员为2、分页完整及directory候选；没有放宽版本号或失效来源校验，完整播放/收藏/重启恢复路径通过。`flutter analyze test/local_playback_test.dart`无问题。

### 2026-10-05：Android 原文件打开接入正式 App

实现 OriginalMusicPlugin 的冷启动接收与 NewIntentListener、待处理邮箱、OS 授权保留、后台只读 FD 打开/释放，以及 ACTION_OPEN_DOCUMENT 的同原件恢复选择。独立 Android 通道不复用 iOS 复制 inbox。AndroidOriginalMusicAccess 把原件访问接入现有 LocalLibraryService 的播放、封面和歌词解析；保存 URI 原字符串，解析和索引由 Rust 完成，未增加音乐副本或复制回退。

正式 BakaApp 接共享操作面板和 Miuix 消息宿主。用户确认加入只登记来源，明确播放才切本地模式、先预检再调用共享播放器。关闭面板不改变队列，同一文件在面板期间重复到达会合并。来源恢复采用用户可理解的原文件提示，既有目录文案保持。en/繁中目录及新增状态同步到原本地化系统。

模拟器揭示并修复两项整合缺口：原文档 ResolveAsset 返回缺 sourceId 导致共享播放器解析失败；Material ScaffoldMessenger 在实际 Miuix 页面无宿主导致提示断言。Rust 返回契约已修复并加断言，成功/失败提示增加真实 Miuix 页面回归，不能只以 Material 测试壳代替生产体验。

验证：最终相关 13 个 Flutter 文件共 111 项通过，包含三个导航守卫；12 个改动 Dart 文件 flutter analyze 无问题。cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib 共 38 项通过（既有 video_download dead_code 警告）；Android arm64/x86_64 release Rust 构建成功，debug x86_64 opt-in APK build-number4002 成功并原位安装。两项新增界面回归的最初组件构造/动画时序预期修正后通过。设备证据和限制单列 ANDROID_RUNTIME_REVIEW.md；不宣布 P0 或默认迁移完成。

本轮技能检查：变更分析脚本通过并提示 Manifest 配置同步（已记录设计范围）；质量脚本对 Dart、安全脚本对 Kotlin 均扫描 0 个文件，不能作为这些语言的质量/安全通过证明。以 Dart analyze、实际平台构建、回归及人工审查描述符所有权、URI 边界、只读访问和授权处理为证据。

### 2026-10-05：原件来源恢复与页面状态补齐

原文档访问状态改变时通知 LocalMusicSession 刷新当前来源及全部来源视图；保持来源选择、扫描及当前队列，关闭后忽略刷新。相同权限失败不重复发出刷新，避免封面/歌词重试引起界面循环。启动先验证文档、再恢复既有目录；没有目录或托管来源选择时选中已有文档来源，即使其权限已失效，确保恢复卡片可达，不自动播放或新增授权。

新增真实 Rust/SQLite session 回归验证来源刷新、未选来源不抢选择、队列保持及关闭后刷新；适配器验证失效/恢复通知顺序、同状态失败无刷新循环、重启探测返回失效文档而忽略目录。最终相关 14 文件 115 项 Flutter 回归通过，5 个改动 Dart 文件 analyze 无问题，debug x86_64 APK 再构建成功并验证。原生实现沿本轮已通过的 38 项测试/两 ABI 构建。此前本机 1Password 签名失败未被绕过；本轮签名恢复，队尾停止/归零修复已独立签名提交 8fb74f4，原件入口与恢复作为本提交交付。


最终整合验证（2026-10-05）：19 个相关 Flutter 文件以 --concurrency=1 运行，130 项全部通过；三个导航守卫单独串行运行 23 项通过。此前默认并发组合中 129 项通过、次级导航返回后的 Tooltip Element 身份断言失败，首帧画面断言通过；独立与最终串行运行未复现，原因未确认，不能将其描述为已定位的并发问题。保留失败记录 artifacts/local-p0-runtime/original-and-completion-final-tests.txt 与串行结果供后续排查。最终 Android 两 ABI Rust release 与 debug x86_64 APK build-number4004 构建成功；用户提供的模拟器已安装该 opt-in 版本，实际目录、收藏、歌单、歌词、重启及自然结束/再次播放证据见 APP_JOURNEY_REVIEW.md。默认入口仍 false，P0 未完成，P1 未启动。


### 2026-10-05：返回空音乐库时保留页面内容

上轮组合回归的返回后工具栏身份失败不是可以忽略的已定位并发问题。本轮沿生产页面读取发现：`LibraryPage._reload` 以收藏/历史/歌单均为空判断“尚未加载”，次级页返回会再次置整页加载，短暂卸载原列表、工具栏和滚动内容。空数据也是已加载的用户结果；现只在首次读取前显示整页加载，返回/切回标签的刷新保留已显示内容及原组件身份。去掉没有调用方的 `fromPull/_refreshing` 分支，不新增刷新页、主题或普通界面开发说明。

回归用真实 SQLite 事务暂缓返回后的读取，在结果尚未到达时检查工具栏仍存在并与返回前为同一 Element；修改前稳定失败、修改后通过。首次测试夹具将 Completer 建在 fake clock 中，等待挂起，已停止该测试进程并改在 runAsync 的真实事件循环内创建；该次中断不算生产失败。音乐库按钮测试原先只等标题可见，保留内容后该条件不再代表读取完成，造成 SQLite 待执行计时器；现明确排空真实查询队列后结束测试，未修改生产读取或取消机制来迎合夹具。

该项关闭工作包2的一处返回/刷新画面连续性缺口。通用 SAF tree 仍未实现：当前 Android 目录入口转换为本地路径并另行验证文件系统权限；外部单文档原 URI 能力不能代替树枚举、整目录索引与来源恢复。默认入口仍 false，P0 未完成、P1 未启动；本轮没有新增 Halcyon 运行或模拟器视觉证据。

验证：三个导航守卫及 library_workspace_test.dart 共28项通过，覆盖既有明暗/横竖屏、嵌套路由、预测返回与iOS手势主机条件；新增延迟数据库的空库返回场景通过。library_playlist_actions_test.dart 在明确排空读取后9项通过，含明暗/窄屏及实际导入/ID页面返回。首次五文件组合为35通过/2项测试收尾失败，修正夹具后单独9项全通过；不将首次组合写成全绿。三个改动Dart文件 flutter analyze 无问题，git diff --check 通过。这些是主机证据，本轮未更新模拟器安装版本。


### 2026-10-05：通用 SAF 原树批次的 Rust/FFI 接口

实现 documentTreeStart/documentTreeBatch 与 android-document-tree-v1 原树来源，复用原生代际、序列重放、事务扫描和元数据CAS。候选预检后复制原FD，整批识别/读取及观察值复核后提交；父目录证据进入既有asset_directories，标签在未播放前入库，同目录缺albumArtist仍按既有规则聚合。增加精确source/locator查询，避免逐候选整库查询；bindDocument兼容旧接口，树资产由bindTreeDocument明确提供平台名称。Flutter只新增协议类型和薄调用，不新增扫描规则/实验页面/复制路径。

验证：baka-local-library全部61项通过；baka-ffi local_library共47项通过，其中新增9项树来源回归，覆盖双曲同源、首次标签/专辑/文件夹、重扫收藏/非空歌单身份与顺序、取消后不丢未见记录、最终失联、重复批次/空末批、代际/序列拒绝、输入/父目录/候选数量限制、非音频跳过、重启后原URI绑定、权限丢失/恢复及无音频副本。Windows新host DLL后的4个相关Flutter文件17项通过，包含真实C ABI树来源与原件回归；两个改动Dart文件analyze无问题。Android arm64/x86_64 Rust release构建成功，仅是编译证据，未新增模拟器安装或DocumentsProvider操作证据。首次编译的错误类型转换及一次nextSequence数值/字符串协议断言失败均已修正，未放宽断言。

verify-change/verify-security技能脚本因安装目录的CommonJS/ESM冲突无法执行，不算检查通过；本轮人工审查原URI精确范围、FD生命周期、预检后复制、事务/代际、参数化SQL及文档/暂存范围，git diff --check通过。没有修改技能安装或不相关工作区文档。

剩余交付：系统树选择及持久授权、提供者递归枚举/读取、扫描调度/暂停/取消、重启探测与重新选择恢复、共享播放器作用域绑定和侧车歌词，并由正式页面/真实系统提供者验证整条路径。当前仅完成原生接口和薄FFI，通用SAF正式功能尚未交付；不将这些测试数当P0完成比例，不翻转默认开关、不启动P1。


### 2026-10-05：SAF 原树平台接线与正式路径

关闭具体 P0 阻塞：新目录原来须转路径/另取所有文件权限，现在系统树选择直接进入既有本地页面。DocumentTreePlugin 负责真实授权、根探测、递归查询和游标释放，最多8个文件/128条记录/8个目录查询一批；限制目录深度64、已见目录4096。批次缓存支持相同序列重放，枚举失败关闭游标并禁止假完成。AndroidOriginalMusicAccess 持有原 FD 至 Rust 提交结束，逆序关闭；树播放解析重新取得 provider 名称并作用域绑定原件。导入控制器沿用暂停/恢复/取消调度，原树来源启动探测与重新授权接入现有恢复操作；错误选择不得重定向旧来源。

验证：12个相关 Flutter 文件合计81项通过，包含新增7项树适配回归和三个导航守卫；10个Dart目标 analyze 无问题；debug x86_64 APK build-number4006 构建成功（opt-in）。新增测试覆盖批次句柄寿命/逆序释放、异常清理、缺失子文档与根可用、真实FFI扫描中的暂停/取消及空末批、取消/错误根恢复时收藏和非空歌单保持、启动探测不扫描。测试初稿的参数名错误和5处括号lint已修正；没有放宽断言。生产最后仅补if括号，不改变4006设备运行行为。

Android15/API35 MuMu：解锁的隔离用户通过真实 DocumentsUI 选择含Album子目录的2首带标签WAV。首次播放前标题/艺术家已可见；所有文件访问明确deny时原 URI 系统媒体会话 PLAYING，收藏1/歌单1/成员1；强停冷启动后来源、资产、歌曲、元数据、目录成员、收藏及歌单表逐行完全相同，明确点击后再次 PLAYING。应用私有files未发现音频副本，原文件SHA256与主机测试样本一致。详细证据与限制见 ANDROID_RUNTIME_REVIEW.md。

树侧车歌词、多提供者、外置卷、权限撤销/重新授权及中断的设备证明继续待补；主机恢复/暂停测试不等于整机证明。没有新Halcyon运行证据，不翻转默认入口，不启动P1。


### 2026-10-05：原树侧车歌词与非媒体批次

具体P0条件：已授权原目录的同名歌词应能进入共享播放器，不依赖文件系统路径或所有文件权限。新增原生documentLyricsContext/selectDocumentLyrics/resolveDocumentLyrics协议，实际父文档来自已提交目录证据；Android只查询其直接子文档，Rust复用已有精确stem/格式扩展名及富歌词/翻译/音译规则。Dart仅在歌词读取时协调原件/侧车作用域，候选名和解析规则不移出Rust；可选侧车读取失败不标记整音乐来源失联。

真实系统目录发现UTF-16歌词BOM被宽松音频头探测误认，Rust扫描/单文档入口现先排除支持的歌词扩展名。只含非媒体的非最终批次还暴露原进度协议的空批次限制；增加目录专用prepare_directory，持久化序列、重放及running状态，不标记未见资产。普通批次保持空非最终输入拒绝，取消/代际/事务语义保留。这两项属于同一“原树歌词可用且不混入歌曲”的用户结果。

主机验证：baka-core local_library 16项、baka-local-library 61项、baka-ffi local_library 51项通过；6个相关Flutter文件28项通过，3个Dart目标analyze无问题。新回归覆盖实际父目录/跨树和错误父级拒绝、精确名/大小写/重复名、未选URI拒绝、代际过期/单文档限制、路径与树富词输出相同、UTF16/翻译/音译/损坏及超限内嵌回退、非媒体空进度/重放/取消且旧资产保持、Dart句柄保持及反向释放/异常清理。测试初稿目录未创建、Windows根未canonicalize及一个字符串拼写问题已修正，未放宽断言。

技能检查：原脚本受全局ESM配置影响，使用忽略目录的CommonJS副本及共享库运行；变更分析通过，Rust目录质量报告0错误/4处既有测试复杂度警告。安全扫描器不覆盖当前Rust文件（0扫描文件），不能据此声称安全检查通过；另行人工检查只读FD、静态参数化SQL、原生身份/代际/预算、无路径猜测/联网/复制和资源清理。无新增外部依赖。


整机补证：最终APK4008覆盖4007后正式重扫，原歌曲资产身份不变，误识别的LRC按旧记录保留规则失联；临时用户空数据首次导入4项仅1音乐/3跳过。共享歌词页显示UTF16主词和翻译/音译，改写原侧车后强停再播放可读新句，曲库相关表逐行一致，无音频复制；环境、清理、证据及限制见ANDROID_RUNTIME_REVIEW.md。已更新用户歌词命名说明与P0当前状态，不将单一模拟器能力扩大为完整发布验收。默认入口仍false，P0未完成、P1未启动。


### 2026-10-05：树URI撤权守卫与设备恢复回归

变更理由/边界见DESIGN.md“原目录的系统读授权边界”；实际设备发现及恢复证据见ANDROID_RUNTIME_REVIEW.md。Kotlin仅增加OS树读授权检查，放在目录probe/枚举step/siblings和原件FD打开前；Rust身份/索引规则及Flutter正式页面未改变。没有复制回退或新的监听界面。

新增 `OriginalSourceRecoveryInstrumentation`（androidTest），Gradle默认测试runner指向该工具。它是带明确参数的设备验收辅助工具，不是自动执行整套P0的JUnit runner：无参数、主用户、错误目录或无持久读授权均失败且不释放其他授权。先在隔离测试用户用正式DocumentsUI选择 `Download/BakaP0SafRecoveryValidation` 并建立收藏/歌单/队列，然后运行：

```powershell
./android/gradlew.bat -p android :app:assembleDebugAndroidTest :app:testDebugUnitTest
adb -s <device> install --no-incremental --user <test-user> -r build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk
adb -s <device> shell am instrument --user <test-user> -w -e operation release -e treeUri content://com.android.externalstorage.documents/tree/primary%3ADownload%2FBakaP0SafRecoveryValidation cc.baka.music.test/cc.baka.music.OriginalSourceRecoveryInstrumentation
adb -s <device> shell am force-stop --user <test-user> cc.baka.music
adb -s <device> shell am instrument --user <test-user> -w -e operation verifyDenied -e treeUri content://com.android.externalstorage.documents/tree/primary%3ADownload%2FBakaP0SafRecoveryValidation cc.baka.music.test/cc.baka.music.OriginalSourceRecoveryInstrumentation
```

release仅证明持久授权移除；verifyDenied确认当前OS读授权被拒绝并调用生产根/子URI守卫。instrumentation会停止目标进程，之后须正常冷启动App再沿正式恢复按钮完成取消/选错/同树重授权、实际播放与重启的数据比对。不要在用户自己的音乐目录运行，不要用清空App数据伪造失联。测试工具不进入正式APK，不需要新增正式权限/依赖。

本提交验证：App debug x64/build-number4009/local opt-in构建成功；androidTest构建及JVM4项通过；`flutter test test/android_document_tree_test.dart test/android_original_music_test.dart test/android_document_lyrics_test.dart test/local_music_view_test.dart`36项通过；设备verifyDenied、真实选择器取消/选错/同树恢复、2曲/1收藏/1歌单成员/共享队列及重启播放验证通过。未修改导航/主题，无新转场声明；不是全部P0、真机或多提供者通过。


### 2026-10-05：共享设置的错误类型不能阻断本地启动

具体P0阻断：损坏workspace JSON已恢复，但启动并行必读的AppearanceSettings和AudioMixingSettings仍用getString/getBool，错误类型直接引发启动失败。仅改为读取Object并检查原类型，沿已有系统主题/关闭混播默认值，不自动重写原偏好；显式重新保存和真正的OS配置错误仍走原路径。没有修改入口默认值、数据库、音频复制或导航结构。

新增主机测试覆盖bool/int/double/StringList等错误类型、有效legacy Monet保持、默认关闭不误开焦点混播、原值保持、显式保存及OS配置失败可见/恢复；相关7文件57项通过，命令：`flutter test --concurrency=1 test/appearance_test.dart test/audio_mixing_settings_test.dart test/workspace_upgrade_store_test.dart test/workspace_startup_fallback_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。改动范围analyze无问题，APK4010 x64/local opt-in构建成功。模拟器同数据4009失败→4010成功与主题重新保存/重启证据见ANDROID_RUNTIME_REVIEW.md；未将主机焦点断言描述成设备多应用混播或iOS验证。


### 2026-10-05：补齐本地混播设置入口

LocalSettingsPage 在既有播放卡片内接入共享 AudioMixingPreference 和 AudioMixingSettings.instance；成功保存清除旧提示，失败沿卡片内提示。亮/暗、320×700 与200%文字测试检查每个播放设置及错误提示都在卡片中，混播监听对象与共享服务相同；滚动后明确断言电池按钮可点击，继续验证真实失败/重试。

`flutter test --concurrency=1 test/background_playback_preferences_test.dart test/audio_mixing_preference_test.dart test/local_workspace_shell_test.dart`：23项通过。初次测试因新增行后旧按钮离屏导致2项失败，修正滚动定位后通过；不是屏蔽点击警告。`flutter analyze lib/features/local_music/local_settings_page.dart test/background_playback_preferences_test.dart`无问题。APK4011 debug x64/local opt-in构建成功；设备保存/重启见ANDROID_RUNTIME_REVIEW.md。没有改动导航、入口默认值、原件访问或iOS原生实现。


### 2026-10-05：按用户要求调整工作区启动和切换入口

Rust StartupMode增加Online，两种restore都识别；首次Unlock确认事务同时保存online，当前模式/生产者不变，重复确认不覆盖后来偏好。Flutter映射增加online；共享设置记忆关闭写online，开启写rememberLast；简中/繁中/英文说明同步。WorkspaceShell移除全局控件、独立顶栏焦点及顶部padding剥离，保持透明Material、RetainedTabView与双AdaptivePageRoute导航树，模式切换仍解除旧输入焦点。原版设置卡片为唯一模式切换入口。

`cargo test -p baka-core --manifest-path rust/Cargo.toml`60项通过，涵盖首次确认默认在线、lastMode独立、重复确认、localDeferred激活前拒绝网络、旧偏好兼容及任务租约不继承。Windows release和Android双ABI原生构建通过。`flutter test --concurrency=1 test/workspace_service_test.dart test/workspace_version_preference_test.dart test/workspace_preferences_test.dart test/workspace_home_test.dart test/workspace_shell_test.dart test/workspace_startup_coordinator_test.dart test/workspace_online_startup_test.dart test/workspace_application_bootstrap_test.dart test/workspace_startup_fallback_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`83项通过。11个相关Dart文件analyze无问题，APK4012构建通过；正式关于/设置/冷启动证据见ANDROID_RUNTIME_REVIEW.md。测试壳页面的底部背景带避免采样到文字，同时继续检查动画中跨宽度绘制，无露底断言没有放宽。


### 2026-10-05：音乐库正式入口找回旧在线队列

LibraryPage 增加原样式播放队列卡片，openPlayerQueue/PlayerQueuePage 接收可选 initialWorkspace；仅用于面板初始视图，已有在线解锁规则仍控制可见性，显式选择优先于初值。原弹出路由、播放采用、原生草稿持久化和源文件策略保持。简中/繁中/英文入口文案同步。

新增真实 LibraryPage → 原呈现器的回归，覆盖当前歌曲为空、未启用隐藏、启用后在线草稿可达、窄屏亮色/横屏暗色200%文字、关闭后队列/原偏好不变以及音频装载/播放/解析次数不变。原生workspaceRestore每进程只允许一次；夹具最初错误地重复restore，修正为原编辑路径建立非当前草稿，冷启动旧存储恢复另由设备验证。SQLite读取让出真实时间，避免loading帧饿死I/O。旧queue_panel_test仍断言本地歌曲无菜单，按此前已交付共享菜单修正；直接滑动移除继续覆盖未初始化本地库的队列操作。

`flutter test --concurrency=1 test/workspace_queue_panel_test.dart test/library_workspace_test.dart test/library_playlist_actions_test.dart test/queue_panel_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：最终64项通过；6个改动Dart文件analyze无问题，debug x64/local opt-in APK4013构建通过。设备证据见ANDROID_RUNTIME_REVIEW.md。


### 2026-10-05：托管歌词后处理绑定原下载任务

具体P0缺口：下载正文已发布后，普通getLyric仍取得独立Plugin许可；用户取消但仍在线时不会撤销该请求。Rust download_source 增加严格单歌曲参数的lyric分支，沿原taskLease创建一次性插件上下文；歌词补全、getMusicInfo回退、原生解密/解析/增强LRC继续走现有lyric_request，不重取普通许可。RustBridge.getDownloadLyric复用原关联歌词来源和解码，只替换请求所有权，独立于普通播放歌词缓存。DownloadService两处后处理调用沿用同一租约；取消token立即发起原生release，finally注销回调并等待同一Future，避免只能等阻塞请求结束再释放。非托管下载仍走旧路径。

验证：`cargo test -p baka-ffi download_source_tests --manifest-path rust/Cargo.toml`5项通过（包含2项新增），真实原生HTTP正文释放/备用请求禁止、原根保留场景无普通Plugin准入、歌词补全/增强LRC及非法参数/过期租约均覆盖。Windows release构建成功，复制后两份DLL SHA256相同；Android arm64/x64 release与debug x64/local opt-in APK4014构建成功，未覆盖安装或新增设备证明。已有baka-proxy unused变量警告未改动。

`flutter test --concurrency=1 test/workspace_download_lyrics_test.dart test/workspace_download_source_test.dart test/workspace_audio_task_chain_test.dart test/workspace_mv_task_chain_test.dart test/workspace_download_task_owner_test.dart test/download_postprocess_test.dart test/download_workspace_boundaries_test.dart test/download_lyric_ffi_test.dart test/workspace_plugin_calls_test.dart test/imported_lyrics_test.dart`最终21项通过。新增真实服务/HTTP验证已发布音频→歌词正文等待→在线取消→4秒内新任务完成，路径仅audio/lyric/lyric，无旧备用请求/音频重传，原文件字节保持、增强侧车生成、generation2、无警告。初次夹具返回裸LRC触发响应处理错误并访问备用地址；改为合法JSON歌词结果后通过，未修改生产解析迎合夹具。

`flutter test --concurrency=1 test/workspace_download_startup_test.dart test/workspace_audio_download_test.dart test/workspace_mv_download_test.dart test/download_service_test.dart`另7项通过，覆盖下载启动/解析与封面阶段暂停恢复、MV正文撤销及原非托管传输。合计14文件28项Flutter通过。4个相关Dart文件analyze无问题。改动Rust文件单独rustfmt检查；全workspace cargo fmt --check发现已有无关格式差异，未批量重写。verify-security脚本不识别Dart，扫描0文件不能算安全证明；人工核对原根获取、参数验证、一次性上下文、取消释放和结果发布闸门，并以原生/真实FFI回归验证。verify-change辅助检查仍以人工差异/暂存内容为准。

以上是Windows主机回归和Android构建，未新增Android设备取消/恢复请求观测，也不是iOS设备证明。封面派发及侧车/标签最终写入的原生原子发布仍待完成；没有更改UI、导航、Android本地原件访问或默认入口。P0未完成，P1未启动。


### 2026-10-05：托管封面传输与侧车/标签原子提交

具体冻结P0缺口是封面仍由Dart派发，以及侧车/标签准入检查与最终文件替换之间的撤销竞态。新增严格__downloadPostprocess封装，托管cover/sidecar/tags沿原taskLease调用。Rust封面传输持有原根followup准入，取消终止正文；跨源重定向去除认证/cookie，累计和声明长度均限制10MiB，类型与签名检查。侧车同目录临时文件、flush/sync及root.publish最终rename；标签复用事务写入器，准备在策略锁外，源文件检查和最终替换在锁内。WebP转JPEG移入Rust并限制解码及转换后大小。非托管兼容路径保持，Android本地索引/播放未增加音乐复制。

Windows release构建成功（6m07s），加载用DLL与release产物SHA256均为B3CF9600A7231D875F200F4DE92D91CFB8F1D2F2C4194DBDE7C2463D82B2DDFE。`flutter analyze lib/download/download_postprocess.dart test/workspace_download_postprocess_test.dart`无问题。

`flutter test --concurrency=1 test/workspace_download_postprocess_test.dart test/workspace_download_lyrics_test.dart test/workspace_download_source_test.dart test/workspace_audio_task_chain_test.dart test/workspace_mv_task_chain_test.dart test/workspace_download_task_owner_test.dart test/download_postprocess_test.dart test/download_workspace_boundaries_test.dart test/download_lyric_ffi_test.dart test/workspace_plugin_calls_test.dart test/imported_lyrics_test.dart test/download_tags_ffi_test.dart test/workspace_download_startup_test.dart test/workspace_audio_download_test.dart test/workspace_mv_download_test.dart test/download_service_test.dart`：16文件31项通过。新增真实服务/HTTP/FFI测试在禁止Dart HttpClient的zone内，验证已发布FLAC→封面正文等待→在线取消→4秒内新generation完成，音频只下载一次、旧侧车未发布、重试侧车和嵌入标签完成、无警告/临时文件。既有歌词、音频/MV、任务所有权、旧非托管下载及标签失败保护同时通过。

原生测试覆盖响应正文取消、跨源凭据去除、声明/流式大小及类型限制、非法/失效根、切回在线后旧根仍拒绝、提交前撤销保留MP3/FLAC及原LRC、临时文件清理、合法嵌入标签/歌词/封面和WebP转码。测试服务器最初在发送响应头后立即销毁TCP连接，引起Windows偶发10054；修正为等待客户端拒绝/关闭，未增加生产请求重试以掩盖夹具竞态。

安全/变更检查沿verify-security、verify-change技能并人工核对派发/提交边界；扫描脚本不识别Dart（0文件），不能把其通过当作安全证明。无导航/主题变化；既有baka-proxy unused变量和测试video helper警告未改动。原子保证按单文件，不是音频标签/LRC整体事务。设备请求观测、默认发行、P0其他门槛继续待验，P1未启动。


原生最终结果：`cargo test -p baka-ffi download_ --manifest-path rust/Cargo.toml`55项通过；同一已编译测试程序再次单独运行download_postprocess，6项通过。改动Rust模块rustfmt --check与git diff --check通过。以上均为主机结果，不能代替Android设备隔离/请求观测。

Android arm64/x64 release构建成功（10m41s，包含等待构建锁），未覆盖安装或新增设备请求证据。

Debug x64/local opt-in APK4015构建成功（136.3s）。原JNI与Gradle merged库字节一致；对原JNI使用同一NDK llvm-strip --strip-unneeded后，与Gradle stripped产物字节一致；APK中x86_64库与该stripped产物字节一致。APK库经剥离调试符号，不能直接要求与未剥离JNI哈希相同。未安装或新增设备请求验证。Gradle提示已有package_info_plus KGP后续迁移警告，未扩展本修复范围。


### 2026-10-07：本地列表与在线共享样式

阻断的具体 P0 条件是本地歌曲/歌单的产品一致性与来源操作可用性。MusicTrackTile 支持本地 artwork/subtitle/menu 插槽及不可播放行；在线默认行为保持。LibraryPlaylistCard 从在线音乐库原组件提取，本地普通歌单共用卡片、48 图标、标题/歌曲数及整行点击。收藏和加入歌单放入歌曲更多菜单；歌单更多菜单保留打开、重命名和确认删除。音乐来源卡片使用纵向 MiuixArrowPreference，设置删除重复入口及无用回调。来源失联/权限/缺失提示保留并优先可见，解析工程状态不再占副标题。Rust 来源、扫描、授权、播放及队列规则未改变，没有音乐复制回退。

设备：Android15/API35 x86_64 模拟器 APK4016 已检查来源卡片、设置入口移除、实际新建空歌单卡片。独立调试 profile 外部存储不可达，选择器为空，本轮非空歌曲列表、重新扫描与出声设备证据未新增。临时用户及原测试音频清理；旧 iptables/ip6tables 计数链在模拟器重启后已不存在，未修改其他规则；主用户偏好前后比较未变化。Halcyon未运行。主机验证结果补于下方，P0仍未闭合、P1未开始。


验证：13 文件组合回归 120 项通过（local_track_list、albums、artists、folders、playlists、music_view、source_browser、workspace_shell、background_playback_preferences、library_playlist_actions 及三个导航守卫）；新增歌单菜单重命名/删除确认测试另 1 项通过，共 121 项主机用例。320 窄屏、横屏、明暗、200% 字体及本地/在线歌曲行高度/文字样式对比通过。定向 flutter analyze 无问题，git diff --check 通过。最终 `flutter build apk --debug --target-platform android-x64 --build-number=4016 --dart-define=BAKA_LOCAL_STARTUP=true --dart-define=BAKA_STARTUP_TRACE=true` 成功（增量23.8s），已覆盖安装并冷启动。既有 package_info_plus KGP 迁移提示未扩展本轮范围。上述结果不代替未取得的非空列表、原件重新扫描/出声或真机验收。

## 2026-10-07：详情页使用在线实现

用户指出先前只共用歌曲行与歌单卡片，详情页仍是“小标题＋表单＋列表”的另一套布局。本轮关闭工作包 2 的这一产品整合断点：本地普通歌单、我喜欢、专辑、艺术家、文件夹详情直接构造原版 `CollectionView`，在线与本地共同使用 `CollectionPageFrame`。共用封面大图/色调、折叠工具栏、播放全部、搜索、懒加载歌曲视口、滚动锚点、CurrentTrackLocator 与 FloatingPlayer；不复制另一份本地详情头部。歌单名称弹窗从在线音乐库提取为 LibraryPlaylistEditor，两侧使用同一个编辑器。详情页独立 AdaptivePageRoute，返回后保留列表/创建草稿。

本地适配器仍负责调用原生有界查询、原始 trackId/assetId、来源可用性检查、整单播放确认与迟到结果撤销。封面只异步解析本地缓存 URI，不阻塞歌曲浏览/编辑，读取失败仍可听歌；本次不复制音频、不改 Rust 身份/队列/权限规则。在线下载操作仅在线显示。分类搜索仍筛选当前已加载页（我喜欢仍走原生跨来源搜索）；曲目原生分页尚保留，不将当前页冒称完整搜索结果或 P0 完成。

共享页面建立自己的 Miuix 弹窗作用域和宿主，避免重命名弹窗绘制到已被覆盖的根页。主机回归覆盖四种详情的明暗、横竖屏、真实共享悬浮球出现、滚动后定位当前本地曲目；保留来源离线/整单取消/返回后迟到播放撤销、重命名删除、200% 字体与转场测试。主机覆盖与模拟器视觉检查分别记录，不替代后台出声、锁屏、外置卷和 P0 冻结矩阵设备验收。

本轮验证：两批主机回归 79 + 75 = 154 项通过；最后将本地歌单的重命名/删除并入共享「更多操作」、禁用空歌单整单播放后，相关 63 项再次通过。包含导航要求的 app_page_transitions_test.dart、secondary_navigation_test.dart、adaptive_detail_workspace_transition_test.dart，覆盖中间 push/pop 帧及手势取消/完成；这些是主机证据。变更相关目录 flutter analyze 无问题；全仓分析只有 third_party/just_audio 既有 7 条 use_super_parameters 信息，无本轮错误。格式与 git diff --check 通过。

UI 设备验收 debug APK build 4018（android-x64、BAKA_LOCAL_STARTUP/BAKA_STARTUP_TRACE=true）构建成功、安装后核对版本并冷启动。Android 15/API 35 模拟器上创建自有临时空歌单→共享大图详情→统一更多菜单→共享重命名弹窗→取消→确认删除→返回列表，已截图检查，临时歌单已清除。设备图保存在忽略目录 artifacts/local-p0-runtime/shared-detail-*4018.png/xml，不进入 Git。模拟器这次只证明空歌单与弹窗/返回流程；非空分类、悬浮球和定位目前有主机测试证据，没有冒称该设备已播放/验证所有分类。P0 未闭合，P1 未启动。

收尾发现未标记专辑的 displayAlbum 为空时曾错误回退到「我喜欢」，已改为「未知专辑」，补充独立回归；详情明暗/横竖屏测试同时设置系统亮度，覆盖实际 Miuix 主题。该文件最终 17 项通过，本轮不重复计数的主机用例总数为 155。

最终源码 debug APK build 4019 构建成功，安装后核对 versionCode 并冷启动；4018 的详情/弹窗截图证明范围如上，未知专辑回退由新增主机测试验证。签名提交首次被本机 1Password 签名程序以 failed to fill whole buffer 拒绝；随后使用 Windows SSH 签名通道成功完成本次原子提交，签名校验通过，未推送。

## 2026-10-07：移除音乐库重复队列入口

按用户要求删除在线音乐库顶部的「播放队列」卡片。歌曲播放、队列面板与 minibar 原有队列入口保留；移除页面入口不清除已保存队列、不触发自动播放。旧文档中该卡片的设备记录属于历史实现，不能再作为当前入口说明。


## 2026-10-07 普通 Android 本地启动 / 五次开启在线

原因：main.dart 的编译开关无参数默认 false，普通 APK 绕过工作区入口。当前无参数 Android 默认本地工作区入口，显式编译覆盖与桌面原入口保留；关于版本手势从七次改为五次。Rust 已保存策略不变，不迁移或重置开启状态、记忆偏好与队列。开启确认不切当前会话；开启后默认在线、设置内可自由切换和选择记住上次。

验证：flutter test --concurrency=1 的 workspace_version_preference / workspace_service / workspace_preferences / workspace_home / workspace_startup 共 39 项通过；app_page_transitions / secondary_navigation / adaptive_detail_workspace_transition 共 23 项通过；main.dart、版本控件及对应测试 analyze 无问题。flutter build apk --debug --target-platform android-x64 --build-number=4020 无 BAKA_LOCAL_STARTUP 参数构建成功。

设备证据：MuMu Android15/API35 x86_64，覆盖安装保留原用户，并新建独立全新测试用户。首次普通启动本地听听（local-default-fresh4020）；锁定设置无工作区卡；五次版本点击出现开启确认（local-default-five-confirm4020）；确认后仍本地；设置卡切在线，再从在线设置切回本地；强停冷启动默认在线（local-default-unlocked-restart4020）。在线 Library 首屏无“播放队列”卡（local-default-online-library4020），minibar 与既有队列功能未改。截图/XML及测试日志在忽略目录 artifacts/local-p0-runtime。完成后返回原用户并移除本轮测试用户，不清原用户数据。仅为上述启动与界面流程证明，不是音频/真机/全 P0 证明。


## 2026-10-08：目录扫描尊重 .nomedia

- 问题：Android SAF 原适配器枚举所有子目录和非目录条目，没有处理 `.nomedia` / `.thumbnails`。因此 56 首音乐的文件夹可能显示 111 项检查；图片会接受检查并被 Rust 跳过，不能据此断言图片已成为歌曲。没有获取用户原目录清单，不宣称已精确归因全部 55 项。
- 修复：Android 游标先分步检查完整目录，找到 `.nomedia` 就关闭/跳过，不下发早于标记的文件；隐藏子目录不入待遍历队列。Rust 路径扫描同样在根目录和递归下降前检查标记、排除隐藏子目录。暂停/取消、序号重放、原文件读取与 Rust 音频识别保留。
- 主机：`cargo test --manifest-path rust/Cargo.toml -p baka-local-library`，62 项通过；Android `:app:testDebugUnitTest` 的目录 gate 3 项与格式过滤 4 项通过；Flutter 文档树、真实原生树、路径扫描和控制器 4 文件 13 项通过，含跨步预检空批次不打开音频文件。
- 普通 debug x86_64 APK 4025 构建、安装成功（Android15/API35 模拟器）。尝试隔离测试用户与自建目录：56 个 WAV、隐藏缩略图目录 54 个图片占位及一个 WAV、带 `.nomedia` 的普通目录一个 WAV；系统目录选择流程未完成，因此没有本次设备歌曲数量证明。已切回原用户、移除临时用户；模拟器共享存储中遗留的自建目录逐文件校验 114 项内容一致后清理，不清除原用户应用数据或其他媒体。本提交不替代多提供者/真机全矩阵。

### 2026-10-08：本地历史与继续听封面

成功播放后以已解析曲目记录历史，持久化标题、艺术家、专辑、封面及原 assetId。旧历史和保留队列缺少封面时，共享曲目行及首页按原始 asset/track 配对补取封面；来源不可用则保留占位，不复制音频。最近播放详情显示“最近听过的歌曲”，不展示内部平台标识。

验证：local_library_overview_test、local_listen_recovery_test 及三项导航守卫共 28 测试通过；针对修改文件 analyze 无问题。当前仅主机验证，实际已有歌曲的模拟器视觉结果另行记录。


### 2026-10-08：本地歌曲菜单、返回守卫与音质信息

- 本地歌曲和普通歌单成员直接复用在线歌曲菜单，补齐原文件名 ID、作者与专辑入口、收藏/加入歌单/下一首/歌词等操作；保留歌单成员上移、下移、移除。共享快捷动作文字和图标都可点击。Rust `trackDetails` 返回精确来源/曲目/专辑候选身份，已保存的信息离线可读；菜单才按授权补取旧索引缺少的元数据。
- 替换旧窗口式下拉菜单路径，补上异步读取的所属路由守卫；页面已经返回时不创建迟到的孤立 sheet。sheet 完成回调通过所属路由 isActive 检查，避免 Navigator 刷新前 isCurrent 暂为 false 丢弃动作。未取得改动前用户黑屏的设备复现，不能把推测的内部原因写成已确认根因。
- Rust Lofty 的实际容器/编码属性接入 HR/SQ/HQ/标准分级及原文件名、平均码率持久化；第二次编码识别共用原读取预算。M4A、压缩 WAV/AIFF 与 WavPack hybrid 保守处理，无法识别则未分级。Flutter 共享歌曲行展示等级；本地播放器增加只读文件音质入口和现有输出诊断。规则与参考差异见 DESIGN.md 当日补充。
- 主机：`cargo test --manifest-path rust/Cargo.toml -p baka-local-library` 63 项通过；`cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib` 52 项通过。13 个 Flutter 文件合计 106 项通过，包含真实 FLAC 原件索引/身份/作者/专辑跳转以及三个规定导航守卫。真实本地歌单更多菜单的 Android 预测返回完成/取消覆盖浅深色、横竖屏，检查首帧和中间帧；另有离开页面后迟到信息不得弹菜单的测试。修改文件 analyze 及最后复核结果见本轮日志。
- 质量检查：Rust local_library 目录检查没有错误，4 个既有/增长后的文件长度警告（metadata.rs 也已超过 500 行）；这是可维护性提示，不宣称全仓质量无问题。未扩展到解析器拆分或 P1。
- Android：重新构建 arm64/x86_64 Rust 原生库后打包普通 debug x86_64 APK 4026，安装到 Android 15/API35 MuMu 模拟器，保留原用户数据。通过系统树授权直接读取 Download/BakaSongMenuQA-20261008 的自建 Original fixture.flac；扫描 1 首、播放原件，确认首页继续听/最近播放和最近播放详情的封面，详情文案“最近听过的歌曲”，菜单实际文件名与 24 bit/96 kHz HR、作者共享详情、系统返回后详情持续显示。截图/XML/日志在忽略目录 artifacts/local-p0-runtime。
- 设备证据边界：边缘滑动注入未触发系统返回，因此不能算模拟器/真机侧滑完成与取消验证；该部分本轮只有主机预测返回证据。设备未跑全 P0 矩阵。自建一首测试原件与其曲库记录保留供检查，没有清应用数据、修改用户媒体或把原音乐复制到应用存储；封面缓存与索引属于原有政策允许范围。

本地历史封面修复提交为 2afebe8；本段菜单/原生元数据/音质与相关回归属于本提交。P0 仍需冻结矩阵中的设备与升级验证，未启动 P1。


### 2026-10-08：共享 A–Z 导航与列表去分页控件

- 实现原生整结果 BrowseIndex、按资产身份 MetadataByIds 和复用 baka_collection_order ABI 的拼音排序；输入与结果设置 50,000 项/8 MiB 界限，保留来源可用性和成员原始位置。
- 新增 AlphabeticRail / AlphabeticListView，接入本地歌曲、分类、歌单，在线共享详情、音乐库歌单、搜索及队列。普通列表由用户选择名称排序；队列仅定位不重排。移除本地歌单/分类/歌曲手动分页按钮，连续滚动与下拉刷新；分类封面行、详情播放器/定位沿用共享组件。
- 字母横竖屏策略、语言限制、元数据加载差异、原件政策见 DESIGN.md 当日补充。紧凑索引不等于下载音频、在线提供者全库数据库或预读全部封面。
- 主机：22 文件组合回归 205 项通过；追加保存排序完整加载、真实提供者大集合与三个导航守卫 7 文件 51 项通过；字母行高/短视口/200% 字体/合并拖动和队列回归 5 文件 62 项通过。Rust 曲库 65 项、FFI 本地模块 52 项与 collection_order 2 项通过。最后定向分析和设备结果在完成后补记。
- 修正折叠屏搜索测试的旧导航预期：书本姿态的 700×840 单个内容分屏按当前策略显示底部导航，继续验证搜索状态保留与控件不覆盖铰链；未改动壳层导航策略。

- 最终验证：22 个 Flutter 文件 207 项全部通过（包含新增 5 个字母索引用例、队列顺序保持及三个导航守卫）；最终定向 flutter analyze 无问题，git diff --check 通过。追加全宽封面回归 7 文件 64 项通过，与组合回归重叠。Rust 质量扫描 0 错误、3 个已有大文件长度警告与长行提示；Dart 以官方 analyzer 检查，不把不支持 Dart 的辅助扫描当作通过证明。
- 最终 Android：arm64/x86_64 原生库构建成功，普通 `flutter build apk --debug --target-platform android-x64 --build-number=4027` 成功，保留数据覆盖安装；流式安装首次失败后采用 --no-streaming 安装成功。Android15/API35 MuMu 检查本地音乐页完整字母、不裁切、不显示翻页按钮、专辑封面列表、全宽共享详情/原悬浮播放器及短横屏仅显示匹配字母；恢复原旋转设置。只使用既有自建 1 首 FLAC 测试原件，本轮不增加/复制音乐，不以 1 首设备数据宣称大曲库性能或设备跨页验收。跨第 125 首定位属于主机回归证据，在线真实提供者与真机性能仍待验。截图/XML保存在忽略目录 artifacts/local-p0-runtime/alphabetic-verified-*，不提交设备诊断。
- P0 发布矩阵仍未闭合；本轮不启动 P1，不把 UI 增量或测试数量当作总进度比例。


## 2026-10-08：音乐库“我喜欢”数量修复

- 根因：本地根音乐库调用共享 `LibraryOverviewSections` 时没有传入 `favoriteCount`，也未订阅收藏变化；共享卡片因此省略数量。
- Rust 新增 `favorite_count` SQL 聚合和 `favoriteCount` FFI 命令，以收藏列表相同的曲目/资产身份计数，包含离线来源及缺失原件，不加载全量元数据。Flutter 接入共享卡片、收藏 revision、手动刷新及失败重试；请求代际/服务身份/生命周期保护避免旧响应覆盖新值，读取失败保留上次成功数量。
- 主机验证：`cargo test --manifest-path rust/Cargo.toml -p baka-local-library` 65 项，`cargo test --manifest-path rust/Cargo.toml -p baka-ffi local_library --lib` 52 项；`flutter test test/local_library_service_test.dart test/local_playlists_page_test.dart test/local_library_overview_test.dart test/library_playlist_actions_test.dart` 50 项通过，四个变更 Dart 文件分析无问题。覆盖真实 FFI 的 0/增加/重复收藏/取消/离线来源，以及共享卡片的 0 首、revision 更新、乱序响应和失败重试。
- Android 两种 ABI 构建通过，普通 x64 debug APK 4028 在 Android15/API35 MuMu 模拟器保留数据安装。既有自建原件验证 0 首 → 收藏后 1 首 → 取消后 0 首，重启后 1 首保持；未新增或复制音乐。测试收藏状态已恢复。截图/XML 保留在忽略目录 `artifacts/local-p0-runtime/favorite-count-{zero,one-live,zero-final,one-restart}.*`。
- 独立待定位：第一次点击收藏关闭菜单后立即发送系统返回、再点音乐库，Activity 前台出现空白，强停重启恢复；证据 `favorite-count-current.png` 和日志已保存。后续收藏/取消正常返回音乐库未复现，不能据此宣称系统返回问题关闭；不属于计数修复完成范围。


## 2026-10-08：共享返回链路空白页与本地歌单键盘修复

- P0 用户路径：歌曲更多菜单返回、收藏动作关闭菜单后继续返回、普通歌单/收藏详情的歌曲菜单返回、创建歌单输入/返回，以及同类共享弹层。阻断条件是基础路由被误移除或编辑器不可见；本次不扩展 P1。
- 共同根因：`WorkspaceShell` 的 `NavigatorPopHandler` 把“子导航可处理返回”（也包括被 PopScope 拦截的基础页）当作可以强制 `pop`，绕过弹层/本地标签的拦截后移除基础路由。`AdaptiveDetailWorkspace` 的返回转发也使用强制 pop。两处统一用 `maybePop` 尊重子路由的返回规则；显式确认的弹层操作仍只关闭其自己的弹层。
- 本地标签返回从与弹层竞争的 PopScope 改为 LocalHistoryEntry：先关闭菜单/编辑器，再返回详情/标签，基础工作区保留。共享 `AdaptiveOverlayDialog` 在可见时拦截返回并调用对应关闭回调，不穿透到页或标签。
- 键盘根因：本地音乐库强制建立自己的弹层根，宿主位于已经扣掉 IME 的内容区；对话框再扣一次。`LocalWorkspaceShell` 提供全窗口 Miuix 宿主，音乐库优先继承该宿主，独立页面保留自身宿主。共享 `CollectionPageFrame` 对照测试原本正确，因此不改其布局，只新增防回归覆盖。
- 旧代码对照：恢复工作区强制 pop 后，新增基础路由 veto 测试失败、页面丢失；恢复本地强制弹层根后，300px IME 对照实际上移约 496px，测试失败。最终代码生产层级测试恰好上移 300px。证据为忽略目录 `artifacts/local-p0-runtime/blank-return-before-proof.txt`、`blank-return-before-local-ime.txt`。
- 主机验证：11 文件共 124 个 Flutter 测试通过（含三个导航守卫、独立工作区、详情区、真实本地嵌套歌单/编辑器、共享设置弹层、版本确认及关于页）。新用例覆盖横竖屏/浅深色、普通返回、预测返回取消/完成、首帧与中间帧、0/300px IME、短屏及已保留草稿；变更 Dart 分析无问题。命令和输出见 `blank-return-full.txt`、`blank-return-analyze.txt`。
- Android15/API35 MuMu 普通 x64 APK 4030 保留数据安装：歌曲菜单返回后歌曲页可见、下一次返回首页；创建歌单输入后两次系统返回仍在音乐库；新建自有 QA 歌单加入既有原件、歌曲菜单返回仍在详情，收藏动作关闭菜单后返回音乐库；收藏详情菜单返回保留详情；删除确认框系统返回保留详情。自有测试歌单已删除、收藏恢复 0 首，未新增或复制音乐。截图/XML 保存为 `blank-return-*.{png,xml}`，最终代码 APK 4031 保留数据更新。
- 验证边界：该模拟器当前唯一输入法虽报告输入已开启，但窗口没有可见软键盘/IME inset，不能将输入截图当作真实软键盘避让证明；临时硬键盘显示设置已恢复。键盘避让有生产层级主机证据，真实输入法/设备视觉验证仍待补。设备预测侧滑取消/完成也不以主机注入代替。此次修复关闭已复现的空基础导航路径，不宣称所有提供者、所有设备和完整 P0 发布矩阵完成。


## 2026-10-08：桌面歌词全应用初始化、通知操作与样式保存

- P0 用户路径：本地或在线设置开启桌面歌词 → 悬浮歌词调节背景透明度/锁定 → 通知栏解锁/关闭/开启 → 重启恢复样式。该能力属于全应用播放服务，不随工作区分配实例或独立偏好。
- 根因：Android 默认本地启动在 `application.activateStartup()` 后提前 return，跳过桌面歌词初始化。通知动作回调因此为空，悬浮窗回传的样式 patch 也未连接 SharedPreferences；原先可空的写入会无声跳过。本地设置同时遗漏了共享桌面歌词卡片。
- 修复：恢复播放后、激活工作区前等待全局服务初始化，两种启动入口均经过此步骤；本地设置直接使用已有 `DesktopLyricPreferences`。服务初始化用同一 Future 去重，设置写入先等待初始化，并检查偏好写入结果，不再把未连接存储当作保存成功。
- 保留通知的既有交互：锁定时点击先解锁并继续显示；启用时点击关闭；关闭时点击开启且不沿用旧锁。锁定可从悬浮歌词控制或设置卡片操作。没有改变本地/在线队列和在线开启政策。
- 主机验证：`flutter test` 的 desktop_lyric_service、desktop_lyric_lock_persistence、desktop_lyric_custom_colors、desktop_lyrics、desktop_lyric_layout、desktop_lyric_drag、desktop_lyric_motion、media_notification、startup_tasks 九文件 34 项通过；四个变更 Dart 文件 `flutter analyze` 无问题。新增真实服务测试使用真实 BakaAudioHandler 和偏好存储、模拟原生 channel，覆盖初始化去重、通知接线、锁定/解锁、并发透明度写入/关闭、偏好重载、关闭状态下编辑不请求悬浮权限；启动位置/共享卡片另有源码接线守卫。没有修改页面转场或导航。
- Android15/API35 MuMu 普通 x64 APK4032 保留数据安装。实际设置开启与悬浮控制锁定成功，系统媒体卡片依次显示“桌面歌词：锁定→启用→关闭→启用”。背景滑杆由 0 改至约 53%，强停冷启动后面板仍显示 53；在线工作区同一通知动作可开启，两侧共享设置入口均可见。证据保留在忽略目录 `artifacts/local-p0-runtime/desktop-lyrics-*`。测试后恢复歌词关闭、未锁定、原透明度 0 和本地工作区，未复制音乐或清除数据。
- 验证边界：设备使用既有自建原文件及暂停的媒体会话，验证的是桌面歌词控制/存储/工作区接线；不将其等同于真实在线音源歌词、厂商真机后台保活或完整 P0 发布矩阵验证。P1 未启动。


## 2026-10-08：文件音质信息与共享菜单视觉统一

- 用户问题：更多菜单将“文件音质：无损”和 M4A、ALAC、位深、采样率、码率拼成普通禁用行，信息挤在一起、文字灰暗，与共享背景不协调。播放器音质详情同样直接绘制标签/参数，且重复“文件音质”标题。
- 改为共享 `TrackFileQualityCard`：音质等级为主要信息，格式/编码/位深/采样率/码率使用标签与数值层级，随可用宽度自动换行。使用应用 `surfaceContainer` / `onSurface` / `onSurfaceVariant`，不采用禁用操作透明度；不添加选框、按钮或技术性解释。歌曲菜单的信息区与播放器文件音质详情使用同一个组件及结构化元数据。
- 共享动作菜单支持独立 footer，并映射已有 Miuix 容器/辅助文字色，避免继承沉浸播放器的深色 Material 颜色；没有改变返回路由、收藏和歌单操作。新增文案包含英文与繁体中文。
- 验证：`track_file_quality_test`、`track_quality_picker_test`、三个导航守卫合计 36 项通过，`local_track_actions_test` 9 项通过，变更 Dart 分析无问题。覆盖浅/深色、320px 窄屏、2 倍字号、主要文字对比度、加载/缺失信息，以及沉浸播放器下菜单仍使用应用主题。扩展信息使菜单产生滚动后，测试在 ensureVisible 后等待绘制，再点击顶部操作；未忽略命中失败。
- Android15/API35 MuMu 普通 x64 APK4034 保留数据安装，实际检查 ALAC 24 bit / 48.0 kHz / 950 kbps 的播放器音质详情和歌曲菜单信息区：字段分组、自然换行、所有内容可滚动到达，系统返回仍显示播放器。截图/XML 位于忽略目录 `artifacts/local-p0-runtime/quality-redesign-*`。深色/大字号此处为主机证据，未冒充设备验证。


## 2026-10-08：本地音质弹层采用方案一，菜单恢复列表样式

- 用户最终决定采用方案一：文件音质样式保持，声道卡片在下方；删去重复的“音源”“当前播放”“技术信息”和一般性听感说明。此前 736ec5b 将信息区同时用于歌曲菜单的设计已被该决定取代，歌曲菜单恢复原列表行和图标。
- `LocalTrackQualityDetails` 使用同一次本地文件元数据读取展示等级、参数与声道；声道卡片主标题为单声道/立体声/多声道，下方显示原文件声道数量，不重复编码名称。未获取声道时不猜测，读取失败显示文件信息暂不可用。保持现有文件参数信息区布局、应用主题和共享自适应弹层。
- 本地入口不再构造 `AudioPlaybackDetails` 或轮询系统输出；在线音质选项及其播放详情不受影响。共享菜单移除本次引入的 footer 扩展，回到原版列表样式。
- 主机验证：`flutter test` 的 track_file_quality、track_quality_picker、audio_playback_details、local_track_actions，以及三个导航守卫合计 54 项通过；8 个变更 Dart 文件分析无问题。覆盖浅/深主题、320px 窄屏、2 倍字号、文件音质在声道上方、1/2/6 声道及缺失声道、失败读取、去除重复栏目、原菜单操作和在线详情回归。输出保留在忽略目录 `artifacts/local-p0-runtime/local-quality-simple-*`。
- Android15/API35 MuMu 普通 x64 APK4035 保留数据安装，实际检查暂停/尚未恢复解码状态下的 ALAC 文件：文件等级与 M4A / ALAC / 24 bit / 48.0 kHz / 950 kbps 参数正常显示，下面直接显示立体声 / 2 声道，没有音源、当前播放或技术信息；无需播放或轮询输出即可读取文件声道。歌曲菜单的文件音质恢复原版列表行，音质弹层系统返回回到播放器。截图/XML 为 `local-quality-simple-sheet`、`local-quality-simple-menu-row`、`local-quality-simple-return`；设备证据仅覆盖该模拟器浅色主题，深色、大字号与多声道为主机验证。


## 2026-10-08：A–Z 入口收敛与共享详情列表边界

- 用户指定：在线搜索和在线音乐库概览去掉 A–Z 功能及预留区；通用歌单仅按歌曲名称排序时启用，侧栏位于歌曲列表右侧。本地音乐页、歌曲、专辑、艺术家、文件夹分类保留当前索引。
- 搜索移除整结果 A–Z 包装及额外排序/拉取循环，保留提供者原结果顺序。在线音乐库恢复普通懒列表，标题、收藏/历史/统计和歌单不再被索引压窄。
- `CollectionView` 仅在 title 排序、歌曲模式且非重排编辑时显示索引。封面、介绍、工具栏和筛选保持正常宽度；歌曲行仅在索引有效且显示时预留 30px。工具栏提供显示/隐藏字母索引，排序状态不随隐藏改变。移除详情页外侧快速启用按钮、作者排序的字母栏及在线专辑模式的额外 A–Z 拉取。
- 新增 `CollectionListRail` 测量歌曲 sliver 实际绘制范围，结合工具栏与播放器避让得到索引上下边界；横向使用歌曲列表相同的 boundedContentPadding，宽屏索引跟随居中列表。滚动/布局改变后更新测量，窗口变化先隐藏旧边界再使用新边界。复用原 AlphabeticRail 点按/拖动与拼音索引，不更改原生排序逻辑。
- 本地分类入口保持既有实现；已按名称排序的本地歌曲详情显式声明 title。普通本地歌单详情通过共享排序工具栏在默认/名称排序间切换，重新读取原成员恢复默认顺序，不改数据库成员顺序。
- 主机验证：14 文件 110 项通过，包含新增 7 个几何/模式测试、在线搜索与音乐库无索引断言、现有中文排序/拖动、本地共享详情、搜索选择、详情宽屏/横屏与三个导航守卫；追加几何测试验证点击 Z 跳到第 50 首也通过。10 个变更 Dart 文件分析无问题。证据位于忽略目录 `artifacts/local-p0-runtime/alphabetic-scope-*`。不累加测试次数为 P0 完成比例，完整发布门槛与在线真实提供者设备证据仍待闭合。

- 设备验证：Android15/API35 MuMu 普通 x64 APK4036 保留数据安装。在线音乐库概览、QQ 搜索实际结果均无字母栏或预留区；最近播放 42 首的共享详情在默认/作者排序下无索引，名称排序后索引从首个歌曲行开始、贴列表右边，封面和工具栏保持原宽度。隐藏索引后歌曲行恢复完整宽度且顺序不变；切回默认并系统返回正常。测试期间未触发播放或复制音乐；工作区恢复截图未能稳定取得，不计入验证结果。截图/XML 为 alphabetic-scope-online-results、alphabetic-scope-title-detail、alphabetic-scope-title-hidden、alphabetic-scope-artist-detail、alphabetic-scope-return-library；设备证据限该模拟器浅色竖屏，深色、横屏/宽屏及字母定位为主机测试，不代替 P0 完整设备矩阵。

## 2026-10-08：音乐库歌单空状态纠正

- 在线音乐库懒加载歌单时，共享头部不再把未传入的卡片误判为没有歌单；显式传入真实歌单数量，只有数量为零才显示创建提示。本地页面仍按已有卡片判断。
- 保留歌单标题下方 10px 与卡片间 10px 留白；新增真实 SQLite 歌单回归，检查已有歌单时提示消失、标题到首张卡片的间距。
- 验证：library_playlist_actions_test 10 项通过，覆盖真实已有歌单与浅/深主题空歌单提示、标题间距和操作回归；3 个变更 Dart 文件分析无问题，diff 检查通过。普通 x64 调试包4037 构建成功并保留数据安装到模拟器；本修复的页面判断/间距证据来自主机测试，未追加设备截图验收。

## 2026-10-11：启动恢复实际播放队列与歌曲断点

本次修正 P0 工作包 4 的重启数据保持问题：原 Rust workspaceRestore 无条件以本地草稿为实际队列，Flutter 随后把恢复位置设为零，导致在线收听上下文丢失，并可能在暂停／后台保存时把已有本地进度覆盖为零。

- Rust 继续拥有选择与恢复规则。新增独立 `player.queue.owner.v1` 元数据，只记实际播放队列所属侧，不跟随页面切换；本地／在线队列仍分别保存到原键，没有合并、复制或静默迁移。串行保存先写队列后写所属侧，失败保持后续重试；不宣称多个 SharedPreferences 键具备跨键事务。
- 重启优先恢复已保存的实际队列所属侧、当前下标、随机／循环和歌曲断点；旧安装没有所属侧元数据，或元数据损坏／版本不支持时，按已恢复的启动目标选择草稿。在线未解锁仍采用本地，旧在线草稿保留。已解锁时在线草稿可以在本地停驻启动阶段静默恢复，但不加载音源、不请求提供者、不自动播放；实际播放仍受现有网络准入约束。
- Flutter 只接收 Rust 的 resumePositionMs 并接入现有进度读数、继续播放及保存链路，不再人为清零。两侧显式点选另一首歌曲和完整播放结束后的归零规则不变；工作区页面切换不会改换实际播放队列。不改变未来在线／记住上次的页面启动偏好。

验证（主机）：Rust `cargo test --manifest-path rust/Cargo.toml -p baka-ffi workspace_queues --lib` 14 项、`cargo test --manifest-path rust/Cargo.toml -p baka-ffi playback_queue --lib` 13 项通过；包含所属侧＋断点保存／重启往返、已解锁但网络停驻、旧档／损坏元数据和锁定入口。`cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功，并更新忽略的 Windows 测试 DLL，默认 features 未开启原生歌词渲染。原生测试仅有 video_download 中既有两项未使用测试辅助函数警告。

Flutter 第一组 `flutter test --no-pub test/workspace_queue_startup_test.dart test/workspace_queue_drafts_test.dart test/playback_state_persistence_test.dart test/local_listen_recovery_test.dart test/workspace_queue_panel_test.dart` 14 项通过：新增真实 FFI＋PlayerService 启动用例验证在线第二首 42 秒、随机／循环、暂停前无解析／加载／自动播放、启动后保存不清零、在线激活仍不播放、明确继续加载 42 秒并保存到 57 秒，且本地原档不变。第二组启动协调／失败回退／播放绑定／偏好／播放器生命周期／本地播放／模式控件 7 文件 27 项通过。扩展测试命令最初误包含不存在的 local_playback_intent_test，移除错误路径后整组重新通过；队列面板夹具的远程封面有预期 HTTP 400 日志，不影响断言。5 个变更 Dart 文件分析无问题；Dart 格式、cargo fmt 检查与 git diff --check 通过。

收尾追加兼容回归：`flutter test --no-pub test/playback_restore_test.dart test/android_local_music_legacy_startup_test.dart` 2 项通过，保留原非托管恢复与历史入口策略。本次合计 Rust 27 项、Flutter 43 项通过，不重复累加重跑次数。

本提交未构建／安装新的 Android APK，也未新增真机或模拟器冷启动证据；已被旧版本写成零的历史断点无法凭空恢复。完整新装／升级／播放／重启、后台／中断、外置卷与请求观测仍按 P0 冻结矩阵待验，P0 未闭合。

## 2026-10-11：本地播放列表与详情封面闪烁修复

对应现有 P0 找歌→进入共享集合详情→播放→返回旅程。点选歌曲并未必重新查询曲库：原音乐页在播放等待期间把所有歌曲封面透明度降为 0.4，随后恢复；共享详情的播放全部按钮同时切换禁用样式。自建歌单还把播放和编辑共用同一个 busy 状态。分类详情则先显示默认背景，再异步加载封面及取色，原生首成员与字母排序首行不一致时还会换一次封面。

- 播放防重入保留在动作层，不再触发整张歌曲列表的临时禁用／调暗或播放全部按钮变色。音乐页成功播放前后不因 busy 标志重建列表；来源状态或错误真正变化时仍更新。自建歌单把播放锁与编辑 busy 分开，保留实际编辑刷新、来源复核、原件可用性、队列替换确认及过期播放意图取消。
- 专辑／艺术家／文件夹及自建歌单进入详情前，先通过既有 LocalArtworkCache 和共享有界字节／解码／取色缓存准备封面；原页面继续绘制，仍使用 AdaptivePageRoute、CollectionPageFrame 和 CollectionView，不另建本地详情布局。连续点击只打开一页，来源变更、页面离开或工作区隐藏后不提交过期导航。
- 分类详情始终选择与卡片一致的原生首成员，不再以字母排序后的首行替换标题封面；分页不重复查询／更换标题封面。刷新保留当前封面直到新观察戳对应的封面准备好，不人为先置空。自建歌单也按首成员选取封面，不因当前成员排序改变标题封面。
- 共享 CollectionView 首帧直接读取准备好的封面和背景色，缓存齐全时不再安排重复封面 setState；实际新封面与取色一次性提交，失败保留旧帧。没有新增音乐副本、网络取色或无界解码缓存；原文件内容／元数据变化仍经现有观察戳缓存更新。

主机验证：7 个本地测试文件共 104 项通过，包括新增 local_collection_stability_test 的 11 项，验证播放等待中的歌曲 Widget／封面 Element 身份、透明度及播放全部回调不变，重复歌曲／队列请求被拦截，预热期间重复点击／来源切换，真实 PNG 冷加载的详情首帧、push/pop 中间帧、刷新及明暗／横竖屏背景色保持一致。另 8 文件 63 项通过，包含必跑 app_page_transitions_test、secondary_navigation_test、adaptive_detail_workspace_transition_test，以及共享集合头部／横竖屏、本地音乐页和两类封面缓存回归；合计 167 项，不重复累加重跑。8 个变更 Dart 文件 flutter analyze --no-pub 无问题，Dart 格式及 git diff --check 通过。

本提交只修改 Flutter UI 状态与已有缓存接线，未修改 Rust 曲库／队列语义。本次未构建或安装新的 Android APK，也没有新增真机／模拟器视觉证据；以上为实现和主机集成回归，不等同于设备验收。完整 P0 发布矩阵及设备连续点播、分类进入返回和刷新体验仍待复核，P1 未启动。

## 2026-10-11：本地切曲时悬浮播放器同封面闪烁修复

补齐现有 P0 集合详情→连续点播旅程。上一修复稳定了列表和详情标题封面，但悬浮播放器直接绑定 currentTrack.artwork：本地选曲先发布不带封面的队列身份，再异步发布原文件解析出的封面，导致 Image 被占位图移除后重新创建。旧实现的真实 PlayerService＋Rust 队列／延迟解析夹具在等待中的中间帧复现了 RawImage 消失；并非悬浮位置重置或共享封面磁盘缓存丢失。

- PlayerService 增加仅用于呈现的本地封面解析等待信号，在本地开始解析、发布解析结果、失败／取消及在线按 ID 选曲时明确更新；过期播放 token 的返回不清除新一轮等待状态。不改变 currentTrack 的即时歌曲选择、原文件复核、队列／断点持久化、Rust 解码或原生封面缓存规则。
- 悬浮封面组件只在连续本地选曲且当前封面仍未解析时保留上张本地封面 URI。同 URI 的解析结果保持原 Image Element 和已解码图像，悬浮球拖动锚点也不重建；真正不同的封面正常替换，确认无封面或播放失败后显示占位图，不无限保留旧歌封面。在线选曲不使用本地保留规则，进度环继续独立订阅实际播放进度。
- 复用 artworkUrlForTrack 的本地文件 URI 限制；没有增加封面网络请求、音乐副本或无限图片缓存。

主机验证：floating_player_artwork_test 新增 6 项，使用实际 PlayerService／Rust 队列、延迟源解析及假平台音频输出，验证同封面等待首帧和 100ms 中间帧的 Image Element／RawImage 解码对象身份、不同封面、无封面、失败、快速选曲的过期返回和在线呈现规则；与原 floating_player_test 的位置／拖动 2 项共 8 项通过。另 local_playback_test、workspace_player_lifecycle_test、workspace_queue_drafts_test、local_collection_stability_test、local_collection_detail_test、media_artwork_publisher_test、track_artwork_file_test、workspace_artwork_transport_test 共 48 项通过。合计 56 项，不重复计算重跑；3 个变更 Dart 文件静态分析无问题，格式及 diff 检查通过。

未构建／安装新 APK，未追加 Android 真机或模拟器视觉证据。以上只证明主机实现和集成回归，实际设备连续切歌、进度环及拖动体验仍待复核；完整 P0 发布矩阵未闭合，P1 未启动。
