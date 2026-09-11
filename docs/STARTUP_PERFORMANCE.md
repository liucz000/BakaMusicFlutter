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
本项目仍在显示主应用前初始化启用的插件，尚未实现完整插件懒加载。
下一步应在 Rust 中设计目录快照与按插件初始化：快照需绑定脚本、变量和宿主版本；
旧缓存或缺失缓存应正常加载；搜索、播放、歌词、音质、分享和导入的所有入口
应共享初始化状态，并处理初始化失败、重载和删除竞态。Flutter 只呈现状态。
不要直接把旧 metadata 当成已就绪的运行时能力。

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
