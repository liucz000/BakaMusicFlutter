# V2 统一下载方案与 P0 实施设计

状态：实施中；2026-11-27。任务身份、Rust 持久账本、调度接线及音频续传已落地；整体验收尚未关闭。以 [实施状态](DOWNLOAD_IMPLEMENTATION.md) 区分已实现、主机验证与待完成内容。设计基线为客户端 `7d8dc85`，主插件库 `49cf879`、LyraMesh `2785535`。

## 1. 决策与边界

采用 **Rust 下载协调器 + canonical EntityRef + 独立任务 ID + 单调执行世代 + 易失租约 + 持久文件清单**。复用已有原生取流、HTTP/MV、完整性检查、转码与标签模块。Flutter 负责交互、状态投影、平台生命周期适配；插件保留来源协议、歌词与 ekey 规则。

这次统一解决三件事：身份跨语言一致，任务失败不会形成请求风暴，重试/恢复不会串写或拼接其他媒体。不能只把旧长字符串做一次哈希后宣布 P0 完成，也不等待重新实现全部传输算法才修复准入。

P0 保持既有产品语义：一首音乐一个普通音频下载入口；MV 独立并按请求画质区分。不借此引入同时保存多份音质、下载器插件市场、跨源自动替代或新的下载页面。

## 2. 已证实的问题与证据限度

| 当前源码 | 已确认的问题 |
| --- | --- |
| `lib/download/download_service.dart` 的 `_taskKey` / `videoTaskId` | 音频拼接 provider 与原始 ID，MV 使用另一套复合键；资源、去重和运行任务身份混合。短 provider ID 不能保证原始歌曲 ID 短。 |
| `rust/crates/baka-ffi/src/workspace_download_tasks.rs` 的 `Owner::command` | taskId 不合法与 generation 不合法都返回 `workspace_download_invalid_generation`；前者仍受 128 个 UTF-8 字节限制。 |
| `rust/crates/baka-core/src/workspace/download.rs` 的 `CurrentDownload` | 已有 task root、permit、chain、generation 和排他约束，应保留；generation 使用 u64 十进制字符串。 |
| `DownloadTask.fromJson`、iOS channel / Swift bridge | Dart 持久化数值并 clamp，workspace FFI 用字符串，iOS 用 NSNumber，契约不一致。 |
| `remove` → `_enqueue` | 删除后重建可能复用同 taskId 且 generation 重置；旧回调有命中新任务的 ABA 风险。 |
| `_pump` | 失败任务不会自行重新入队；finally 调度下一条。现有源码不能证明普通前台路径同一任务无限重试。 |
| `resolveDownloadMedia` | 任意取流错误都可能继续尝试其他音质，有限但可放大成“歌曲数 × 音质数”的重复失败。 |
| `download_source.rs` | 单次请求内绑定一致，但每次调用重新读取 hosts / bindings；整个执行世代没有统一冻结。 |
| `audio_download/integrity.rs`、`download_integrity.dart` | 原生/Dart临时路径都与任务有关，iOS另含世代；缺少持久响应验证器。Range、长度、签名无法证明两次内容相同。Dart摘要实际仅31位。 |
| `_restore`、`_restoreTasks` | 坏快照会被移除；active任务先排队，iOS对账未形成启动屏障。 |
| iOS reconcile / event coordinator | 可能将同世代终态重新置为 downloading；缺 generation 的事件可进入既有接纳路径。 |

本机提供的历史日志文件可读取：错误文本出现 2043 次（文本匹配次数，不是独立事件计数），没有 taskId 字段。因而仍不能从该日志确定究竟哪一项准入校验失败，或证明是同一任务循环。新方案必须让这两种情况都可定位并安全终止。

## 3. 五类身份：分别承担一种职责

