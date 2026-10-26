# AC-4 算法复查与集成选型

日期：2026-10-26。关联：[原实施计划](AC4_RUST_DECODER_PLAN.md)。

> 当前进度：第二轮优化已在上游提交为 `62b19a7`，核心已直接导入本项目。
> Android 已实现 Media3 原生 renderer + JNI 路径，并在不支持系统 AC-4 的真机上验证本地播放与 seek。
> 实际落地选择及验证见文末“第二轮优化与 Android 集成”；前面的代理设计保留为最初选型记录。

## 决策边界

用户要求：**系统支持 AC-4 时直接播放；不支持时才启用应用内 Rust 解码。**
直接集成指源码和构建集成，不代表所有 AC-4 都经过 Rust。Flutter 继续负责现有播放界面和交互，Rust 负责解密、解复用、解码、时间轴和 PCM 输出；平台能力查询按本项目原生平台通道实现。不另建解码设置页、播放器或 Dart PCM 数据通道。

第一轮完成核心热点检查、FFT 工作区复用优化和接入方案设计，当时尚未实现应用接入。原计划中的历史 SNR/性能属于既有记录，不能当作本次重测结果。第二轮实施状态单独记录在文末。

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

## 初始候选：源码内置 + 现有 Rust PCM 代理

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

## 第一轮验证

- 独立仓库原先没有提交历史；已将验证过的原实现保存为 `63c65b7`，本轮优化单独提交为 `bb6675c`，可直接比较两者差异。未推送。
- `cargo test --release`：18 个核心单测、decoder fuzz、demuxer fuzz 和新增 2 个分配测试全部通过；fuzz 使用默认每阶段 20,000 次。
- `cargo clippy --release --all-targets -- -D warnings`：通过。
- 两个修改的 Rust 源文件和新测试通过定向 rustfmt；全仓 `cargo fmt --all -- --check` 存在既有格式差异，本次未批量格式化其他文件。
- 完整 CM_SIMPLE 音乐样本：5852 帧，0 waiting/0 errors；优化前后 f32 WAV SHA-256 相同：`1cb9795e8ae8a6a3d6ac704437305c13e3c4bcdc482eac269ebbece07e2a00a0`。
- 内嵌 p83 A-SPX、ATSC3 5.1/v2/balance A-SPX 片段各 7 帧，均无等待或解码错误；前后 f32 输出逐位一致。没有重跑完整广播流或独立参考解码器 SNR。
- 相同 release 配置、完整音乐样本、4 组交替 old/new，每次 5 轮，取每次 min 后再取中位数：`0.649s → 0.565s`，耗时约减少 **12.9%**。原始 min 对依次为 `0.643/0.562`、`0.655/0.546`、`0.661/0.576`、`0.597/0.568` 秒。仅属 Windows 主机测量，不能推定移动设备收益。
- 本机工具链：rustc/cargo 1.93.1，Intel Core i9-13900HX，独立仓库默认 release profile；未添加 `target-cpu=native`。
- `verify-quality` 扫描 9 个 Rust 文件：无 error，2 个既有文件长度 warning（decoder 和静态表）。脚本原始启动受宿主 Node ESM 配置影响；将脚本和共享库复制到临时 CommonJS 包后运行，未修改技能文件。
- 第一轮结束时应用接入和设备验证待实施；下面记录第二轮进展。

## 第二轮优化与 Android 集成（2026-10-26）

### 先优化，后导入

上游 `62b19a7`：VLC、KBD 窗和量化表通过 `OnceLock` 延迟共享；每个 decoder 继续独占全部跨帧状态和 FFT scratch。一个本地 FFT planner 复用各 IMDCT 尺寸规划，去掉 40 次占位变换构造；长 VLC 码表从逐位全表扫描改为二叉树查找，同时保留非法码字的消费位数。基准命令修复 0/非法轮数、吞解码错误以及多轮 peak 错误。

