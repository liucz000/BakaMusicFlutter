# Plugin V2 架构提案

> **已决策（2026-11-26）：Rust 宿主 + QuickJS V2 独立更新插件，保留 V1 JS/LX 兼容。** 最新实施契约见 [QuickJS V2 SPEC](SPEC.md)。本文保留历史设计思考，其中 Wasm、打包格式和生成式 SDK 是决策前候选，不代表当前实现或承诺。

状态：提案，尚未实现。日期：2026-11-26。

用户后续已明确插件必须独立更新；最新完整选型见 [可行方案比较](OPTIONS.md)。Wasm为综合主选候选，Luau和QuickJS V2保留为公平对照，运行器尚未冻结。纯编译内置不能作为主插件体系。以 BakaMusicFlutter 的 Rust 核心为权威，桌面端通过适配接入同一契约。本文件不替代已发布的 V1 开发手册。

## 1. 结论与决策边界

推荐方向：**Rust 核心 + 单一强类型插件契约 + 可独立更新的 Wasm 插件包 + 独立的旧 JS/LX 兼容适配**。

推荐 Rust 作为第一方插件 SDK 的首个实现语言。Dart 作者体验值得支持，但先验证 Dart → 独立 Wasm 的可用特性、包体、编译工具链和跨平台执行，不把任意 .dart 源码解释执行设为生产基线。Flutter 继续负责界面，歌词解密/解析/修复、时间轴和媒体核心继续优先 Rust。

这是候选架构，不是已经证明 Wasm 比 QuickJS 更快。运行时型号、Wasm 特性基线、异步 ABI、传输编码和最终默认语言需要通过原型门槛后冻结。不能用语言名称代替性能证据。

硬约束包含：应用发布后可独立安装、更新和回滚插件；范围还包含 Android arm64、桌面复用、未来 iOS 可落地、旧数据/插件兼容。不会在本任务里升级项目 SDK 约束、移除 QuickJS、修改生产路由或开始批量重写外部插件。

## 2. 现有复杂性的来源

已有审计见桌面仓库 docs/plugin-development.md：18 个桌面方法，移动端热搜/每日推荐扩展与 Apple HLS 密钥回调，另有独立 LX 协议。复杂性不只来自 JS：

- 同一种分页在接口间使用 data/musicList，不同宿主还有不同的缺省 isEnd。
- identity 混入显示名、插件安装 ID、平台私有 hash，多个调用点补全元数据。
- 音频、MV、音质、下载、鉴权、缓存和错误存在重复处理。
- 普通详情分页与完整导入快照职责不同，调用者容易误把已加载页当全量。
- 两端重复适配、别名与兼容库，文档需要同时解释实际行为和历史例外。
- QuickJS 的 require shim 在模仿 npm 子集，增加学习与维护成本。

V2 应减少需要插件理解的宿主细节；将上面同样的结构逐行改成 Dart，仍然是复杂体系。

## 3. 执行与语言方案比较

| 方案 | 插件独立更新 | 性能/工程取舍 | 提议 |
|---|---|---|---|
| Dart 编译进 Flutter 应用 | 随应用发布 | 原生 AOT、体验直接，但不是用户下载任意新插件 | 可用于应用自身代码，不作为动态插件主路径 |
| 任意 .dart 源码解释器/额外 VM | 取决于自行实现 | 需维护语言/库子集与隔离；不能假设解释执行获得 AOT 性能 | 不作为主路径 |
| Dart 动态模块实验 | 需验证 | 官方有实验探索，不等于稳定跨端音源插件加载 SDK | 观察，不作为当前冻结依赖 |
| Dart 编译独立 Wasm | 候选 | 官方 Dart 3.14 提供 standalone；本机编译器明确标为 experimental、imports 可跨 SDK 变化；需要 WasmGC/异常等支持及宿主 ABI 适配 | 可选 SDK 原型，不提前承诺主语言 |
| Rust 编译 Wasm | 候选 | 与现有 Rust 核心/模型相合；仍需测启动、内存、跨界和解释后端 | 首个 V2 原型 |
| 任意原生 DLL/SO 插件 | 按平台处理 | 本机计算潜力高，但 ABI、架构构建、崩溃隔离与移动分发复杂 | 不作为第三方默认安装格式 |
| 现有 QuickJS | 已有 | 可独立更新且覆盖成熟；不因换体系否认已有取消与原生 I/O 能力 | 保留 V1 兼容，作为基准 |