| 名称 | 规范 | 是否持久化 |
| --- | --- | --- |
| EntityRef | 复用 `{providerId, kind:"music", id}`；安全整数归一，字符串不变 | 是 |
| resourceKey / requestKey | Rust 根据规范化身份与去重规则计算 SHA-256；只作索引，保留原描述并校验摘要碰撞 | 是 |
| jobId | Rust 使用系统安全随机源生成 `dl2_` + 32 位小写十六进制，共36个ASCII字节；数据库唯一约束，不能复用已删除任务的身份 | 是 |
| generation | 同一 jobId 的执行栅栏，Rust checked-add 的 u64；跨 JSON/FFI/Dart/Swift 一律规范十进制字符串 | 是 |
| lease | 绑定 session、epoch、chain、jobId、generation 的运行期能力令牌 | 否 |

不增加另一个同义的 taskId。协议沿用 `taskId` 字段时，其唯一含义就是 jobId。新任务从 `"1"` 开始；重试、重建执行、撤销旧执行时由 Rust 推进栅栏。Dart/Swift不得自行递增、clamp、解析成浮点或补默认0；溢出是不可重试的内部错误。

执行子操作使用 `(jobId,generation,operationSeq)`。operationSeq由Rust在generation内checked-add分配，跨语言同样使用u64十进制字符串；新低层操作分配新序号，同一操作的重复投递沿用旧序号。它不是“只有最大序号有效”的全局栅栏，MV双轨可以持有各自明确授权的并行operation。音质尝试、签名URL刷新、传输、后处理各有 operationSeq，事件只能命中完整身份。一次低层操作重试不隐式改变任务身份。需要重新执行完整任务时必须获得新generation。避免再引入同时表示generation与网络重试次数的 attemptId。

jobId 是独立实体：同一资源失败后重试沿用；用户删除任务后重新下载生成新 jobId。旧事件无论携带什么世代，都不能命中新任务。

### 3.1 摘要与去重

资源摘要输入为 UTF-8 紧凑 JSON 数组：

```json
["baka.download.resource",2,"org.bakamusic.qq","music",["s","7"]]
```

最后一项为 `["s",原字符串]` 或 `["n",规范安全整数]`。数值7、7.0、7e0归一；字符串`"7"`独立；不做Unicode正规化、trim或大小写改写。数组字段顺序固定，字符串转义按共享规范向量冻结。只由 Rust 计算；Dart/Swift不各写一份哈希/JSON规范化实现。

resourceKey 为 `res2_` + SHA-256十六进制。摘要相等但完整规范描述不同应拒绝并报告冲突，不能静默合并。

requestKey是资源摘要之上的产品去重索引：P0普通音频按EntityRef+audio；MV按EntityRef+video+请求画质。插件给出的MV选择数据放入经验证的请求快照；不得在客户端凭平台名新增视频ID映射表，也不得把对象ID直接toString。未来允许显式选择多个MV时再扩展去重版本。

请求音质、质量策略、转码、标签/歌词选项和目标目录授权在入队时冻结；实际音质另存。修改全局设置只影响后续入队，已有任务须显式修改请求后创建新执行。暂不改变现有音频重复点击的产品结果。URL、插件版本、显示名称、resolver和路径不是歌曲身份。

## 4. Rust 唯一协调，平台负责执行

建议模块边界：

- `baka-core::download`：身份类型、纯状态机、错误分类、去重/重试/阻塞规则；整合既有 `download_state.rs`，不并存两个权威状态机。
- `baka-ffi::download_coordinator`：唯一任务账本、命令序列化、并发槽、工作区root、依赖快照、恢复与事件接纳。
- `baka-ffi::download_store`：独立版本化SQLite下载账本，复用现有rusqlite依赖；不让Dart和Swift直接写同一业务表。
- 既有 `audio_download` / `video_download` / `download_postprocess`：传输与处理执行器，接收有界操作令牌和授权范围，不决定任务是否重试。
- Dart `DownloadService`：提交命令和生命周期事件，展示Rust投影；迁移后移除自身的_pendingOrder、generation决策和权威状态copyWith。
- Swift：URLSession执行、持久事件inbox与系统回调收尾；不决定任务重试、解析器选择或最终完成状态。