Windows i9-13900HX、rustc/cargo 1.93.1：三组进程中的热创建中位数分别为 `2823/187`、`2617/191`、`2738/188` 微秒；取中位数为 `2738 → 188 µs`，约减少 93%。冷创建中位数 `3340 → 2436 µs`。持续解码速度测量有波动，不宣称本轮有稳定的额外吞吐收益。

完整 5852 帧音乐、p83/ATSC3 片段以及重复 p83 的 3500 帧输入，优化前后均无解码错误且 f32 输出逐位一致。上游 `cargo test --release`（19 核心单测、2 CLI 单测、2 鲁棒性测试、2 分配测试）和严格 clippy 通过。长 VLC 新增 1..24 位、负符号、非法前缀和 10,000 随机输入的参考差分测试，包含消费位数。

### 最终采用 Android 原生 renderer

检查现有 vendored just_audio 后，其 Media3 factory 已有原生 renderer 接缝。最终保留“普通 workspace crate 直接导入”，Android 播放接入改选原生 `DecoderAudioRenderer`，暂不新增 AC-4 PCM HTTP 代理：让现有后端继续管理 MP4/raw 解复用、时间戳、seek、原文件 FD、HTTP Range、AudioSink 和媒体会话。核心不依赖 Flutter；Dart UI 与播放控制无需新增逐帧调用。

- `rust/crates/baka-ac4-core/` 纳入主仓库，`UPSTREAM.json` 锁定完整上游 commit 和 17 个导入文件的 SHA-256，应用补丁为空；许可证保留。`scripts/sync-ac4-core.py --check` 验证导入；同步会拒绝覆盖已修改导入文件或导入未提交的上游核心。构建不依赖旁边的独立仓库。
- `BakaAc4AudioRenderer` 排在原系统 renderers 后。按实际 Media3 `Format` 查询平台 codec 支持；支持或 unknown 都先走平台。能力查询不创建 Rust decoder。平台已有 passthrough 路径仍保留优先级。
- 明确不支持或确认 AC-4 codec 失败后选中 Rust。`BakaAc4Policy` 每来源最多允许一次 codec 回退；排除网络、权限、source、取消、DRM 和 AudioTrack/sink 错误。回退保留原来源、位置和 playWhenReady；新 load 或队列条目切换恢复平台优先，不持久化设备黑名单。
- Media3 `SimpleDecoder` 提供两个输入、两个输出缓冲及工作线程。JNI 使用 direct ByteBuffer；Rust 接收最大 1 MiB 压缩帧，输出最大 `2048 × 12 × 4` 字节的交错 f32，检查范围、容量、指针不重叠、有限值和流内 layout 一致性。不静默双声道下混，不启用 QMF bypass。
- flush 后重建 Rust 可变状态；等待 iframe 的包标记为无输出，保留输入时间戳。release 先等待解码线程结束，再释放 native handle。PCM 不经过 Dart，不落完整 WAV。应用自身来源读取/解密策略继续生效；测试代码的独立样本副本不是产品音乐导入行为。
- 构建检查同时要求 ARM64/x86_64 库包含 AC-4 JNI 三个符号；R8 保留对应 native 方法名称。iOS、Windows/macOS 的播放后端没有新增软件回退，不将 Android 集成描述为全平台完成。

### 集成验证与剩余证据