不新造一个有循环、变量、加密和 HTTP 的 JSON/YAML 编程语言。不同时正式维护多个 V2 执行协议。Manifest 是元数据/权限声明，不是隐藏的脚本 DSL。

## 4. 单一数据与能力契约

下面是领域方法草案，不是已可调用 SDK。方法保持强类型，不能为了方法少而让插件作者面对 invoke(string, Map) 万能入口。生成代码可以隐藏 ABI 的统一分发。

| 能力域 | 拟定职责 | 对应现有能力 |
|---|---|---|
| search | 查询明确类型、返回统一分页 | 普通/歌词搜索；歌词目标上下文为结构化字段 |
| entities | 按身份补全歌曲/专辑/艺人等 | getMusicInfo/getArtistInfo 与详情元数据 |
| collections | 获取集合信息及分页成员 | 歌单、专辑、艺人歌曲/专辑、榜单详情 |
| discovery | 热搜、榜单目录、推荐标签/歌单、每日推荐 | getTopLists、getRecommendSheet*、热搜别名、daily |
| media | 描述并解析实际媒体变体 | 音频源、音质、MV、画质、下载共同源 |
| lyrics | 返回格式明确的歌词文档/资源 | 原文、翻译、罗马音、TTML/逐字等 |
| comments | 评论及回复模型、只读分页 | getMusicComments |
| links | 解析分享文本/链接，返回实体或集合引用；生成分享链接 | importMusicItem/importMusicSheet/getMusicDetailPageUrl |
| recognition | 输入明确编码的采样数据，返回歌曲候选 | recognize，移动接入单独交付与验证 |
| auth | 可选账号状态和标准化认证需求 | 原 userVariables / daily 登录提示，未来交互不假设已完成 |

不是每个插件都实现全部能力。插件只实现自己的平台差异；通用网络、去重、缓存隔离、导入事务、完整性检查交给宿主。第一期认证先支持凭据配置/状态；浏览器、扫码等流程必须单独定义，不以空接口声称实现。

### 身份

- 稳定 providerId 与显示名称分离；插件更新或更名不改变歌曲身份。
- EntityRef 包含 providerId、entityType、provider-owned id。额外查询材料放有界、不透明 providerData。
- 使用稳定的来源 ID，不用标题/歌手相似度替换已有身份。
- V1 数值/字符串 ID、原平台名和 raw token 保持原义。必须有显式旧身份映射，不能全库强转字符串后覆盖存量数据。
- 第一方签名身份、插件包身份、内容来源身份和播放覆盖器身份分开，不做显示名全局猜测。

### 分页

统一 Page<T>：items、nextCursor、可选 total、可选 revision。nextCursor 缺失表示完成，空字符串禁止；不再混用 isEnd 与 hasMore。Cursor 对宿主不透明，绑定查询/账号/排序/版本。

集合的成员类型明确：例如艺人歌曲和艺人专辑是两种独立查询，不共享游标。宿主检测游标循环/连续无进展，返回可诊断错误；不把不合法响应悄悄当成完整集合。支持 revision 的来源发生变更时重新开始，避免将不同版本页拼成完整快照；不支持稳定快照的来源必须标明一致性限制。

### 媒体

MediaVariant 使用稳定 variantId 与结构化格式信息：audio/video、codec/container、bitrate、sampleRate、bitDepth、channels、视频尺寸、动态范围。名称/排序只是呈现，不用 flac/master/1080p 的显示名推断编码。

解析返回 Source 的类型化联合：普通 HTTP、分离音视频、既有加密源等。短期 URL、headers、过期时间和刷新策略显式；选择某档位失败不得将低档伪标为高档。下载与播放共用解析，持有各自生命周期。