P0首先复用现有执行器，迁入决策与账本；无需把UI/平台channel重写为另一套网络库。Rust协调器是单一权威，不能以过渡为由长期保留两个调度器相互纠正。

### 4.1 账本与发布

账本分离 jobs、executions、operations、artifacts、dependency_blocks、event_dedup、outbox、legacy_mapping 八类逻辑记录；可以合并物理表，不以表数作为架构要求。jobs保存白名单化的请求、规范身份、当前generation和版本；generation/大序号存规范TEXT，避免SQLite有符号INTEGER与u64上界冲突。格式为`0|[1-9][0-9]*`并校验u64上界；首次generation为1。SQLite仅作规范字符串相等CAS，禁止按TEXT字典序比较大小，递增/排序/fencing由Rust u64决定。revision/operationSeq/expectedRevision同样处理。

事务顺序：接纳命令 → 校验期望版本 → 保存任务/状态及执行outbox → commit → 才发起网络或平台任务。持久化失败不启动新执行，已有任务进入可观测存储阻塞；不能吞错误后继续下载。

原始插件数据不得直接整个落表：普通请求只保存白名单业务字段；运行所需私有上下文经受保护账号/插件存储重新取得。派生资源和账号快照只持久化不含秘密的修订号/摘要；lease、permit、Cookie、ekey、完整签名URL和可恢复授权不写普通任务账本或诊断。系统后台任务确需的短期请求由受保护平台通道承接，不把持久账本当凭据仓库。

大批入队使用有界chunk和数据库批事务，返回逐项接纳/重复/阻塞结果；UI接收批量增量事件。任务列表分页读取，进度更新合并，不再每个字节回调序列化整个任务数组。具体chunk大小通过本机基准确定，不把未经测量的吞吐数字写成性能承诺。

## 5. 命令、事件和状态机

新版应用内部下载协议使用独立version=2，不是新的插件执行版本：

```json
{
  "version":2,
  "command":{
    "op":"retry",
    "commandId":"c2_0123456789abcdef0123456789abcdef",
    "commandEpoch":"9",
    "taskId":"dl2_0123456789abcdef0123456789abcdef",
    "expectedRevision":"12"
  }
}
```

commandId、规范payload摘要、执行结果和状态变更在同一事务提交。同一epoch内相同ID与payload重放返回原结果，不递增revision/generation；同ID不同payload返回command_conflict。未知或已删除job的变更只返回gone/unknown，绝不upsert。enqueue回复丢失只能按原ID查询/重发，不能换ID盲重发。

协调器发放并持久化commandEpoch，在重启或有界窗口轮换时关闭旧epoch；关闭前序列化处理已接纳变更。任何已关闭epoch的变更永远拒绝。保留当前窗口去重结果及必要删除墓碑，并对历史结果提供有界只读查询；结果清理后查询返回expired_unknown，不表示原请求未生效。客户端须对账或显式处理，不能自动重新enqueue。实施时冻结窗口大小、轮换/关闭和查询契约，测试清理后的重放。jobId不得复用；已知旧平台任务仍存在时不得提前移除其关联墓碑。

outbox按完整操作键`(jobId,generation,operationSeq)`幂等投递：重复start必须返回同一已登记worker/系统taskIdentifier关联，不新增writer。执行器把该键作为启动键；恢复先枚举、关联并查明旧操作事实，不能因outbox未ack直接再启动。平台接受与账本确认之间的崩溃通过这一对账处理，不宣称跨平台事务exactly-once。

worker事件携带 eventId、taskId、generation、operationSeq、所属执行器/系统任务关联和结果；Rust从账本校验该操作已被授权。缺字段、未知任务、旧世代、重复或乱序终态事件不能更新当前任务。平台不能仅凭字符串ID伪造writer能力。

