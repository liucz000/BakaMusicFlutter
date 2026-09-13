# 点歌切换延迟诊断（2026-09-13）

## 修复进展（2026-09-13，this commit）

本次在原诊断基础上实施切换时序与请求意图修复；下方原诊断保留为历史证据。

- 普通点歌和按 ID 查询都先向平台发出 pause，并中断在途 load，再执行插件/音源网络工作。解析失败保留选择并保持静音。
- 服务持有请求级 desiredPlaying，UI 与系统媒体按钮共享它。解析及平台加载期间暂停会保持暂停，恢复只更新待播意图，不启动旧 URL。
- UI playingStream 和系统 loading/playing 状态反映待播意图；这并非物理出声确认。平台统计仍使用实际 playingStream。
- 失败后再次播放会重新解析所选曲目；加载期间的 seek 不传给旧源，旧源迟到的 completed 不触发新选择的自动下一首。
- 按 ID 查询从入口起纳入 token 保护，并设置前置查询的 30 秒等待预算；保留查询期间暂停意图及错误上报。系统 stop 与应用 stop 都失效在途请求。
- 保留 Rust 的队列、音源解析、降级、缓存及媒体准备策略；Flutter 只改平台命令和 UI 状态协调。
- 将日志 `Playback ready` 更名为 `Playback source loaded`，避免将装载完成描述成首声完成。
- 原 characterization 已翻转为正向回归，并增加解析中系统暂停/恢复、装载中暂停、失败重试、慢 ID 被点歌/系统停止取代、ID 查询中暂停和 ID 错误传播等场景。

验证（Windows，Flutter 3.47.2 / Dart 3.13.2 / Cargo 1.93.1）：

```powershell
$env:NO_PROXY='localhost,127.0.0.1,::1'
$env:HTTP_PROXY=''; $env:HTTPS_PROXY=''; $env:ALL_PROXY=''
flutter test --no-pub test/playback_switch_diagnosis_test.dart test/playback_loading_test.dart test/playback_restore_test.dart test/player_queue_test.dart test/playback_state_persistence_test.dart test/playback_settings_test.dart test/audio_mixing_settings_test.dart test/media_notification_test.dart test/mv_playback_controller_test.dart
flutter analyze --no-pub lib/services/player_service.dart test/playback_switch_diagnosis_test.dart
cd rust
cargo test -p baka-ffi playback -- --test-threads=1
```

结果：Flutter **49/49**，Rust **18/18**；修改文件静态分析通过。主机测试验证命令顺序和请求语义，真机停止声音/首声、系统焦点中断与弱网矩阵仍待验证。

剩余边界：本次不承诺网络音源立即出声，不调整音质策略或重复详情请求，不添加平台装载全链路 deadline 和完整脱敏性能日志，也未统一所有页面的错误提示。30 秒 ID 查询 timeout 隔离晚结果，但不等于底层插件任务已物理取消。真机测量及这些独立优化项继续按原报告第 4 节跟进。

## 原诊断：结论与范围

基线：`16a4c86`。本次只添加诊断报告和行为刻画测试，不调整生产播放逻辑；工作区原有改动保持原样。

**已确认主因：暂停旧歌的时机在音源解析之后，而不是接受新点歌意图时。**
网络、音质降级、插件冷启动、缓存和媒体探测的耗时因此全部表现为“旧歌继续播放”。这不是一个固定的切歌动画延迟，也没有证据表明主要原因是双播放器混音。

证据层级：
- Flutter 受控解析器 + 模拟 AudioPlayer：验证服务命令顺序、当前曲目、已安装音源和播放意图；不测真实音频输出。
- Rust 本机测试：验证本机源码中的解析、缓存、队列和插件并发行为。
- 源码审查：补充入口、媒体代理、失败处理和可观测性风险。
- 尚未采集受影响用户的安装包版本、设备、插件配置或网络时序；没有真机首声/停止声音测量。下述常量是代码预算，不是用户实测分布。

## 1. 完整调用顺序