Apple HLS 和密钥上下文作为专用 source 类型与受限回调，保留原生能力；不开放任意跨插件调用。密钥不放进普通日志/缓存序列化。

### 歌词与错误

LyricDocument 明确格式与文本/字节内容，附翻译和罗马音。Rust 统一取回资源、解密/解析与修复，Flutter 负责字体、布局、绘制与手势；不重新开启 Rust 纯渲染迁移。

统一错误域：Unsupported、NotFound、AuthRequired、RateLimited(retryAfter)、Unavailable、Network、Timeout、Cancelled、InvalidResponse。成功空结果与失败明确区分；禁止认证失败伪装成空歌单。

协议由一个 schema/IDL 生成 Rust 模型、Dart 客户端、SDK 类型、校验器、文档和契约测试。WIT/Component Model 与 core-Wasm 窄 ABI 都是待原型比较方案，不先手写两套模型或自研大型编译器。

## 5. 宿主结构

```mermaid
flowchart TD
    UI[Flutter 界面 / 桌面客户端] --> Core[Rust ProviderService：唯一领域契约]
    Core --> Scheduler[调度 / 生命周期 / 分页 / 缓存 / 事务]
    Scheduler --> V2[V2 Wasm 运行器：候选]
    Scheduler --> Legacy[V1 JS / LX 兼容适配]
    V2 --> Host[受控 HTTP / 凭据 / 存储 / Crypto / 日志]
    Legacy --> Host
```

UI 不检测函数是否存在、不拼装平台私有查询、不维护第二份音质回退。由 Rust 能力描述和标准错误决定 UI 行为。桌面桥接复用相同契约，不再为 V2 独立手写一套 Electron 平台规则。

宿主提供窄 API：异步 HTTP、时钟/随机数、常用加密与编码、插件隔离存储、凭据引用、日志。禁止默认模拟完整 Node/npm/浏览器；HTTP 和文件/媒体访问必须继承现有工作区准入。

异步 host call 是首要原型门槛：不得以同步阻塞网络暂停共享执行线程；取消要能释放原生请求，guest 出错/死循环/退出时清理在途任务。不能以“支持 Wasm”跳过这个集成难点。

计算预算与调用等待预算分开；CPU 执行可中断、内存有界、返回体和 providerData 有限额。多实例或串行调度要通过并发原型决定，禁止在跨 await 持有全局宿主锁。

## 6. 插件包、SDK 和作者体验

建议包结构（待冻结）：

```text
example.bakapkg
  manifest.json
  provider.wasm
  resources/        # 仅必要小型资源
```

清单包含稳定 ID、规范版本、插件版本、作者身份、能力、网络访问范围、配置声明、完整性摘要；签名与发布者信任策略要单独定义。普通用户导入/更新仍沿用现有插件管理入口。SDK 负责生成清单与能力匹配检查。

目标体验：新建模板 → 实现平台接口 → 本地 fixture 测试 → 打包/校验 → 两端导入。正式 CLI 命令名在实现前不宣传为可用。

Rust SDK 首先完成；Dart SDK 如能在选择的运行器执行同一规范，则允许 .dart 作为作者源码，发布 .bakapkg/.wasm。这样作者语言与用户安装格式分离，避免为了语法便利把核心绑定到 Flutter VM 内部。

不允许 SDK 自动带入另一个 HTTP 栈或不受控本地代理；源代码维护者不需要自己处理导入事务、全局队列、桌面进程 IPC。

## 7. 大列表的产品语义

- 浏览：按需分页，界面保持懒构建，不因进入歌单取全。
- 播放全部：先响应，再由宿主持有队列来源/游标，适量预取；队列切换/取消不再追加旧来源。
- 全量随机：未取全时不能声称对全量集合均匀随机；这是独立策略，不由普通续页自动解决。
- 保存/导入：links 解析出集合引用，宿主分页暂存、完成性校验、原子提交。大快照可落临时数据库，不能必须保留完整对象副本。
- 搜索列表：区分已加载筛选、来源服务端搜索和主动全量搜索；无服务端能力时不在每个按键触发全表网络扫描。
- 缓存：绑定 provider/插件版本/账号/查询/排序/工作区准入范围，给容量与时效上限。取消、空结果、认证错误不进入同样的成功缓存。
- 大量歌曲不跨 Rust/Dart/guest 反复 JSON 编码完整集合；按页/批量传输，模型只保留必要字段与有界原始材料。二进制编码是否值得引入通过测量决定。

