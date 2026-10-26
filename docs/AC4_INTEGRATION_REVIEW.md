# AC-4 算法复查与集成选型

日期：2026-10-26。关联：[原实施计划](AC4_RUST_DECODER_PLAN.md)。

## 决策边界

用户要求：**系统支持 AC-4 时直接播放；不支持时才启用应用内 Rust 解码。**
直接集成指源码和构建集成，不代表所有 AC-4 都经过 Rust。Flutter 继续负责现有播放界面和交互，Rust 负责解密、解复用、解码、时间轴和 PCM 输出；平台能力查询按本项目原生平台通道实现。不另建解码设置页、播放器或 Dart PCM 数据通道。

本次完成核心热点检查、FFT 工作区复用优化和接入方案设计，**尚未实现应用接入，也没有移动设备验证**。原计划中的历史 SNR/性能属于既有记录，不能当作本次重测结果。

## 实际仓库与代码证据

- 当前独立源码位于 `D:/Github/Music/baka-ac4`；本次检查时 `rust/baka-ac4/` 不存在。原计划中“已嵌套并忽略”的描述需要在正式接入时替换，不能用忽略目录作为发行构建依赖。
- 核心 API：`baka-ac4-core/src/decoder.rs` 的 `decode_frame_into` 可复用调用方平面 PCM 缓冲；`FrameInfo` 返回采样率、声道 mask、样本数和关键帧信息。
- `qmf.rs` 和 `imdct.rs` 已是 FFT 算法，继续用小 FFT 替换现有实现不应先于移动设备 profiling 和精度回归。
- `baka-ac4-cli/src/mp4.rs` 是最小 AC-4 MP4 sample-table 解析器；CLI 入口 `load` 会整文件读取。它不是可直接移植到播放器的按需解复用/网络读取层。
- 主应用使用 `just_audio`；`lib/services/audio_compatibility.dart` 已有一次格式/renderer 失败回退和请求过期检查。
- `rust/crates/baka-proxy/src/lib.rs` 已提供 Rust loopback、Range、会话策略和 CENC 转换；`local_alac.rs` 展示了从原文件/asset offset 读取的 PCM 适配方式。应扩展这些入口。

以上路径中解码器文件相对独立仓库 `crates/`，应用文件相对本仓库根目录。

## 算法检查与优化

### 已实现：复用 FFT 内部工作区

原实现的 `RefCell<Vec<Complex32>>` 只保存 FFT 输入输出。RustFFT 6.4.1 的 `Fft::process` 会创建内部 scratch Vec，然后调用 `process_with_scratch`；所需 scratch 为零时可以没有实际堆分配，因此分配次数取决于目标和 FFT planner。

现在 QMF analysis、synthesis 和 IMDCT 都在构造时按 `get_inplace_scratch_len()` 扩展缓冲，执行时用 `split_at_mut` 分离数据和工作区，调用 `process_with_scratch`。保留原 FFT 计划、旋转因子、浮点运算顺序、默认 QMF 路径和公开 API。

新增 `transform_allocations.rs`：从首次调用起统计当前线程的 alloc、alloc_zeroed 和 realloc，覆盖两个 QMF 入口及 `TRANSF_LENGTH_48KHZ` 中全部去重长度。它约束的是变换阶段无分配，**不宣称整个解码器在所有配置下无分配**。

