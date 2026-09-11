# 启动性能与审查记录

## 范围（2026-09-12）

审查范围为 `4beac4d..c323e54`（含起点），基点 `8f265f9`。
原历史保留在 `backup/startup-before-review-20260912-000452`，工作区改动按功能重组。
构建产物、设备日志和本机配置不纳入提交。

## 已实现

- 外观、插件引擎、音频会话、曲库并发初始化；依赖就绪后再创建播放器。
- 播放状态与下载恢复并发，所有分支启动时即接住异常，等待完成后报告首个观察到的失败。
- 桌面歌词在播放状态恢复后异步初始化，错误进入服务的错误通知器。
- 空引擎创建与插件恢复合并为一次 `Isolate.run`；并发 `ensure` 共享 Future，
  完成恢复后才发布单例。保留显式 sources、损坏注册表和坏插件隔离语义。
- Rust 以最多 4 个 worker 初始化插件，保持输入顺序和重复平台检查。
  完整目录在 worker 中提取并校验，全部成功后才替换 hosts/catalog，
  避免替换后目录求值失败破坏旧注册表，也省去加载后的串行目录求值。
- 插件的独立 HTTP 客户端推迟到首次请求创建，克隆共享同一初始化结果；
  无请求的插件不创建客户端，网络配置错误仍经 Promise 错误信封报告。
- 初始化目录失败时释放 Rust 引擎，单例只在恢复完成后发布，支持失败后重试。
- 标签页首次选中时挂载，之后保留状态；不再首帧后强制逐帧挂载所有页面。
- `BAKA_STARTUP_TRACE` 输出启动阶段和 Rust 加载计时，默认不输出日志。

## XianYu 对照

核对本地 XianYu-Music-Mobile 的：

- `lib/src/plugin/plugin_provider.dart`：`refresh` 只读已持久化插件列表；
- `lib/src/plugin/plugin_engine.dart`：`ensureLoaded` 按请求加载插件，
  `_ensureLock` 合并同一插件的并发初始化；
- `lib/main.dart`：部分初始化不阻塞 `runApp`。

这说明其优势包括减少启动时实际执行的工作，而不只是增大并发数。
下述历史验证时仍在主应用前初始化启用的插件；2026-09-12 的懒加载续接
已实现 Rust 目录快照和按插件初始化，详见本文末节。目录能力不代表运行时已就绪。

## 纠正旧报告

- `edgeToEdge` 的耗时包含调度等待；几轮位置调整实验不足以证明它是固定引擎栅栏。
- 同一进程再次 `DynamicLibrary.open` 通常复用已加载库，不等于重新 mmap/重定位。
  合并 isolate 减少创建和传递工作，实际收益应测量。
- 并行 worker 的耗时相加不是串行基线，`pluginSumMs - pluginLoadMs` 不是实测收益。
- Dart `main`、`runApp`、实际栅格化首帧、Android `am start -W` 是不同时间边界。
- 旧报告的 412–465 ms 等设备数据仅为历史记录，未用作本次改动的收益结论；
  旧报告混有不同代码版本、冷/热缓存和样本条件，详细内容留在备份历史。

## 复测方法

1. 同设备、同 release/profile 模式、同插件/变量/队列/下载状态做 A/B。
2. 分开测安装后首次启动与 force-stop 后启动，每组至少 10 次，报告中位数与 P90。
3. 使用 `--dart-define=BAKA_STARTUP_TRACE=true`，收集 `BAKA_STARTUP_PHASE`。
   `atMs` 相对 Dart main；`appRunApp` 表示提交应用树，不代表首页绘制完成。
   Rust profile 查询位于 `appRunApp` 后，避免增加被测启动依赖。
4. 同时测 Flutter 帧时间、Android 启动耗时、首次搜索/播放/歌词成功时间，
   避免只把等待移到首次操作。包含空注册表、普通/LX 混合、坏插件和大队列场景。
5. 暂存前执行相关测试和 `git diff --cached --check`；不提交设备日志。

## 本轮验证（续接会话）

- `flutter analyze`：无问题；重建 Windows DLL 后 `flutter test`：320 项通过。
- `cargo test -p baka-plugin-host --lib`：37 项通过。
- `cargo test -p baka-ffi --lib -- --test-threads=1`：61 项通过、1 项原有忽略。
- 默认并行 FFI 全套复现 `concurrent_ffi_results_remain_isolated_across_threads`
  挂起；该测试独立运行通过，其余 60 项一起运行通过。已结束确认属于本轮的
  挂起进程。串行通过不等于并发问题已修复，相关调度问题仍待调查。

Windows debug 微基准使用 7 个本地 harvested 插件，比较上次保存的
`startup-reviewed-eager.dll` 与本轮 DLL：每组 10 个独立子进程，交替 A/B 顺序，
计时边界为创建空引擎到批量恢复返回（不含 DLL 加载和引擎析构）。
前者中位数/P90 为 15.98/17.52 ms，后者为 16.03/16.75 ms。
这组数据未显示中位数改善，且旧 DLL 来自上次工作区快照而非独立提交构建，
仅作微基准参考，不宣称 HTTP 延迟初始化带来可测启动提速。
首次真实网络请求延迟、Android 冷启动和端到端收益尚待同版本可复现 A/B 验证。