- 主项目 `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ac4-core --release`：通过；导入源码校验通过。
- `cargo +1.99.0 test -p baka-ffi ac4_decoder --lib`：通过；验证核心 PCM 到交错字节完全一致、重置隔离和缓冲边界。Debug 上游解析存在大栈临时变量，测试按上游惯例使用 64 MiB 专用线程栈；Android 打包采用 release 优化 native 库。真机测试另外覆盖实际 Android 线程，不能将 Debug 测试配置当作设备保证。
- `cargo +1.99.0 check -p baka-ffi --target aarch64-linux-android`、两个 Android ABI 的 release native 构建通过。应用工具链 1.99 的 clippy 存在仓库既有告警；`--no-deps` 检查通过，新建 `ac4_decoder.rs`/`ac4_jni.rs` 无告警。未将全仓严格 clippy 描述为通过。
- `:just_audio:testDebugUnitTest` 通过，包含 3 个能力/错误路由测试、1 个 fake bridge 生命周期/时间戳/flush 测试和既有 diagnostics 测试。
- Debug 应用及独立 Android test APK 构建通过。专用 instrumentation 只操作明确的测试样本，不启动 Flutter、不修改用户队列/授权。通过 `-PbakaInstrumentationRunner=com.ryanheise.just_audio.BakaAc4Instrumentation` 选择；默认原有 SAF recovery runner 保留。
- Android 17/API 37 ARM64 真机：系统能力 `platformSupported=false`；7 个 A-SPX 帧成功 JNI 解码，实际 51200 Hz/2ch，flush 后 PCM 一致。本地完整音乐由 `baka-ac4-rust` 播放，AudioTrack 初始化与推进事件均观测到；前跳 120s 后约 121.2s、后跳 1s 并恢复后约 1.6s，无解码错误。这是专用 Media3 后端测试，不等同于完整 Flutter 页面、用户听感或扬声器布局证明。
- `verify-module` 通过；`verify-quality` 无 error，保留 decoder/静态表的既有长度 warning；Java 安全扫描通过。技能扫描器不支持 Rust，Rust JNI 的地址/容量/重叠/生命周期由人工审查、编译和边界测试检查，不能把“扫描 0 文件”当作通过。

- 同一真机 HTTP Range origin 测试通过：`transport=http`、`playbackDecoder=baka-ac4-rust`、AudioTrack 初始化与推进均为 true；120s 前跳后约 120.9s、1s 后跳恢复后约 1.6s。测试 origin 为独立 instrumentation 的有界 loopback server；不是生产代理或完整互联网/CENC 链路的设备证明。
- `D:/flutter/bin/flutter.bat build apk --release --target-platform android-arm64 --split-per-abi` 成功，产出 `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`（21,966,909 bytes），R8 已运行。R8 mapping 核对 JNI 类和 native 方法名；设备测试宿主为 Debug APK、内置库为 Rust Release，不将其表述为完整 R8 APK 的端到端设备验证。

仍需另一台实际支持系统 AC-4 的设备证明直放路径；当前主机路由测试覆盖“支持时不选择 Rust”，不能代替该设备证据。object coding 不支持、ACPL 成功路径真实样本缺失、多声道/复杂 seek 的更多真实内容、后台通知与完整 Flutter 听歌旅程、长期功耗/内存和其他平台软件回退继续保持待验证。本轮不更改 iOS 状态文档里的既有未提交工作。

复验方式（先运行 `scripts/build-plugin-android.ps1`，默认 Rust 1.99.0，可配置 `-RustToolchain`/`-Ndk`）：

```powershell
python scripts/sync-ac4-core.py --check
cd android
./gradlew.bat :just_audio:testDebugUnitTest --no-parallel
./gradlew.bat :app:assembleDebug :app:assembleDebugAndroidTest '-PbakaInstrumentationRunner=com.ryanheise.just_audio.BakaAc4Instrumentation' --no-parallel
```

安装 Debug/test APK 后，可通过 `adb shell am instrument -w cc.baka.music.test/com.ryanheise.just_audio.BakaAc4Instrumentation` 复验内嵌原生帧。完整播放测试需要把专用测试 MP4 放到目标应用 cache，再加 `-e fixture /data/user/0/cc.baka.music/cache/baka-ac4-validation.mp4`；加 `-e transport http` 测试 Range origin。测试不会读取未指定的用户音乐。原始诊断、APK、设备测试样本均不纳入 Git。


## iOS native integration (2026-10-26)

### Playback ownership