```mermaid
stateDiagram-v2
    [*] --> queued
    queued --> admitting
    admitting --> resolving
    admitting --> blocked
    resolving --> transferring
    transferring --> postprocessing
    postprocessing --> completed
    resolving --> waiting_retry
    transferring --> waiting_retry
    waiting_retry --> admitting
    resolving --> blocked
    transferring --> blocked
    admitting --> suspended
    resolving --> suspended
    transferring --> suspended
    postprocessing --> suspended
    queued --> cancelled
    admitting --> cancelled
    resolving --> cancelled
    transferring --> cancelled
    postprocessing --> failed
    resolving --> failed
    transferring --> failed
```

图仅展示主路径。完整转换表在实现阶段作为Rust规范测试冻结：terminal不接纳进度；failed/cancelled只有显式retry可进入queued；blocked在记录的依赖修订变化或显式恢复后重查；suspended需要有效的新授权；waitingForForeground是等待受支持执行器的状态，不代表完成。

Rust准入和持久记录成功后才向UI公布resolving/downloading。现有“先downloading，1ms后发现入参不合法”必须消失。每个scheduler tick必须启动合法操作、改变队列状态、安排未来唤醒或停止；不允许立即重复扫描同一不可运行任务。

取消先撤销旧能力并持久推进generation栅栏，以立即拒绝旧状态事件；不必等待旧writer结束才能推进栅栏。新writer必须等待旧writer实际退出并确认释放后才能写入。取消后的旧执行可提交受限的artifact事实供恢复，但不能用`generation+1`特例更新新任务状态。

## 6. 错误契约与防风暴

统一错误至少包括 `code,stage,scope,retryDisposition,dependencyRevision`，可选retryAfter与经过脱敏的detail。业务不得匹配异常文案。

| 类别 | 动作与影响范围 |
| --- | --- |
| invalid_task_id / invalid_generation / unsupported_contract / counter_exhausted | 分开报告；格式错误的外部命令只拒绝该输入，导入坏记录只隔离该记录；只有协调器自行生成非法身份、违反内部不变量或计数耗尽才锁住对应协调器准入，保留队列，显式恢复或新会话验证后再开 |
| workspace_revoked / lease_expired | 撤销本授权下操作、保留检查点；新会话重新准入，旧lease永不恢复 |
| provider_missing / resolver_missing / binding_invalid / capability_missing | 按provider、resolver与绑定修订阻塞；一次诊断，同依赖批量标blocked，其他来源继续 |
| authentication_required / permission_denied | 按账号或目录授权作用域阻塞，等待对应条件变化 |
| track_unavailable | 仅终止这首歌曲 |
| quality_unavailable | 唯一允许推进既有音质梯度的来源错误；同一候选最多一次，不换provider/resolver |
| timeout / connection_reset / 429 / 允许重试的5xx | 有限预算、指数退避与jitter，遵守Retry-After；次数和下次时间持久化 |
| representation_changed / invalid_range / invalid_signature | 停止拼接；保留诊断与旧partial，验证后以新artifact重取最多一次 |
| storage_full / storage_unavailable | 按目标授权范围阻塞，不让剩余整批继续失败 |
| optional_cover_or_lyric_failed | 保留有效音频，记录warning；撤销/取消不能降格成warning |

自动预算持久绑定job的budgetEpoch：R=2次总自动重试，临时故障恢复、签名刷新和完整性重取共同消费R；刷新另有F≤1、完整性重取另有I≤1的子上限，不能把子上限叠加到R之外。质量候选列表及游标冻结，U最多Q-1次明确quality_unavailable推进；正常质量推进不消费R。每次自动重启网络流程必须消费对应额度；自动恢复、orphan重建、进程重启和前后台变化均沿用预算，只有显式用户retry可开启新budgetEpoch。单预算最多Q+1次额外网络流程，不能在新generation偷偷重置。