上次会话无设备；续接时 `adb devices` 出现一台在线设备，本轮未安装或覆盖
设备应用，也未复测 Android 启动。完整插件懒加载、设备收益和上述并发挂起
均保留为后续工作，当前成果是启动路径审查及分阶段优化，不是完整迁移。

## 2026-09-12：插件懒加载续接

### 行为与边界

- Rust `baka_restore_plugins` 校验快照后只注册描述符，不创建 QuickJS context。
  SHA-256 绑定脚本、ID、源 URL、变量、目录及宿主构建指纹；校验插件类型。
  构建指纹覆盖 FFI/宿主源码、清单、Cargo.lock 和目标架构，保守失效。
  这是本地缓存一致性校验，不是插件签名或不可信缓存的认证机制。
- 首次安装、升级导致指纹改变、缺失/损坏快照时正常加载并验证；Flutter
  持久化 Rust 生成的快照，下一次启动才享受完整的延迟初始化。
- 通用插件调用（搜索、歌词、音质、歌单导入等）、分享解析和 Rust 播放
  请求统一经过每插件 `OnceLock`。并发调用共享初始化结果，初始化在 blocking
  worker 执行；一个调用超时不取消共享初始化。错误缓存至注册表重建。
- 排序和目录读取不触发初始化。变量/源码变化失效；显式重新导入即使源码
  相同也重新验证。替换、禁用、删除不把旧请求的完成结果写回新一代注册表。
  在途请求可保留旧代到完成；再次启用可使用有效快照。
- Flutter 仅负责 FFI 编排和持久化；生产 Cargo 默认特性不启用归档原生歌词渲染器。
- 启动设备日志只输出聚合运行时数量，不打印可能编码订阅凭据的插件 ID，
  同时避免 logcat 长行截断。完整运行时状态可经 `__startupProfile` 查询。

### adb 5559 实测

设备 `127.0.0.1:5559`，保留原有 8 个启用插件和应用数据；release trace APK，
每组 10 次 force-stop 冷进程启动，P90 为 nearest-rank。日志存放于忽略的
`artifacts/startup-bench/lazy-*`，不提交设备数据。

| 指标（ms，中位数 / P90） | 设备原有版本 | 快照命中版本 |
| --- | ---: | ---: |
| Rust pluginLoadMs | 325.02 / 357.62 | 1.21 / 3.68 |
| Dart appRunApp（相对 main） | 472.98 / 585.03 | 184.21 / 197.01 |
| Android am start TotalTime | 421.5 / 515 | 407.5 / 434 |

首次升级：pluginLoadMs 347.59 ms、appRunApp 542.753 ms，生成快照后 10 次
诊断均为 pending=8、ready=0、failed=0。主界面挂载后首页按需请求内容；设备
首页展示歌单，点击已有搜索历史返回 30 条结果，验证了首次业务请求后的可用性。
首个业务请求仍支付初始化成本，尚未量化真实网络首次搜索/播放/歌词的 P90。

注意：原有设备 APK 来自前一会话（含 edgeToEdgeDeferred），与本次构建还存在
其他启动/播放改动差异；顺序采样而非交替 A/B。因此表格是观测对比，非仅懒加载
一项变化的因果基准。appRunApp 不是栅格化首帧，Android TotalTime 也不等于首页
内容完成时间。不把 Rust 延迟收益直接称为 Android 启动提速百分比。

### 验证

- `cargo test -p baka-ffi --lib`：68 通过、1 原有忽略（默认并行）；本次未复现
  历史挂起，但不据此认定已修复其根因。
- 新增 Rust 测试覆盖快照失效、24 并发共享初始化、错误共享、LX 首次媒体调用、
  旧代存活隔离、缺失缓存以及 FFI 播放仅初始化目标插件。
- Flutter 新增跨 FFI 回归覆盖快照持久化、恢复、并发、排序、变量、禁用/启用、
  重新导入和删除；启动恢复及排序既有测试通过。`flutter analyze` 无问题。
- Windows DLL、Android arm64/x86_64 Rust 库、x86_64 release trace APK 构建通过。
- 同工作区全量 Flutter 复测：324 通过、1 失败，失败为
  `search_selection_test.dart` 的 associated lyrics and LRC export restore 测试。
  该测试未调用新增播放恢复生命周期，读取 `player.state.v1` 为 null；并行进行的
  播放持久化改动与本次插件提交分开保留。尚未把全套测试标记为通过。

### 歌词恢复测试失败诊断（后续修正）

单独复现确认：上述失败发生于测试读取 `player.state.v1` 时的非空断言，
在此之前歌词关联、LRC 内容与解析断言均已通过。根因是测试 `setUpAll` 只调用
`PlayerService.init()`，遗漏生产启动中随后等待的 `restoreFromPrefs()`。
播放持久化的 `_restored` 保护因此始终关闭，快照返回 null，保存被跳过。
该保护用于避免启动阶段的播放器事件覆盖尚未读取的存档，应该保留。

修正仅补齐测试的恢复生命周期，不改变 Rust 懒加载或生产持久化行为；增加
存档存在的明确断言，并检查恢复默认歌词源后持久化的 `lyricSources` 也已清空。
搜索/播放恢复/持久化专项测试 9 项通过；`flutter test` 全量 325 项通过，
`flutter analyze` 无问题。前述全量测试遗留失败已解除。