依据：[RustFFT Fft 文档](https://docs.rs/rustfft/6.4.1/rustfft/trait.Fft.html)。本机 registry 中相同版本源码也已核对。

### 接入前仍需处理/验证

1. **有状态 seek**：解码依赖跨帧状态，不能把目标时间换算成一个压缩字节位置就开始。当前 `flush()` 只重置 iframe/sequence 标记，不能据此保证跨 seek 完整隔离；第一版建议重建 decoder，从目标之前可用的 iframe 开始预滚并丢弃到目标样本。预滚长度、滤波器延迟、首尾裁剪需要对照顺序解码验证，再决定是否引入快照。
2. **覆盖边界**：object coding 当前明确返回 unsupported；ACPL 成功路径缺乏真实流验证。Rust 回退不是全 profile 支持保证。应保留 typed unsupported 原因，不把错误输出当静音或播放成功。
3. **基准可信度**：CLI `bench` 当前吞掉单帧错误，`rounds=0` 会索引空数组，多轮结束的 peak 也不能代表实际峰值。下面记录的基准只用于已单独确认无错误的相同输入；正式性能门禁应先修复这些统计问题。
4. **冷启动与内存**：decoder 创建时预计算多尺寸变换；本次把 FFT scratch 分配移到构造时。移动设备应同时测初始化耗时、常驻内存、首次出声、seek 和耗电，不能仅用桌面实时倍数决定是否上线。
5. **精度默认值**：保留完整 QMF 路径。`set_qmf_bypass(true)` 是改变输出的路径，不能在自动回退中偷偷启用。

## 推荐：源码内置 + 现有 Rust PCM 代理

### 源码维护

把核心作为普通、受 Git 跟踪的 `rust/crates/baka-ac4-core/` workspace member，随现有 Rust 库构建。独立 `baka-ac4` 保留 CLI、测试、工具和独立发布。

独立仓库为算法上游；主应用通过显式同步导入一个已验证版本。每次导入记录 upstream commit、核心目录校验值、补丁列表和回归结果；同步时遇到应用内改动必须失败并要求处理差异。核心修复回到上游，应用网络/会话逻辑留在 `baka-proxy`，防止两份算法长期分叉。两边的 Cargo manifest 分别适配 workspace，不直接复制其 workspace 继承配置。

应用和独立仓库都应能在干净 checkout 独立构建。不要使用 `../baka-ac4` 绝对/相邻路径作为正式发布依赖，也不要依赖被 `.gitignore` 忽略的嵌套源码。保留已有许可证及来源声明。

### 播放决策

| 状态 | 动作 |
|---|---|
| 实际格式明确受系统和当前播放后端支持 | 直接提交原来源；不创建 Rust decoder，不预解码 PCM |
| 已确认当前格式不支持 | 延迟创建 Rust 解码会话，使用现有播放器播放其 PCM URL |
| 能力未知/查询失败 | 先尝试系统播放；仅在明确格式或解码失败后回退一次 |
| 声明支持，但实际解码失败 | 当前来源允许回退一次；保留播放位置、播放意图及请求身份 |
| 网络、权限、来源失效、请求取消 | 走原错误/恢复逻辑，不据此判断系统不支持 AC-4 |
| Rust 不支持此 profile 或解码失败 | 结束此次回退，提供真实失败结果；不得循环重试两个来源 |

Android 原生查询应使用实际 `audio/ac4` 格式参数，通过 `MediaCodecList.findDecoderForFormat`/`CodecCapabilities.isFormatSupported` 提供证据，再结合当前 Media3 renderer/输出路径。不能仅看 Android 版本、文件后缀、decoder 名字或有无 Dolby 字样。查询不需要试解码一段音频；失败应是 unknown，而非无条件 unsupported。

系统支持包括系统软件解码器，不限硬件解码。缓存按设备/系统、播放后端和实际 profile/声道/采样率等格式参数区分；输出路由变化时需重新评估 sink 能力，单曲失败不能永久禁用该设备所有 AC-4。

依据：[Android MediaCodecList](https://developer.android.com/reference/android/media/MediaCodecList)、[Media3 Renderer 能力契约](https://developer.android.com/reference/androidx/media3/exoplayer/Renderer)。以上路由设计是基于接口和本项目代码的方案，尚未实现。

### Rust 数据路径

`原始来源 → 现有授权/解密 → AC-4 解复用 → 有状态解码 worker → 有界 PCM 缓冲 → 现有 loopback/原生播放器`

- 系统直放时，原本必要的来源授权/解密仍保留，但绕过 AC-4 应用解码。
- 远程输入复用 `baka-proxy` 的 headers、Range、session guard、取消和上游错误处理；CENC 后处理应接在解密之后，避免重建网络栈或把密钥传给 Dart。
- 本地输入直接读原文件/授权 FD 的 offset/length，遵守不复制音乐文件的既有政策。PCM 使用有界内存缓冲，不落完整 WAV 副本。
- CPU 解码由受限 worker 独占 decoder；不在 async executor 的 I/O 路径持续计算，也不让多个 Range 请求并发修改同一个 decoder。seek 建新 generation，旧请求和旧 PCM 不能写入新会话。
- WAV/PCM Range 是解码后字节空间。必须从样本表与时间戳建立压缩帧索引，并处理 iframe 预滚、帧延迟和精确样本裁剪。不能复用加密字节 Range 的线性映射。必须验证 HEAD、206、416、Content-Length 和断连。
- 输出采用现有后端可接受、经过测试的 PCM 格式；以 decoder 实际 rate/mask/sample count 为准，明确声道顺序、首尾裁剪及溢出检查。不能仅从 MP4 声道计数推出 Atmos，也不能默认降为双声道。多声道兼容下混需要沿用已有显式兼容策略。
- Dart 保留来源选择和控制调用；逐帧 PCM、解析与时间轴留在 Rust。复用现有 UI、minibar、队列、通知、媒体会话和播放位置，不引入第二套组件。

## 其他可选方案

源码分发方式和播放接入方式是两个独立选择；下面方案均遵守系统优先。

| 方案 | 相比推荐方案的收益 | 代价与适用情况 |
|---|---|---|
| Git subtree 导入核心 + 同一 PCM 代理 | 主仓库包含源码，干净 clone 可构建，可通过 subtree 同步上游历史 | 需稳定导入目录和同步操作；适合频繁同步、希望保留两仓关系。独立仓库是 workspace，需规划核心前缀或导出分支 |
| Cargo Git dependency 固定完整 commit | 算法唯一源码，主项目只维护依赖与适配层 | CI/离线构建需要依赖缓存或 vendor，需处理私有/网络可达性；适合不要求核心在应用目录内直接修改 |
| Git submodule + path dependency | 明确锁定独立仓库版本，算法本地修改方便 | clone/CI 必须递归初始化；workspace 排除、路径和打包容易遗漏。优于忽略目录，但日常操作更复杂 |
| 原生播放器自定义 decoder/renderer，Rust 通过 JNI/C ABI 输出 PCM | 复用后端解复用、时钟和 AudioSink，减少 PCM HTTP 转换 | Android 要维护播放器扩展和插件接缝；其他平台另适配。适合代理版性能/seek 证据显示必须换路径时，当前不宜作为第一步 |

独立 FFI 动态库会新增 ABI、二进制发布和多平台加载维护，而本项目已有统一 Rust 构建，当前没有明显收益。整首转 WAV 会增加等待、存储和源文件管理负担，也不符合本地源政策，不推荐。

## 落地顺序与验收

1. 选定源码同步方式并冻结一个经过回归的上游版本；建议普通 workspace crate 导入，若强调频繁同步则选 subtree。
2. 先实现原生能力查询和三态决策。用 fake backend 验证系统支持时 Rust decoder 创建次数为零、unknown 先直放、失败最多回退一次；覆盖网络失败、切歌、取消和恢复位置。
3. 先实现本地原文件 MP4/raw AC-4 顺序播放与 seek，再接远程 Range 和现有解密链路。若本地 MP4 sample entry 不被现有 demuxer 识别，增加最小扩展并复用通用 I/O；不要把 CLI 的整文件 load 当作正式方案。
4. 验证完整播放旅程：首播、暂停恢复、跨 iframe seek、连续切歌、后台通知操作、重复 Range、来源失效、EOF、资源释放、原文件未复制；比较随机 seek 输出和顺序 PCM 对应样本。
5. Android 真机至少包含一台实际支持和一台不支持 AC-4 的设备；分别证明系统路径和 Rust 路径。记录格式、系统/后端版本、首声、CPU/内存/耗电与音频证据，设备标识不写进文档。

本轮不修改 iOS 实现，也不宣称 iOS 能力或设备验证。后续若开展 iOS 接入，先依项目要求读取并更新 `IOS_STATUS.md` 和 `IOS_WORK_PLAN.md`。

## 本次验证

- 独立仓库原先没有提交历史；已将验证过的原实现保存为 `63c65b7`，本轮优化单独提交为 `bb6675c`，可直接比较两者差异。未推送。
- `cargo test --release`：18 个核心单测、decoder fuzz、demuxer fuzz 和新增 2 个分配测试全部通过；fuzz 使用默认每阶段 20,000 次。
- `cargo clippy --release --all-targets -- -D warnings`：通过。
- 两个修改的 Rust 源文件和新测试通过定向 rustfmt；全仓 `cargo fmt --all -- --check` 存在既有格式差异，本次未批量格式化其他文件。
- 完整 CM_SIMPLE 音乐样本：5852 帧，0 waiting/0 errors；优化前后 f32 WAV SHA-256 相同：`1cb9795e8ae8a6a3d6ac704437305c13e3c4bcdc482eac269ebbece07e2a00a0`。
- 内嵌 p83 A-SPX、ATSC3 5.1/v2/balance A-SPX 片段各 7 帧，均无等待或解码错误；前后 f32 输出逐位一致。没有重跑完整广播流或独立参考解码器 SNR。
- 相同 release 配置、完整音乐样本、4 组交替 old/new，每次 5 轮，取每次 min 后再取中位数：`0.649s → 0.565s`，耗时约减少 **12.9%**。原始 min 对依次为 `0.643/0.562`、`0.655/0.546`、`0.661/0.576`、`0.597/0.568` 秒。仅属 Windows 主机测量，不能推定移动设备收益。
- 本机工具链：rustc/cargo 1.93.1，Intel Core i9-13900HX，独立仓库默认 release profile；未添加 `target-cpu=native`。
- `verify-quality` 扫描 9 个 Rust 文件：无 error，2 个既有文件长度 warning（decoder 和静态表）。脚本原始启动受宿主 Node ESM 配置影响；将脚本和共享库复制到临时 CommonJS 包后运行，未修改技能文件。
- 应用接入、系统能力查询、回退旅程和 Android/iOS 设备验证仍待实施。