media.prepare与media.resolve属于同一source操作但各自受host时限约束；transfer start另登记operation，重投同operation不消费新额度或启动新请求。传输进度/分片不是自动重试；许可/分片内部请求仍受执行器的有界deadline与内容大小/数量策略约束，不得借它们创建无限source/transfer重启。

临时故障的退避基准10秒、30秒，jitter±20%；Retry-After若要求更久则至少等待该时间，不截短成更早请求。上限、时间和scope必须集中配置/测试，不分散在Dart、Swift、Rust。所有预算与下次允许执行时间必须在副作用前提交；额度耗尽终止，不叠加出隐藏循环。

401/403不能一律解释为账号失效：过期签名URL允许在同快照内刷新一次；明确无权限才阻塞账号。临时HTTP错误应保留已验证partial，不能因为包成integrity异常就删除文件。

V2 handler需要可结构化提取的标准错误code。实现时在现有插件错误契约中增加受校验的可选字段，并同步原生host、作者类型和真实插件；普通Error保留unknown_source_error。禁止从文案猜测quality_unavailable；未知错误不触发自动降音质，也不一律封禁整个provider。

共享故障按依赖键阻塞，曲目故障不升级成来源全局故障；provider恢复后一次探测成功才分批解锁。内部契约错误是软件不变量破坏，不采用每隔几毫秒重新试一首的定时“熔断”。

## 7. V2 依赖与取流快照

准入时原子捕获 providerId/sourceId、provider包摘要及修订、显式resolverId/包摘要、binding修订、account/插件安全设置修订、请求EntityRef及请求配置。下载选项（音质策略、标签、转码、文件模板）是独立冻结快照；修改全局下载选项不撤销已入队任务。账号、插件凭据/安全配置和目录授权变化才走相应安全依赖失效。使用统一注册表快照接口，避免hosts与bindings分开读到不同提交。

同generation的media.prepare、media.resolve、media.license、MV音视频轨、歌词及签名刷新均使用这份快照。歌词仍调用原provider；resolver只接媒体相关能力。插件协议、歌词与ekey处理不移入客户端平台表。

包更新/禁用、绑定或账号修订改变时，现有撤销机制仍优先：停止旧操作，进入dependency_changed，禁止凭已捕获代码绕过撤销。新执行须在新快照下重新准入；不得让旧partial静默接入新的resolver。工作区允许保留当前下载时，也只允许原task root的有限followup。

现有root级`transfer_claimed`只能使用一次，必须随执行器接线改为Rust协调器签发的operation子租约：校验父root、generation、operationSeq、操作种类与artifact唯一writer。重投返回原操作，新的有限重传得到新子租约；不能仅清空HashSet绕过排他。MV两轨可各有受控子操作，但共用作业并发槽与父授权。

## 8. 部分文件、续传和最终发布

Rust分配独立artifactId与有根位置。staging名称仅使用受控jobId/generation/operation/artifact标识；Flutter与Swift接收授权位置，不自由拼路径。不让资源ID、标题、URL或31位摘要承担文件所有权。

resume manifest至少记录：artifactId、jobId、规范EntityRef摘要、实际音质、表示类型/codec、媒体版本证明、provider/resolver快照、有效字节数、强ETag或可信版本凭据、总长、位置授权及阶段。文件身份独立于generation：改变generation不自动否定字节，相同generation也不证明字节一致。

续传规则：

1. 旧writer完全结束后，Rust才能将已有artifact显式移交新执行。
2. HTTP Range与If-Range由传输器自管；插件不能覆盖Range、If-Range、Host或受管Accept-Encoding。只对同一字节表示续传。
3. 优先强ETag；弱ETag、仅相同URL/音质/长度不构成证明。Last-Modified单独不足时重新下载。插件可提供可验证的稳定内容摘要；不是任意声明相同mediaId就可信。
4. 206同时验证offset、版本证明与总长；200是新完整响应，使用新staging，从0写，绝不append。
5. 精确416只有已验证同一表示才可提交完整partial；长度相等不算证明。
6. 无可信版本证明、表示/音质/快照改变时保留旧partial供清理，在新artifact从0开始。安全优先于虚假的续传成功率。
7. MV音频轨/视频轨及转码结果分别有artifact和operation令牌；合并/转码输出验证后发布。重试后处理不重新下载已验证源文件。
8. `transferComplete`布尔值、文件名匹配与`existsSync`都不能单独证明完成；替换当前isDownloaded按文件名扫描的来源判断，使用receipt和已验证文件状态。