普通搜索、音乐库、歌单点歌：

```text
UI onTap
  → playFromList / playQueue / playAt
  → Rust 同步队列命令（选择/替换队列）
  → _playCurrent
      1. 更新 Dart token、Rust generation、pending token
      2. currentTrack 更新为新歌，恢复位置设为 0
      3. 旁路启动持久化、歌词、详情、封面等
      4. cancelPendingLoad（只有 _loadingSource == true 才 stop）
      5. await resolveDetailed → Rust __playbackResolve
         缓存 / 插件初始化 / URL / 降音质 / 详情补全重试 / 换源 / 媒体准备
      6. 等待 _sourceTail → handler.playTrack
         await player.pause ← 正常播放的旧歌直到这里才收到暂停
         await player.setAudioSource ← 平台加载/缓冲
         检查 token → 发出 player.play
      7. 更新 metadata、音质、历史、持久化
```

关键位置：
- `lib/services/player_service.dart:91`：`cancelPendingLoad` 对正常播放状态不采取动作。
- `lib/services/player_service.dart:698`：`_playCurrent` 先解析后调用 `playTrack`。
- `lib/services/player_service.dart:191`：真正暂停在 `playTrack` 开头。
- `lib/services/player_service.dart:509`：按 ID 播放还有额外前置异步查询。
- `lib/services/player_service.dart:903`：同步队列序列化在播放切换之前；大列表的 UI 线程成本值得单独测量。

必须区分两个指标：

```text
点击 → 旧歌静音 ≈ 入口/队列成本 + 音源解析 + sourceTail 等待 + 暂停确认
点击 → 新歌首声 ≈ 上述时间 + 平台装载/缓冲 + 音频会话激活 + 输出延迟
```

提前暂停可以消除“旧歌拖尾”，但并不代表新歌无需网络即可立即出声。

## 2. 为什么有的人长、有的人短

| 因素 | 源码证据与影响 |
| --- | --- |
| 缓存/预取 | `rust/crates/baka-ffi/src/playback.rs`：URL 缓存 45 秒、最多 32 项；临近结束剩余 20 秒内预取下一曲。命中和首次任意点歌的成本差别明显；缓存不是长期离线缓存。 |
| 音质和返回速度 | 默认偏好 `master`；按已知支持音质过滤后依次尝试，不是每首必试所有档位。`getMediaSource` 每次最多 3 秒，三档慢失败就可能花去约 9 秒。 |
| 补全信息后重试 | Rust 并行启动最多 8 秒的详情任务。直接解析失败后，可能等待详情，再对补全后的 track 重走音质梯度。首个直接解析成功时不等详情。 |
| 跨插件换源 | 原平台失败后按目录次序搜索其他平台，单次 search 预算 8 秒，每平台最多检查前三条候选并解析；并非竞速返回最快源。插件集合、顺序及 LX 选择影响结果。 |
| 总解析预算 | Rust `request.run` 总预算 30 秒，覆盖上述尝试和媒体准备；不是点击到首声的全链路上限。队列、FFI 调度、平台加载等不在该计时区间内。 |
| Android 媒体探测 | `softwareFlac: true`。`baka-proxy/src/flac.rs:93` 对 FLAC/不透明 URL 额外请求头部，探测预算 5 秒；明确的 MP3/M4A 等扩展名跳过。URL 是普通音频也可能先探测，应按实际格式及 URL 路径判断。 |
| 加密媒体准备 | `baka-proxy/src/lib.rs`：QMC 获取长度、CENC 读取容器布局，均需要额外上游请求，随后平台经本地代理读音频。不同文件、Range 支持、CDN 路径会有差异。 |
| 插件冷启动 | `lazy_plugin.rs:78`：共享初始化由 blocking task 完成；第一次调用与已热启动不同。播放 attempt 的计时包含 host.get。 |
| 缓存 URL 失效 | 平台加载缓存地址失败后，Dart 会 fresh 解析并再加载一次。这会拉长新歌首声时间；到此阶段旧歌已经被暂停，应与旧歌拖尾分开分析。 |
| 平台加载/焦点 | `setAudioSource` 没有本层独立超时；`MixingAudioPlayer.play` 还等待音频设置队列及会话激活。平台有自己的行为，但当前应用层 30 秒预算不覆盖它们。 |