## 8. V1 兼容与完整迁移矩阵

兼容适配负责旧别名、V1 分页结束值、raw 字段和旧模块；这些例外不进入 V2 规范。先保持用户可继续用旧插件，再替换新 provider。

| 旧能力 | V2 归属 | 迁移验收 |
|---|---|---|
| search 五类型 / context | search | 类型/上下文/跨平台身份/空结果/分页 |
| getMusicInfo/getArtistInfo | entities | 补全不换身份、歌曲/专辑计数分离 |
| getMusicSheetInfo/getAlbumInfo | collections | 全部页、详情、顺序/去重/大列表 |
| getArtistWorks music/album | collections | 两种成员独立分页 |
| getTopLists/getTopListDetail | discovery + collections | 分组、排名、旧全量/新分页 |
| getRecommendSheetTags/getRecommendSheetsByTag | discovery | 标签、分组、切换与续页 |
| getHotSearch/getHotSearches/getHotSearchList/getHotSearchWords/hotSearch | discovery | 规范化关键词，V2 不带五个别名 |
| getDailyRecommendations | discovery + auth + collections | 状态/账号/日期/过期/歌曲详情 |
| getMediaSource/音质 | media | 真正档位、请求头、过期、回退/下载 |
| getMvSource/画质 | media | 视频标记、备源、切档、HDR、分离音轨/下载 |
| getLyric | lyrics | 全部格式、翻译/罗马音、解密、逐字/对唱 |
| getMusicComments | comments | 字段、分页、回复、日期 |
| getMusicDetailPageUrl/importMusicItem | links | 解析/分享、单曲身份 |
| importMusicSheet/knownVersion | links + collections | 完整快照、条件版本、事务/手动来源归属 |
| recognize | recognition | PCM/候选/置信度/可播放身份；移动产品接入单独验收 |
| getAppleMusicKey | media 专用回调 | 现有描述符、密钥上下文、播放/下载/刷新 |
| LX musicUrl 覆盖 | media 路由 + V1 兼容 | 覆盖不替换元数据身份、关闭后恢复 |
| userVariables/storage/env | 宿主配置/凭据/存储 API | 隔离、变更生效、迁移/回滚 |
| 安装/订阅/更新/日志 | 统一包管理/诊断 | 两端完整性/版本/回滚一致 |
| HPX/解码器/本地库 | 保持宿主模块 | 不借重写音源重新塞进插件规范 |

不能用“V2 SDK 写好了”宣称全部插件完成。外部/私有插件需先盘点源码获取、维护者、许可、服务配置和实测条件；不把仓库外无法取得的插件列为已经迁移。

迁移单位是一个 provider 的完整用户旅程。新旧双运行只比较只读请求，禁止后台重复播放、下载、写服务端操作。映射版本和迁移记录可回滚；失败不清除旧插件、变量、原队列、歌单或歌词关联。

## 9. 性能实验与发布门槛

必须把网络时间、guest CPU、host CPU、跨界/复制、队列等待分别计时。当前未采样，不能给出“快几倍”结论。

基准集：
- 同一 fixture：搜索、媒体解析、复杂签名/解密、歌词取回和分页。
- 1 / 10 / 50 个已安装插件，区分已安装与真正初始化的运行时数量。
- 冷/热启动、单源和多源并发、慢 HTTP、取消、死循环/内存超限。
- 100 / 1,000 / 10,000 首集合：请求数、峰值内存、跨界字节数、UI 帧、导入耗时。
- Wasm 原生编译后端和解释后端分别测，不用桌面数值代表 Android/iOS。
- Dart-Wasm 与 Rust-Wasm 使用相同服务/数据/功能，不能比较不同算法。