- Keep AVPlayer/just_audio as the player for timing, speed, volume, background audio, lock-screen controls, route changes and interruptions. Reuse the existing Rust loopback PCM transport rather than introducing a second audio session or player.
- Apple playback preparation identifies actual AC-4 syncwords or an `ac-4` MP4 sample entry. It attaches a lazy compatibility URL while preserving the original source as the first attempt. Discovery never creates an AC-4 decoder; a platform-supported stream does not request the fallback.
- Only identified AC-4 sources may retry on Darwin decoder/format errors (-11828, -11833, -11821). HTTP, authorization, cancellation, interruption and unknown errors do not trigger software decoding. The native plugin unwraps a concrete AVFoundation cause, with network/protected/interruption causes taking priority.
- Both load-time and late first-frame failures permit one fallback. Preserve position and current play intent; recheck selection identity before publishing/playing. Pausing or losing an output during the replacement must not cause autoplay. A failed AVQueuePlayer instance is recreated with its source-independent settings before loading again.
- Rust owns packet indexing, decoding and interleaved float32 PCM. A WAVEFORMATEXTENSIBLE header carries the decoder speaker mask and a fact chunk; no implicit downmix, bypass, complete PCM cache, music copy or Dart PCM transfer is introduced.
- HTTP(S), opaque URLs and decrypted loopback MP4 sources reuse native headers and existing workspace guards. `__appleLocalPlayback` accepts file URLs only, reads the original file, and uses the existing `baka_call` ABI (no new exported C symbols). This entry is called by the shared iOS player for local files before the platform attempt.

### Bounds, seeking and cancellation

- Support non-fragmented MP4/M4A (`stsz`, `stsc`, `stco`/`co64`, constant `stts`) and raw sync-framed AC-4. Metadata is bounded to 32 MiB, packet count to 1,000,000, packet size to 1 MiB, PCM workers to four, and each response to two queued PCM chunks. HTTP input uses the existing bounded read window and response-drop cancellation.
- MP4 reads the sample tables without fetching its complete media payload. Raw elementary streams require an up-front sync-header scan with a 256 KiB read window to determine exact length. PCM output is generated only on demand.
- Every Range response starts with fresh decoder history and replays from the initial iframe before discarding pre-roll. This conservatively preserves QMF/overlap state and exact PCM for forward/backwards, unaligned and concurrent byte ranges. Long-distance seeks incur replay/network cost; checkpoint acceleration and device power measurements remain future optimizations.
- Exact output size, Content-Length, HEAD, suffix/byte Range and 416 behavior share the existing transport contract. Dropping a response or revoking its workspace permit terminates PCM work and releases the worker slot. The native transport denies revoked sessions before lazy decoder initialization.

### Validation and remaining Apple evidence

- Host tests exercise real AC-4 fixture decoding against core PCM, raw and synthetic MP4 original-file input, authenticated HTTP input, exact seek ranges, concurrency/cancellation, lazy initialization, bounded malformed metadata, and workspace revocation.
- Flutter tests exercise platform success, allowed/denied error codes, late fallback, retained position, pause intent, stale replacement and terminal fallback failure. Existing iOS route/interruption regression and Apple ABI/build-script contracts are included in validation.
- Windows host checks do not establish Apple compilation, simulator playback or device output. Verify iOS Release/XCFramework linking and actual AVPlayer float PCM WAV acceptance on Apple hardware, then local/HTTP/CENC playback, long seeks, background/lock-screen controls, wired/Bluetooth route changes and interruptions.
- Non-identity edit lists/trimming, variable frame timing, fragmented MP4/HLS AC-4, unknown layouts above eight channels, missing initial iframes, output layout changes and RIFF sizes above 4 GiB are not supported by this transport. Unsupported fallback discovery leaves the original source available to the system decoder. Existing object-coded/A-JOC and ACPL real-stream validation limitations still apply.
- Apple build/device verification and existing iOS parity/free-account signing/renewal work remain open; this integration is not a claim of full AC-4/Atmos support.