普通点歌的歌词和 Dart 详情并没有被 `await` 成为解析前置条件。Rust 对详情也有并发直达路径，所以“先完整加载歌词/详情再播”不是普通点歌主因。
不过 Dart 与 Rust 会分别请求详情，且快速切歌留下的歌词/详情任务未全程跟随播放 token 取消；同一插件的同步 JS 工作、网络请求和资源竞争仍有额外成本，需现场计时确认贡献。

## 3. 已复现缺陷与关联风险

### P1：旧歌拖尾、音画身份错位（受控测试确认）

在解析器 gate 保持未完成时：`currentTrack` 已为 B，`metadataTrack` 和已安装 URL 仍为 A，播放器仍为播放态，暂停计数未增加。释放 gate 后才暂停 A 并安装 B。

`position` 在此期间可被 `_resumePositionMs` 映射为 0，而 `duration`/playing/系统媒体状态仍来自旧平台音源。仅有新歌标题或保留页面 State 不表示新歌已经加载。

### P1：解析失败仍保留旧歌声音（受控测试确认）

`_playCurrent` catch 只设置 `playbackError`，保留新歌选择；不停止旧源，也不回滚身份。失败之后旧歌可继续到用户操作或曲目结束，而非仅拖尾到 30 秒。

搜索页、歌单页主要依赖 try/catch 弹错，但 `_playCurrent` 吞下异常；音乐库页有额外检查 `playbackError`。全仓检索未发现统一订阅该 notifier 的错误提示层，入口间提示不一致（源码确认，尚未逐页真机验证）。

### P1：解析期间暂停意图丢失（受控测试确认）

用户在 B 解析期间暂停了 A；`togglePlayPause`/handler.pause 没有更新 B 请求捕获的 `autoPlay=true`，B 返回后仍自动播放。

**因此只把 pause 前移并不构成完整修复**：还需要请求级 desiredPlaying，使 UI/系统暂停、恢复、MV、停止共享一致语义。否则加载期间点播放也可能重新启动尚未替换的旧源。

### P1：按 ID 查询尚未纳入 latest-request 保护（源码确认）

`playById` 先 await `__playById`，之后才通过 `playAt`/appendPlay 建立播放 token。`music_input.rs:114` 对队列外 ID 会等待 `getMusicInfo`，这里没有套用播放解析的 30 秒预算。

推导时序：先提交慢 ID 查询 → 用户点另一首或 stop → ID 查询后来返回 → 再调用 playAt，覆盖后来的选择/恢复播放。普通 `_playToken` 的保护覆盖不到这段前置等待。尚未加入该入口的端到端复现测试。

### P2：超时、取消及诊断信息不完整（源码确认）

- `_sourceTail` 串行安装避免平台加载互相踩踏；若旧平台 stop/load 长期不返回，新任务仍可能等待。当前应用层没有整个切换过程的独立截止时间。
- Dart token、Rust generation 和 `playTrack.isCurrent` 已有多道过期保护。受控测试确认普通请求的晚结果不覆盖最新选择，stop 后不再自动播放；现有 handler 测试验证了中断正在加载的源。
- `playTrack` 对成功 play 的判断只是发出命令。`MixingAudioPlayer` 会异步等待激活，且 play 的异常被 catch 消化；当前 `Playback ready` 日志不是“已经有声音”。
- ready 日志只在 debug 且成功路径输出；Rust timings 成功时才返回，stage 中缺少音质/尝试序号及入口到暂停、首声等指标。失败/取消的慢请求恰好缺少完整分段证据。
- 现有测试集中验证拿到 URL 后的 handler，没有覆盖点击到 URL 返回前的正常播放旧源。本次新增测试补出了这个盲区。