发布采用：持久publication intent → 校验并执行no-clobber发布 → 持久committed receipt → 任务completed。数据库与文件rename不能假装是一个原子事务；恢复根据intent、准确文件位置和内容事实完成对账。已有同名用户文件不得覆盖；冲突选名仅发生一次，并记录最终位置，重启不重复生成`(1)`、`(2)`。

取消默认保留partial；明确删除时等待writer结束。未知事件无权根据“.part后缀”删除文件。用户文件的既有original-source政策不受本设计影响。

## 9. 一次性迁移与恢复屏障

新版持久化独立版本化，先校验并保留受限旧快照，持久migrationRunId和稳定旧记录键到新jobId的mapping，再建立候选账本；中断重跑复用mapping，不能反复随机创建任务。候选记录、对账结果与active schema marker在一次切换事务中提交，成功才切换active index。迁移失败保留最后可恢复输入；禁止catch后删除整个`download.tasks.v1`。坏行隔离，不阻止其他合法记录恢复。

所有旧job分配新jobId。legacyTaskId、generation与根位置映射及脱敏迁移摘要保留；包含旧URL/Token/ekey的原始快照仅作为原有受限恢复输入保留，不复制到普通业务表、日志或导出。确需新增备份时须使用受保护恢复位置并定义访问与清理策略；同资源多条历史记录不能按新去重键合并丢失文件，只对可执行队列按冻结产品策略去重。

归属只接受已验证的canonical包身份或已有版本化迁移中明确唯一的映射；正则看起来像ID、显示名、sourceId均不足以证明来源。无法证明时标needsSourceSelection；完成文件保留可打开/导出/删除能力，不因插件缺失删除，也不按新模板重命名。

旧partial缺少可信版本manifest，默认保留但不append。旧完成文件以legacy receipt保留；未重新校验前不声称拥有新版完整性证明。iOS沿用fileLocation与当前OS roots解析；迁移jobId必须同步unresolved-location映射，禁止猜测沙盒绝对路径。

启动顺序固定：

`读取账本/迁移候选 → 枚举平台任务与持久事件 → 关联身份和文件事实 → 停止/隔离冲突旧worker并确认 → 提交对账 → 获取当前授权 → 启动调度`

restore与reconcile完成前不能pump。停止旧worker的确认必须代表已观察退出或完成，不是仅发送cancel；同一文件的旧writer尚存时，隔离事件不足以允许启动新writer。不存在的原生作业由明确orphan事件推进generation，不能仅见不到某个快照项就立即再启动；须消除任务枚举与终态事件之间的竞态。

## 10. iOS 边界

当前managed workspace明确不使用URLSession background runner。本P0保持该限制，先统一身份与旧后台任务的安全收口；不删除条件直接宣称V2后台已完成。真正启用managed后台需独立的原生授权策略与Apple设备证据。

P0先对现存后台任务实施完整身份枚举、取消、持久终态收口和恢复屏障。新版后台start和taskDescription升级作为后续独立启用阶段；届时envelope版本化，generation为字符串，start/cancel/list串行化；cancel针对完整generation/operation及系统taskIdentifier，不能按jobId误取消新执行。未知/缺generation旧事件只进入legacy reconciliation，不修改当前任务；completed/failed/cancelled不能因系统仍枚举到任务而复活。

