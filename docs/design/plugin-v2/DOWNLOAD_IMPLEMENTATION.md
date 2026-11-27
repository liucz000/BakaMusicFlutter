# V2 下载实施状态

2026-11-27；下载 P0 **尚未整体关闭**。本次提交完成原生身份、持久接纳及调度的产品接线，同时加固音频续传。设计目标见 [DOWNLOADS.md](DOWNLOADS.md)。

## 已实现

- Rust 分配独立 `dl2_` + 32 位十六进制任务 ID。歌曲原始 ID 不再进入任务 ID；超长、中文和复杂 ID 不触发旧的 128 字节任务限制。资源去重与任务身份分离，保留数值／字符串 ID 的区别。
- generation、revision、operationSeq 统一采用规范十进制 u64 字符串，由 Rust checked-add。旧世代、旧操作、删除后重建及终态进度不能复活任务；任务 ID 保留分配墓碑。
- 私有 SQLite 账本先提交，再启动原有原生执行器。连接缓存、WAL/FULL、命令幂等与 epoch、事件去重、版本 CAS、并发上限和启动恢复屏障已接入 Flutter 音频／MV 队列。
- 暂停／取消立即建立世代栅栏；旧执行器真正退出后才清除 draining 屏障。修复进度与暂停的 CAS 竞态、关闭后继续调度，以及旧延迟保存定时器。
- 插件代码／配置、显式 resolver 绑定、账号版本组成依赖快照。音频和 MV 原生执行器检查快照撤销。共享故障分组阻塞当前及新增任务；能力故障只阻塞相应音频／MV 类别。
- QuickJS 仅传递明确错误码。只有 `quality_unavailable` 允许音质回退；明确临时错误使用持久有限退避；未知错误终止并等待手动重试，不按错误文案猜测或逐档请求。
- 音频使用来源身份摘要、强 ETag、If-Range 和 200／206／416 校验；无证明的旧分片隔离并重下。发布使用 SHA-256 核验、持久 intent/receipt 与不覆盖文件操作。V2 分片直接使用完整任务 ID，取消不删除已发布的 MV。
- 原下载记录保留为恢复来源；可验证的 canonical 记录建立稳定映射，未知身份隔离。新账本不保存取流 URL、headers、cookie、lease 或 ekey。命名、音质策略和后处理选项随入队请求冻结。
- iOS 使用字符串 generation、V2 taskDescription、串行命令与 stopAll 的真实退出屏障；终态 inbox 先持久化，再交给 Dart，持久消费或已持久化的新世代栅栏才 ack。managed workspace 仍只使用前台下载。

## 本机验证

| 检查 | 结果 |
| --- | --- |
| Flutter 全量 | 2428 通过，12 跳过 |
| Rust core 单元测试 | 84 通过，3 忽略 |
| Rust FFI 单元测试 | 418 通过，16 忽略 |
| QuickJS V2 契约 | 7 通过；包含明确／未编码错误的区别 |
| Node 作者契约 | 5 通过；模板烟测通过 |
| iOS 构建工具主机测试 | 36 通过；55 个生产 ABI 符号清单通过 |
| Dart 分析 | 无 error／warning；既有 Flutter API 弃用提示保留 |
| Android | arm64 原生库与 release APK 构建通过；APK 仅含 arm64-v8a，并实际导出 `baka_download_coordinator` |

APK：`build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`，25,650,013 字节；SHA-256：`7a3731f2e8c650616a24085bca2b4f306ccb1de556467f59cf6b95e6a033374e`。这是本机构建与主机验证，不是设备下载或线上音源可用性证明。

## 仍待完成的 P0 门槛

1. operationSeq 当前覆盖一个完整 runner。尚需细化取流／刷新／并行 MV 子操作，以及持久操作 outbox 的重复投递、丢回复与崩溃注入验收。
2. MV／转码的发布需补齐与音频一致的持久 intent/receipt。已提交的 transferComplete 检查点可复用；发布后、检查点前崩溃的窗口尚未关闭。不能声明所有类型均不会重复发布。
3. 完成旧随机插件 ID 的明确下载迁移、未知记录的用户恢复入口、iOS rooted location 映射与终态 staging 恢复。原始记录和文件保留，不等于这些恢复界面已经完成。
4. 将 HTTP 429／传输错误纳入结构化分类，并统一签名刷新／完整性重试子预算；当前自动退避仅用于明确插件错误，普通传输错误仍需手动重试。主插件及试点需逐个标注可证明的错误码。
5. 完成 6000 首跨来源压力与真实 Android 的离线／取消／重启／路径验收；Apple 编译、XCTest、容器变更及真机验收均待执行。managed URLSession 后台能力未开启。

上述门槛保留在 `.ccg/tasks/v2-download-unification/plan.md`。当前提交是可验证的原生接纳／调度阶段，不构成整套下载 P0 或插件产品端到端验收完成声明。