## 4. 建议的修复顺序（本次未实施）

1. 在接受有效的新曲选择时立即失效旧请求并发出暂停；暂停旧声音不等待歌词、详情、网络、历史或持久化。区分手动换曲与同曲音质切换的产品语义。
2. 引入明确的请求状态：selected / resolving / loading / ready / failed，以及独立 desiredPlaying；实际 installed track 与 selected track 保持可区分。暂停、恢复和系统按钮基于该状态机。
3. 将按 ID 查询等所有入口前置工作纳入同一个请求身份；任何晚返回结果都先检查身份，再修改队列/播放。
4. 定义失败策略（保留新选择并静音，或显式回滚），统一错误提示。失败后不留下“B 标题 + A 声音”的隐式状态。
5. 保留已有 Rust 解析/质量/缓存/媒体准备架构，分段计时后再优化重试和重复详情；不要以缩短所有网络超时替代命令时序修复。
6. 新增平台装载和取消的 deadline/可恢复状态；超时的 Future 不等于原生动作已取消，应继续用 generation/安装序列隔离晚事件。
7. 将本次 characterization 的三个缺陷断言翻转成目标行为，并补 ID 查询晚返回、快速 A→B→C、加载期间暂停/恢复、失败、缓存失效、MV 与系统控制交错回归。

建议诊断事件：`requestAccepted`、`pauseIssued/Confirmed`、`resolveStart/End`、provider/quality/attempt、cache hit、`prepareSource`、`sourceTailWait`、`loadStart/End`、`sessionActivation`、`playIssued`、首个有效进度/真机音频证据、error/cancel。日志只保留不透明请求 ID、耗时和脱敏分类，不记录签名 URL、Cookie、密钥或完整请求头。

## 5. 验证记录

环境：Windows 主机；Flutter 3.47.2 / Dart 3.13.2；Cargo 1.93.1。

新增 `test/playback_switch_diagnosis_test.dart`：单个串行 characterization 用例含三项缺陷场景、普通 latest-request 及 stop 保护。解析用 Completer gate，AudioPlayer 用模拟命令状态；通过表示缺陷复现符合当前代码，不表示修复完成。

```powershell
# 仅对当前测试进程绕开本机代理，避免测试器本地 WebSocket 被转发。
$env:NO_PROXY='localhost,127.0.0.1,::1'
$env:HTTP_PROXY=''; $env:HTTPS_PROXY=''; $env:ALL_PROXY=''
flutter test --no-pub test/playback_switch_diagnosis_test.dart test/playback_loading_test.dart test/playback_restore_test.dart test/player_queue_test.dart
flutter analyze --no-pub test/playback_switch_diagnosis_test.dart
cd rust
cargo test -p baka-ffi playback -- --test-threads=1
cargo test -p baka-ffi playback
```

结果：
- Flutter 上述四个文件共 **9 个测试通过**；新增文件静态分析通过。
- Rust 串行 **18/18 通过**；第二次并行 **18/18 通过**。
- 保留异常记录：首次 Rust 并行 **17/18**，`source_resolution_is_independent_of_metadata_and_times_out_after_three_seconds` 在等待 `infoStarted` 的 2 秒断言失败；单独重跑通过。此为待跟踪的测试/调度不稳定信号，尚未证明与用户拖尾同因。
- 首次 Flutter 测试器因本机代理造成 localhost WebSocket HTTP 400，测试未装载；仅清除该进程代理后通过，不将其记为业务用例失败。
- 未修改导航、设置界面或平台工程。本次不宣称设备验证、网络性能优化或缺陷修复完成。

下一步真机矩阵：同一安装包/插件分别测冷启动、热缓存、普通/无损/加密曲；正常/弱网；搜索/队列/歌单/按 ID；正常切歌/连点/暂停/停止。分别采集点击到旧歌静音、点击到新歌首声的中位数及尾部延迟，附 OS、应用/native 构建版本和脱敏插件配置。这样才能将确定的应用时序缺陷与具体用户的网络/平台额外延迟分离。