旧后台任务收口若仍接收终态，须持久terminal-event inbox先原子落盘并保留staging文件，再释放系统completion handler；Rust持久接纳eventId后ack，可重放且幂等。它是外部事实输入，不是另一套任务账本。进程不运行时URLSession可完成已有授权传输，但不得凭旧permit重新取流、自动切resolver或发布未经协调器验证的最终结果。

## 11. 不变量与日志

- 每job仅一个当前generation，每generation的operation有明确授权；每artifact同一时刻只有一个writer。
- 删除重建永不复用jobId；旧generation/epoch/lease/operation事件不能修改新状态；终态不会被进度/枚举复活。
- 所有网络与发布受同一task root约束；取消、权限撤销和账号变化不能被音质回退或warning吞掉。
- 没有持久接纳就没有新网络副作用；没有完成恢复屏障就没有调度。
- 内容/授权不明不猜测，不混写，不静默切源，不覆盖既有文件。

结构化日志记录jobId、generation、operationSeq、batchId、phase、providerId、resolverId、dependency revision、error code/scope、retry decision、active/queued/blocked计数、耗时与resume decision。jobId是随机内部ID，可直接用于同任务关联；原始实体ID仅记录UTF-8字节长度及必要脱敏摘要。不得记录lease、账号标识、请求headers、签名URL或原始插件上下文。

一次共享故障记录一条诊断和受影响计数；重复事件合并并报告 suppressedCount。UI仅显示结果与可执行恢复动作，例如“来源暂不可用，检查插件后重试”，工程code留给诊断页。

## 12. P0 关闭条件

| 验收 | 必须结果 |
| --- | --- |
| 超长/中文/控制字符歌曲ID，128字节provider ID | 原始EntityRef按契约处理；jobId恒36字节，合法长ID不触发taskId长度错误；无截断 |
| 7 / 7.0 / 7e0 / "7"，同原始ID不同provider | 数值归一、字符串独立、来源独立；UI/SQLite/Swift/Rust一致 |
| 100或6000首共享missing resolver/无效契约 | 一次依赖诊断与批量blocked，不逐曲/逐音质失败；其他合法来源继续；UI可响应 |
| 重复command/outbox，结果窗口清理，u64 9→10 | 同命令同结果、payload冲突拒绝；关闭epoch重放无副作用；重复start只有一个worker；字符串不按字典序fencing |
| 迁移中断、重复启动、cancel仅已发送但writer未退 | mapping稳定且切换原子；恢复不创建重复job；新writer等待真实退出 |
| 暂时错误、429、重启、反复前后台 | 精确有限尝试与持久退避，无restart重置预算，无忙循环 |
| cancel→retry / remove→enqueue / workspace切换 | 无双writer、旧回调无效、未知lease不恢复、新任务不ABA |
| 下载中改绑定/插件/账号 | 不混用快照；撤销生效；重新执行需显式新快照与内容验证 |
| 相同音质/长度不同ETag，200/206/416，无validator | 无错误拼接；仅身份验证通过的partial可发布 |
| 发布前后、转码后、ledger提交前进程终止 | 不覆盖、不丢有效源文件、不重复发布；可重放receipt/outbox |
| 坏旧记录/未知归属/不可用根路径/空间不足 | 原记录/原文件保留，可诊断阻塞；不删除整个账本 |
| iOS旧任务、重复/乱序/缺世代事件、枚举/完成并发 | 不复活终态、不漏掉已落盘终态、不取消新执行；managed前台边界不扩大 |

实现后运行native状态/准入/源解析/音视频/完整性/后处理/恢复测试、Dart下载/工作区/大批量/迁移回归，以及Apple runner的Swift协议/恢复测试。Android arm64真机验证批量、断网、取消恢复、目录授权和进程重启；iOS受支持路径另记Apple证据。主机通过、APK构建、返回URL均不能替代设备播放/下载证据。

P0按身份准入、防风暴、内容/恢复完整性三项逐一关闭。只完成固定长度ID或单个错误拆分属于部分实现，不得标记整个P0完成。