报告指标：p50/p95/p99 耗时、峰值内存、分配/复制、包体/SDK 体积、冷启动编译时间、取消后仍活动请求数、账号/工作区缓存串用数。先采基线，再冻结数值预算；硬正确性门槛包括零错误身份替换、零取消后旧队列追加、零跨账号泄漏、失败不提交半份快照。

运行器门槛：Android arm64、桌面目标、可行 iOS 执行策略；WasmGC/异常/异步/中断可用性。Wasmtime 的本机编译后端要求可执行内存，Pulley 是性能不同的解释路线；不能默认 iOS 可使用桌面 JIT 路线。官方列出 Android/iOS 支持但测试成熟度较低，项目必须自己验证。

若 Wasm 在目标设备上没有足够收益、包体或工具链成本不合适，保持 V2 契约，调整运行器计划；不为了已经选了 Wasm 强制迁移所有来源。

## 10. 实施阶段与退出条件

| 阶段 | 交付物 | 完成条件 |
|---|---|---|
| A：盘点/基准 | provider 清单、旧契约测试集、性能基线 | 每个来源/每种能力有状态，不凭插件数量算完成 |
| B：规范/SDK 最小闭环 | schema、身份/分页/错误、Rust SDK 样例 | 搜索→分页→解析→取消通过，规范不依赖 UI/运行器 |
| C：运行器原型 | Rust-Wasm + 可选 Dart-Wasm 对比 | 目标设备性能/异步/隔离门槛通过再定主格式 |
| D：宿主接入 | Rust ProviderService、Flutter UI 适配、V1 兼容 | 现有播放/工作区/权限/队列/歌词回归通过 |
| E：代表源迁移 | 普通 REST、复杂签名、MV/加密源各一类 | 全旅程等价，真实性能证据，未关闭功能可见 |
| F：完整迁移 | 按 provider 逐个重写和回滚记录 | 上节矩阵按源验收，不漏能力，不破坏旧数据 |
| G：桌面共享 | 同一 Rust 核心与 V2 包 | 同一包/同一规范，两端无重复平台业务实现 |
| H：默认启用 | 灰度、版本固定、可恢复更新 | 达标来源切新默认，旧 JS/LX 可继续使用 |

计划不设未经评估的工期。第一批不是“全部重写”，而是最小闭环证明架构并冻结规范；之后执行全部可获取来源的迁移，避免把旧代码中的问题整体复刻。

## 11. 当前证据与参考

本机初始共享 SDK：Flutter 3.47.7 / Dart 3.13.5；用户随后明确要求先升级共享 SDK，升级结果记录于独立工具链任务。新版 Dart 3.14.0 已将一个最小程序成功编译为独立 Wasm；编译器警告 standalone 为 experimental，imports 可能跨版本变化。该编译检查不证明选定 Rust 运行器可执行，更不证明 SDK/HTTP/异步/移动端插件已经可用。

已阅读：[PLUGIN_PORT.md](../../PLUGIN_PORT.md)、[PLUGIN_ROUTING_PARITY.md](../../PLUGIN_ROUTING_PARITY.md)、[Rust host](../../../rust/crates/baka-plugin-host/src/host.rs)、[宿主依赖](../../../rust/crates/baka-plugin-host/Cargo.toml)。旧代码已具备原生传输、逐调用取消和身份保留，不应为换运行器丢失这些能力。

官方核对：
- [Flutter FAQ：移动 release 使用 AOT](https://docs.flutter.dev/resources/faq)。
- [DeferredComponent：只能加载同一次应用构建的拆分部分](https://api.flutter.dev/flutter/services/DeferredComponent-class.html)。
- [Dart 3.13：动态模块仍处于实验探索](https://dart.dev/blog/announcing-dart-3-13)。
- [Dart 3.14：独立 Wasm 输出](https://dart.dev/blog/announcing-dart-3-14)；[Wasm 要求与 standalone](https://dart.dev/web/wasm)。独立 Wasm 不等于任意 .dart 文件可被 Flutter VM 直接加载。
- [Wasmtime 平台与解释后端](https://docs.wasmtime.dev/stability-platform-support.html)。

以上是源码/官方资料证据，不是 Wasm 原型、性能对比、真机验证或新插件完成证明。
