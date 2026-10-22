# 性能优化记录

## 2026-10-22: reduce native playlist sync metadata copies

`baka-core::playlist_sync::plan` now deserializes stored rows directly from the
borrowed request JSON instead of cloning that entire JSON subtree first. Incoming
tracks borrow their snapshot metadata until planning finishes, instead of cloning
every unique track's nested JSON. Row comparison, source ownership, duplicate
selection, positions and serialized output retain their existing behavior. No
cache, dependency, FFI interface or database schema change is involved.

Windows host, Rust 1.99.0 release: the same manual benchmark was added and run
before modifying production code, then run again afterward. Each fixture uses
nested metadata and an identical stored/incoming snapshot, three warmups and the
median of seven plans. Input construction and result assertions are outside the
timer; planning allocations and internal cleanup are included.

| Tracks | Before | After (final standalone run) |
| --- | ---: | ---: |
| 5,000 | 24.893 ms | 13.999 ms |
| 50,000 | 256.255 ms | 152.594 ms |

These separate-process host measurements suggest about 40–44% less time in this
specific planning fixture. Other post-change runs ranged from 14.0–16.5 ms and
140.1–178.9 ms respectively. They do not measure plugin/network loading, SQLite
commit time, peak memory, Flutter frame timing, startup or physical-device speed.
No wall-clock threshold is asserted. Existing owned row copies and JSON parsing
for semantic equality remain; this is not zero-copy synchronization.

Validation:

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-core --lib`:
  70 passed, 3 manual benchmarks ignored. New cases cover nested metadata,
  unchanged stored JSON bytes, first duplicate selection, request immutability,
  row defaults, invalid rows and malformed stored metadata.
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi playlist_sync --lib -- --test-threads=1`:
  6 passed, including native database commit, no-op bytes and transaction
  revocation. Two existing dead-code warnings in `video_download.rs` remain.
- `cargo +1.99.0 clippy --manifest-path rust/Cargo.toml -p baka-core --lib --tests -- -D warnings`:
  passed. Targeted rustfmt and `git diff --check` passed.
- Benchmark reproduction:
  `cargo +1.99.0 test --release --manifest-path rust/Cargo.toml -p baka-core playlist_sync_plan_measurement --lib -- --ignored --nocapture`.
- The verify-change/verify-quality Node scripts could not start because their
  CommonJS files inherit the user's ESM package scope. Diff review and Rust
  checks were performed directly; this is not a successful scanner result.

No APK/Apple build, installed native library replacement or device profiling was
performed. Application binaries need rebuilding to include this native change.

## 2026-10-19：流光背景按帧预计算旋转与漂移

优先处理 `player_flowing.frag` 中只依赖时间的计算：两层旋转的 sin/cos 和漂移的 sin/cos 共 6 次，由 `FlowingArtworkPainter` 每次绘制计算一次，通过 uniforms 传入。源码中的逐像素三角函数标量求值从 15 次减为 9 次；这不是 GPU 帧耗时下降 40% 的承诺，实际收益还取决于后端编译、纹理读取和其他渲染工作。

- 保留全屏输出分辨率、600×600 预处理纹理、两次纹理采样、空间 warp、流速、混合、暗角、物理像素抖动和暂停／恢复时钟。未采用低分辨率中间图，也未改变歌词布局、逐字动效或光晕。
- 用可复用的 Float32List 保存时间、阶段常量和相位，保留原单精度输入及运算舍入，避免 Dart double 相位在长时间累计后偏离 Shader 的 uTime。CPU 与光栅后端的三角函数近似仍有微小差异，不声称逐字节等价。
- 冻结 `f5de2ef` 的原 Shader 作为测试夹具，由当前 Flutter SDK 的 impellerc 编译到测试资产目录，不加入生产 pubspec。修改前先验证两条路径的像素完全一致；修改后比较两种合成封面经过真实背景预处理后的输出，覆盖横／竖／方形、1×／2×／3× 密度、60／120 Hz 起始帧以及累计 1／6／24 小时。新增实际全屏尺寸的横竖屏对照，并检查完全不透明。
- 小尺寸矩阵的最大单通道差为 3 个 8 位色阶，最大平均 RGB 绝对差为 0.00875 个色阶；测试同时限制局部误差与平均误差。未经预处理的锐利纹理会在最近邻采样边界放大浮点差异，不将该改动描述为任意输入纹理的严格像素等价。
- 1200×2607／2607×1200 的完整离屏帧，平均 RGB 绝对差分别为 0.003815／0.004363 个色阶，最大为 4；竖屏 3128400 个像素中只有 1 个达到 4。前后 PNG 及 64 倍差分图未见整体形态或配色变化，保留浮点近似差异；这仍是合成封面主机画面对照。

Windows 主机（Flutter 3.47.7 / Dart 3.13.5）成对计时：600×600 预处理纹理，3 次预热后交替执行 7 组取中位数，包含 uniforms、录制、软件光栅和像素读回，不设置耗时通过阈值。

| 输出尺寸 | 冻结原 Shader | 按帧预计算后 |
| --- | --- | --- |
| 1200×2607 | 1498.744 ms | 1327.950 ms |
| 2607×1200 | 1451.459 ms | 1346.873 ms |

这是主机离屏软件渲染测量，不能换算为 Android GPU 帧率或耗电收益。独立 Android arm64 Profile 探针首次安装被设备拒绝，2026-10-19 重试已成功，完成三轮运行；本次收尾另重启复测一轮，均输出 `complete`。原实现提交为 `9237773`，本次仅补齐验证记录。

### Android 独立探针实测（2026-10-19）

设备型号 2512BPNDAC、Android 17，Flutter 3.47.7／Dart 3.13.5。包名 `cc.baka.perf.flowing_shader_probe`，物理输出 1200×2608 与 2608×1200、DPR 3。探针使用同一张 600×600 合成封面预处理底图，冻结原 Shader 与生产 Shader 成对渲染。探针 Painter 与生产代码仅格式／注释不同，Shader 仅注释不同；未改动原应用安装及播放数据。

每轮检查横竖两种离屏尺寸，各取 0、1/120、12.345、3599.99、21600.123、86400.125 秒，共 12 帧对照。四轮的最大单通道差均为 1 个 8 位色阶，最大平均 RGB 绝对差均为 0.000003728 个色阶，单帧最多 27 个像素有差异。已查看原探针并排截图，未见明显配色或形态差异。横屏数据来自横屏尺寸离屏输出，不代表已验证设备旋转或完整播放页。

计时包含 uniforms、Picture 录制、`toImage` 和 `toByteData` 像素读回，每种尺寸先预热 5 对，再交替执行 15 对取各路径中位数。下表单位为 ms，均为原版 → 优化版：

| 轮次 | 1200×2608 | 2608×1200 |
| --- | --- | --- |
| 原第 1 轮 | 17.819 → 19.068 | 25.528 → 27.653 |
| 原第 2 轮 | 21.185 → 20.376 | 29.767 → 30.563 |
| 原第 3 轮 | 23.561 → 21.131 | 30.191 → 30.729 |
| 本次收尾复测 | 15.902 → 18.206 | 23.798 → 23.511 |

计时方向不稳定，样本分布重叠，**尚未证实真机提速**。它是包含同步与像素读回的设备离屏端到端耗时，不能称为纯 GPU Shader 耗时，也不能换算为应用帧率、120 Hz 达标或功耗收益。保留全分辨率优化，但不据此宣称设备性能验收完成；完整播放页 FrameTiming／GPU profile、真实封面、实际旋转及暂停恢复视觉证据仍待补充。

本地证据保留在忽略跟踪的 `artifacts/flowing-shader/`：`device-probe-20261019-run1.log` 至 `run3.log`、`device-summary-20261019.json`、`device-probe-20261019-closeout.log`、`device-comparison.png`。探针工程位于忽略跟踪的 `build/flowing_shader_probe/`，入口 `lib/probe.dart`；这些临时产物不随提交分发，也不是仓库内可独立重建的测试套件。已构建 APK 的 SHA-256 为 `21a33b48221c2f4be106ca00a0e800d63884f611d566ba2fb6feae12239bd990`。

本地复测：`adb shell am force-stop cc.baka.perf.flowing_shader_probe` 后执行 `adb shell am start -n cc.baka.perf.flowing_shader_probe/.MainActivity`，从该进程 logcat 收集 `FLOW_PROBE`，确认 12 条 `pixels`、2 条 `timing` 及 `complete`。本次重新运行下述七文件回归：133 项通过、4 项手动计时跳过；两文件定向 analyze 无问题。本次不扩展歌词测量缓存、逐字绘制或低分辨率渲染工作。

复现：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOW_SHADER_BENCHMARK=true test/flowing_shader_equivalence_test.dart`。计时默认跳过；另加 `--dart-define=BAKA_FLOW_SHADER_ARTIFACTS=true` 可将预处理输入及全屏前后 PNG 导出到忽略跟踪的 `artifacts/flowing-shader/`，截图编码不计入基准。

最终验证：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOW_SHADER_ARTIFACTS=true test/flowing_shader_equivalence_test.dart test/flowing_artwork_surface_test.dart test/flowing_background_loading_test.dart test/flowing_background_test.dart test/flowing_background_warp_test.dart test/flowing_background_blur_test.dart test/flowing_background_overlay_test.dart`：133 项通过，4 项手动计时跳过。两个变更 Dart 文件定向 analyze、格式检查与 `git diff --check` 通过。

后续顺序：先优化歌词尺寸测量的数据复用／重复文本缓存，保持精确行高和滚动锚点；再评估逐字绘制合批与光晕缓存。低分辨率背景中间渲染单独做画面与 GPU 对照，不作为本次优化的一部分。

## 2026-10-19：播放进度拖动局部刷新

将播放页的拖动预览状态下沉到 `PlayerProgress`。拖动只重建滑块和时间标签，松手通过回调提交一次 seek；播放页继续负责歌词时间线重定位。正常播放的位置 tick 仍只重建滑块，时间标签保持按显示秒数更新。

验证：`player_progress_test.dart` 与 `player_time_labels_test.dart` 共 5 项通过；真实 `PlayerPage` 拖动回归在本地、在线入口共 2 项通过，连续移动期间歌曲标题组件实例不变、松手前不 seek、松手后只 seek 一次。相关 Dart 文件静态分析通过。此处验证构建隔离与交互语义，未测量真机帧耗时或 GPU 收益。

扩大回归发现：`player_landscape_test.dart` 的三项本地首页用例存在文案/控件查找失败；`lyric_line_seek_wiring_test.dart` 对桌面歌词消费者的 `NativeLyricFollowTimeline()` 源码断言失败。扩大回归在清理阶段等待未结束，已中止；这些结果不记为全量通过，本次不修改相关首页和桌面歌词行为。

## 2026-10-17：流光背景色带修复

原流光底图在两次网格扭曲／150→600 放大时把源坐标取整为最近邻，低分辨率渐变被扩展成重复像素带；最终 Shader 的 8 位颜色输出也缺少抖动。这次保持封面配色、网格、流动速度、暗角和加载过渡不变，不调整导航、主题或工作区行为。

- 两次扭曲均改为双线性插值，预计算每列的相邻坐标与权重，复用 4 个源 Pixel 视图；保持 worker isolate 处理、600×600 输出和原边缘截断规则。原逐字节最近邻等价测试改为双线性参考，并覆盖单像素、单行／列、透明输入及横竖比例。
- Shader 在最后量化前加入不超过一个 8 位色阶的中性抖动，RGB 共用扰动，不改变透明度；噪声以物理像素坐标定位、不依赖时间，避免引入独立的随机闪烁。像素密度变化会更新 Painter。
- 新增 2×2 渐变放大回归，检查横／纵颜色层次和相邻跳变量；实际 Shader 离屏测试在 1×／2×／3× 密度检查中灰扰动范围、平均亮度、无偏色、完全不透明和跨时间稳定性。原流动变化与图片生命周期测试保留。

验证：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/flowing_background_warp_test.dart test/flowing_artwork_surface_test.dart test/flowing_background_blur_test.dart test/flowing_background_loading_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`：133 项通过、2 项手动计时跳过。4 个修改 Dart 文件定向 analyze 无问题，格式与 `git diff --check` 通过。

手动计时复现：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOWING_BENCHMARK=true test/flowing_background_warp_test.dart`，21 项通过。Windows 主机 debug、预热 3 次后 7 次中位数：生产双线性采样 150×150 为 1.873 ms，600×600 为 30.725 ms；同算法朴素参考为 2.840／40.556 ms。这不是与旧最近邻算法的速度对比，也不是完整管线或设备帧率结论。每帧 Shader 保持原来的两次纹理采样，仅增加轻量算术；尚未验证 Android 真机显示效果、GPU 帧耗时或 iOS 设备效果，不能据主机测试宣称所有屏幕色带消失。

## 2026-10-17：空白歌词原地保留与线性前瞻

共享 Rust 文本歌词解析器在处理间奏空白行时，会把所有非空 Line 深拷贝进另一个 Vec（包括逐字、ruby、翻译／音译等堆数据）；每个空白行还会重新向后扫描，寻找下一条非空歌词。连续空白行无法触发间奏终止的样本，这一阶段会产生平方级扫描。此次仅优化既有歌词加载／导入链路，不新增本地库功能或改变 P0 范围。

- 将空白处理提取为内部函数，维护前一非空行和单调前进的下一非空行游标；按原顺序判断后，用 `Vec::retain` 原地保留非空行。扫描工作随行数线性增长，不额外分配下一行索引，也不深拷贝保留行。
- 原来的「首个合格空白行截断前一句」、至少 4 秒间奏门槛、同时间不截断、显式结束／逐字歌词不截断、尾部空白终止和全空白文档原样保留规则不变。后续普通行结束时间推断、排序、索引、时长、附加轨及渲染均未改动。
- 在优化前先提取原实现并运行基线；测试内冻结原流程，以 512 组、每组 128 行的确定性混合数据比较全部 Line／Word 字段。另覆盖空输入、Unicode 空白、连续／首尾空白、重复时间、4 秒边界、显式结束、逐字／ruby 和富元数据；指针断言确认 Vec、文本、逐字与 ruby 缓冲区复用。

Windows 主机 debug 测量：预热 3 次、测量 7 次取中位数；阶段对照在同进程交替执行冻结旧函数和新函数，输入克隆在计时外，结果完整比较并消费。不设置墙钟通过阈值。最终复测：

| 空白处理阶段样本 | 冻结旧流程 | 优化后 |
| --- | --- | --- |
| 1000 连续空白行夹在两句间，下一句不足 4 秒间隔 | 4.4546 ms | 0.0711 ms |
| 10000 连续空白行，同上 | 407.2975 ms | 0.5953 ms |
| 10000 条含逐字／ruby 的非空行，无空白行 | 7.0881 ms | 0.2628 ms |

另外，对 110030 字节、含 10000 条重复时间空白行的合成 LRC 执行完整 `formats::parse`：修改前中位 490.9685 ms，最终复测 37.2875 ms，约减少 92%。完整解析前后为分别运行的 debug 测量；这是连续空白行压力样本，不代表普通歌曲普遍提速 92%，也不是 Release、FFI 编解码、在线请求、解密、真机帧率或功耗结论。未做 APK／真机／iOS 设备验证，未改变画质、动效、导航或主题。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-plugin-host lyric_native --lib`：18 项通过，2 项手动计时默认忽略。新计时复现：过滤器改为 `blank_row_compaction_measurement`，追加 `-- --ignored --nocapture`，通过。
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-plugin-host --test native_rich_lyrics --test desktop_lyric_parity --test amll_lyric`：14 项通过，1 项既有在线 QQ 烟雾测试忽略。`cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi local_library::lyrics --lib`：11 项通过；既有 `video_download.rs` 两项未使用辅助函数警告仍在。
- FFI debug 构建通过，更新忽略跟踪的主机 DLL 后执行 `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/blank_lyric_rows_ffi_test.dart test/ttml_sidecar_ffi_test.dart test/download_lyric_ffi_test.dart test/imported_lyrics_test.dart test/lyric_test.dart test/flutter_lyric_rendering_test.dart test/lyric_secondary_ink_test.dart`：32 项通过，包含新增插件→Rust→FFI 间奏时长／逐字结束时间回归。
- 新增 Dart 文件定向 analyze、Rust／Dart 格式检查与 `git diff --check` 通过。未重跑全 workspace，不宣称修复此前组合网络测试失败。

## 2026-10-17：TTML 翻译／音译按键索引

共享 Rust TTML 解析器为 Apple／iTunes 的 translation、transliteration 元数据逐条用 `ids.iter().find` 扫描正文键列表；唯一键较多的长文档，匹配工作随正文行数与附加轨条数乘积增长。本轮改为每份文档内的 HashMap 索引，匹配的平均工作量改为建索引加逐条查询。不改变 XML 解析器、结构／输入限制、翻译规则、排版或渲染路线。

- 用 `entry(...).or_insert(...)` 保留「同键首段拥有映射」的原规则，不能直接 collect／insert 成末段覆盖。索引仍在正文／背景行加入前记录既有输出位置，空段、缺省空键、排序前下标和越界忽略行为均保留。
- 键直接借用当前 XML 树中的字符串，不逐键复制，不缓存到下一份歌词；HashMap 自身仍有文档内的容量开销，未测量或宣称整体内存下降。查找保持大小写与 Unicode 字符序列精确匹配，不进行归一化。
- 附加轨仍按原文档顺序处理，所以同键多条翻译后写覆盖、音译逐字绑定、背景／对唱、ruby 及最终时间排序规则都不变。未恢复原生纹理渲染，也未扩展本地音乐功能范围。

先在旧生产函数上验证冻结的原解析流程，再比较完整 Line／Word 结果，包含未序列化的内部字段。新增样本覆盖重复键、空键／空段、未知键、无目标字段、重复翻译、多 body、不同正文／附加轨顺序、背景行、逐字音译、大小写、预组合／组合 Unicode 键、无附加轨、空文档和错误 XML。Flutter 另经插件→Rust→FFI 验证译文归属、音译文本、逐字时间与原输入不变。

Windows 主机 debug 同进程计时：合成文档含逐字正文及逆序翻译／音译，预热 3 次，旧／新完整解析函数交替执行 7 次取中位数，消费全部结果；每组先比较完整输出，输入不超过既有 2 MiB 限制。最后一次复测：

| 正文行数／附加轨 | 冻结旧流程 | 优化后 |
| --- | --- | --- |
| 100／翻译＋音译 | 3.9820 ms | 3.7219 ms |
| 1000／翻译＋音译 | 43.6641 ms | 38.8267 ms |
| 4000／翻译＋音译 | 222.5695 ms | 161.1320 ms |
| 4000／无附加轨 | 66.7030 ms | 67.4937 ms |

4000 行双附加轨样本的完整 TTML 解析耗时约减少 28%；无附加轨样本约 1% 的差异处于主机测量波动量级，不宣称有收益。此处不是 Release、在线服务、解密／FFI 编解码、真机加载／帧率或功耗结论，未做 APK／真机／iOS 设备验证。不同运行有调度／分配器波动，不设墙钟阈值作为测试成败条件。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-plugin-host lyric_native --lib`：14 项通过，1 项手动计时默认忽略。计时复现：同命令将过滤器替换为 `ttml_sidecar_lookup_measurement`，追加 `-- --ignored --nocapture`。
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-plugin-host --test native_rich_lyrics --test desktop_lyric_parity --test lyric_acceptance --test amll_lyric`：15 项通过，1 项既有在线 QQ 烟雾测试忽略。`cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi local_library::lyrics --lib`：11 项通过，覆盖原文件边界及富歌词／ruby／附加轨保留。
- FFI debug 构建通过，更新忽略跟踪的主机 DLL 后执行 `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/ttml_sidecar_ffi_test.dart test/download_lyric_ffi_test.dart test/imported_lyrics_test.dart test/lyric_test.dart test/flutter_lyric_rendering_test.dart test/lyric_secondary_ink_test.dart`：31 项通过。
- 变更 Dart 文件定向 analyze、Rust／Dart 格式和 `git diff --check` 通过。既有 `video_download.rs` 两项未使用辅助函数警告仍在；未重跑全 workspace 或声称修复此前组合网络测试失败。未修改导航／主题。

## 2026-10-17：字母排序使用紧凑分组键与惰性比较

本轮对应既有 P0 歌曲浏览／搜索的整曲库字母导航，不新增本地库内部功能或改变验收范围。共享集合按标题／歌手排序和本地 `browse_index` 都调用 `baka-local-library::alphabetic::order`。原函数为每个标签分配单字符分组字符串，还会急切构建备用 `#` 字符串；生成分组首位置时，又逐项克隆分组字符串并查询映射。排序比较也会在分组不同、结果已确定时继续比较完整拼音键。

- 内部分组改用一个字节表示既有 A–Z／#，仍先寻找首个 Unicode 字母／数字，再按既有规则判断是否为 ASCII 字母；不把非拉丁字母或数字改归其他分组。
- 比较器仍按分组（# 末尾）、完整拼音／小写键、原始下标依次比较，后两级改为按需执行，保留重复项稳定性与原来的字典序而非自然数字序。
- 已排序结果中的相同分组连续，只在分组变化时生成字符串和首位置；分组字符串最多构建 27 个，而不是为每个标签重复构建。各标签的完整拼音键仍保留，不引入全局缓存，不改 JSON、FFI、分页、检索范围、显示原文或界面。

先在旧生产函数上验证冻结的原始算法，再比较优化后完整的 indices／sections。覆盖空列表、空白、NUL、中英繁简、组合字符、希腊／土耳其字符、日文／韩文／阿拉伯文、非 BMP 字符、标点、数字、重复项及 5000 项混合列表；手动计时也对 1000／10000／50000 项先做完整等价断言。Flutter 新测试经真实 FFI 验证混合标签、重复项、A–Z 和 # 的全部首位置及源列表不变。

Windows 主机 Release 同进程计时：中英／符号混合合成标签，预热 3 次、旧／新实现交替执行 7 次取中位数，消费完整 JSON 返回值。最后一次复测：

| 标签数量 | 冻结旧算法 | 优化后 |
| --- | --- | --- |
| 1000 | 0.2870 ms | 0.1961 ms |
| 10000 | 3.0900 ms | 2.1478 ms |
| 50000 | 15.8195 ms | 10.9175 ms |

该样本排序函数耗时约减少 30%–32%。不是 SQLite 查询、FFI 编解码、端到端加载或真机帧率收益；合成标签不代表所有曲库分布。不同运行存在调度／分配器波动，不设耗时阈值，未做 APK／真机／iOS 设备验证，不据此关闭 P0 设备验收。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-local-library --lib`：68 项通过，1 项手动计时默认忽略；Release 的 `alphabetic` 过滤测试 3 项通过，1 项计时忽略。
- 计时复现：`cargo +1.99.0 test --manifest-path rust/Cargo.toml --release -p baka-local-library alphabetic_order_measurement --lib -- --ignored --nocapture`。
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi collection_order --lib`：2 项通过；FFI debug 构建通过，更新忽略跟踪的主机 DLL 后跑 Flutter。
- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/native_alphabetic_order_test.dart test/collection_sort_test.dart test/collection_alphabetic_scope_test.dart test/alphabetic_navigation_test.dart test/discovery_and_large_collection_test.dart test/local_collection_detail_test.dart test/local_collection_stability_test.dart`：52 项通过，覆盖真实 FFI、全结果字母导航、有限水合、集合筛选／自定义排序与详情保留。
- 变更 Dart 文件定向 analyze 无问题，Rust／Dart 格式及 `git diff --check` 通过。既有两个 `video_download.rs` 测试辅助函数警告仍在；未重跑全 workspace 或声称修复此前插件组合网络测试失败。未修改导航／主题。

## 2026-10-17：背景模糊滑动窗口复用像素视图

继网格采样优化后，检查到背景准备管线的 `_boxBlurOnce` 也为每次窗口读取创建 Pixel 视图。本轮仅复用既有 Dart 图像库视图，不改变模糊算法或增加渲染路线：水平阶段的源图与垂直阶段的临时图分别持有两个视图，离开窗口与进入窗口的像素必须用不同视图，避免后一次移动覆盖前一个像素的位置。视图在单次调用内惰性创建、跨行／列复用，不增加全局缓存。

150×150、radius=30 的单次水平＋垂直模糊，原先读取创建 108300 个源／临时图 Pixel 视图，现在只需 4 个。窗口初始求和、边缘 clamp、整数累加、每遍的除法／round、RGB 输出格式及透明通道处理均不变；没有减少模糊半径／遍数、图片尺寸或动画频率。实际背景仍走现有 worker isolate 管线，封面颜色、亮度覆盖和交叉淡化不改。

先在原生产实现上验证冻结的旧模糊循环，再对优化后输出逐字节比较。80 组像素等价测试覆盖 1／2／3／4 通道、单像素／单行／单列、横竖图、150×150 实际尺寸及半径 0／1／24／30，检查源图未被修改。另验证三遍连续处理的舍入结果，并用观测源图断言源侧只创建 2 个视图，其余 54148 次读取复用它们。

主机 `flutter test` 计时：150×150 RGB、radius=30，每组连续 10 次单次模糊，预热 3 组、旧／新函数交替执行 7 组取中位数。修改前生产路径为 35.032 ms／10 次；修改后同进程冻结参考为 34.388 ms、生产路径为 30.582 ms／10 次，阶段耗时约减少 11%。这只是 worker 背景准备的一段，不是完整背景加载、每帧 Shader、真机帧率或功耗结论；不同运行存在 JIT／GC／调度波动，未做 APK／真机／iOS 验证。

验证及复现：

- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOWING_BLUR_BENCHMARK=true test/flowing_background_blur_test.dart`：83 项通过，含手动计时。不传 define 时计时默认跳过，不用墙钟阈值决定成败。
- 背景模糊／采样／加载／Shader 表面、封面颜色／缓存／工作区传输及三个导航回归：147 项通过，2 项手动计时跳过。命令：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/flowing_background_blur_test.dart test/flowing_background_warp_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/artwork_palette_test.dart test/artwork_cache_test.dart test/workspace_artwork_transport_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。
- 变更 Dart 文件定向 analyze 无问题，格式检查和 `git diff --check` 通过。本轮未修改 Rust／依赖，不重跑或声称修复此前 Rust 插件组合网络测试失败。

## 2026-10-17：歌词零位移帧跳过无效缓动求解

`FlutterLyricText` 在系统减少动态效果或活动量为零时，把位移幅度设为零，但仍需要随时间更新逐字高亮遮罩。原 `baka_lyric_word_frames` 对正在运动区间内的词仍执行 20 轮二分求解 CSS ease-out，然后将结果乘以零；已有强调分支本来就会在幅度为零时返回零。

本轮只在位移幅度恰为正零／负零时直接返回对应的负幅度，省去没有可见贡献的缓动求解。不主动关闭动效，不降低帧率，不改原来的高亮遮罩、词状态、时间、缩放、光晕或普通非零位移路径。待唱和结束分支保持原样，非零小幅度不走快路，未新增缓存、分配或 FFI 接口，生产仍不启用 `native-lyric-renderer`。

先在原实现上验证冻结的旧逐字帧算法，再对优化后实现比较。测试组合覆盖开始时间／持续时间／媒体时间边界、正负零、极值、NaN、无穷值、正常与负位移、零／非零活动量；非 NaN 输出比较浮点位模式，保留零的符号，NaN 比较类别。Flutter 新增真实 FFI 测试，确认零幅度切换前后的词状态和完整高亮遮罩相同，位移为零且缩放为一；既有绘制测试继续覆盖减少动态效果、持续音光晕与分数像素纹理位移。

Windows 主机 debug 计时：16 个相继起唱、持续 1.4 秒的词，在 1.5 秒处覆盖待唱／运动／结束状态；每组 10000 次帧规划，预热 3 组，旧／新函数交替执行 7 组取中位数。修改前生产路径零幅度为 11.1529 ms；修改后同进程对照如下：

| 幅度 | 冻结旧算法 | 优化后 |
| --- | --- | --- |
| 0 | 11.7038 ms | 1.7734 ms |
| 1.4 | 14.0645 ms | 13.9600 ms |

零幅度样本的 Rust 逐字帧规划阶段耗时约减少 85%，普通非零路径在测量波动范围内，不宣称它有提速。该阶段每帧绝对耗时很小，数据不是整体绘制／真机帧率／功耗收益，也不是 Release 性能结论；没有 APK／真机／iOS 设备证据。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi lyric_render --lib`：22 项通过，2 项手动计时默认忽略。
- 计时：`cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi zero_amplitude_word_frames_measurement --lib -- --ignored --nocapture`。消费输出且不设置耗时断言；正常 CI 不运行该计时。
- `cargo +1.99.0 build --manifest-path rust/Cargo.toml -p baka-ffi` 通过，更新忽略跟踪的主机 DLL 后运行 `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/desktop_lyric_motion_test.dart test/flutter_lyric_rendering_test.dart test/lyric_texture_motion_test.dart test/lyric_line_scale_test.dart test/lyric_group_timeline_test.dart`：19 项通过。
- 定向 Dart analyze、变更文件格式检查及 `git diff --check` 通过。仍有既有 `video_download.rs` 两个未使用测试辅助函数警告；未重跑全 workspace 或声称修复此前插件组合网络测试失败。未修改导航／主题或本地库功能范围。

## 2026-10-17：共享搜索归一化快路与字典链预解析

本轮对应既有 P0「歌曲搜索→添加到歌单→返回原列表」中的歌曲匹配路径，不新增本地库内部功能或扩展 P0。共享集合筛选通过 `NativeSearchText` 调用 Rust；本地元数据索引、SQLite 的 `baka_search_fold` 和插件查询的繁简转换也复用 `baka-core::search_text`。原实现对所有输入逐字符查繁简字典，命中后每次沿映射链追踪，纯英文也执行同样工作。

- 纯 ASCII 的 `fold` 直接生成 ASCII 小写输出，不查字典、不先生成中间简体字符串；仅繁简转换的 `simplified` 直接复制原文本。测试锁定当前字典没有 ASCII 源字符，防止未来字典更新破坏快路前提。
- 首次非 ASCII 输入初始化字典时，一次性解析每个键的完整转换链；后续每个字符只查一次终点。保留原始重复键覆盖规则、自映射停止规则及最多字典长度次的追踪上限。常驻仍是一张同键数的字典，原始临时表在初始化后释放，不增加按输入增长的缓存。
- 非 ASCII 文本继续使用完整字符串的 Unicode `to_lowercase()`，没有改为逐字符小写；希腊词尾 sigma、土耳其字符、组合字符、emoji、NUL 和字面量通配符均保留既有语义。显示文本、搜索顺序、数据库结构、匹配规则和 UI 不变。

先用未修改的生产函数通过冻结旧算法的对照测试，再改实现。新增对全部 1112064 个有效 Unicode 标量按块逐字比较繁简输出与小写输出；另外覆盖上下文大小写、全部 ASCII 字符及完整字典幂等性，Flutter 测试验证真实 FFI 返回值和共享歌曲筛选。

Windows 主机 Release 同进程对照：每项预热 3 轮，每轮 10000 次归一化，旧算法与生产函数交替运行 7 轮取中位数，结果通过 `black_box` 消费。最后一次测量：

| 输入 | 旧算法 | 优化后 |
| --- | --- | --- |
| 英文歌名／歌手／专辑 | 4.6772 ms | 0.3629 ms |
| 繁体中文元数据 | 8.9279 ms | 7.8938 ms |
| 中英／组合字符混合 | 6.4224 ms | 5.8668 ms |

该样本的归一化阶段耗时分别约减少 92%、12%、9%；不是完整搜索延迟、端到端 UI 或设备帧率提升。预热计时不包含首次非 ASCII 字典构建；预解析把重复遍历移到首次初始化，会增加一次性构建工作，不以稳态数据证明冷启动收益。不同运行间调度／频率波动明显，不设墙钟阈值作为测试断言，未做 APK／真机／iOS 验证，也不以本次优化宣告 P0 验收关闭。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-core -p baka-local-library --lib`：core 67 项、本地库 67 项通过，1 项手动计时默认忽略；覆盖既有繁简索引、旧索引兼容、定位符、分页、通配符与离线身份。
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi search_text --lib`：1 项通过；`cargo +1.99.0 build --manifest-path rust/Cargo.toml -p baka-ffi` 通过，并使用重新构建的本地 DLL 执行 Flutter 回归。FFI 测试仍有两项既有 `video_download.rs` 未使用辅助函数警告。
- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/search_text_test.dart test/search_page_test.dart test/search_selection_test.dart test/search_landscape_test.dart test/local_library_service_test.dart test/local_collection_detail_test.dart test/local_collection_stability_test.dart`：59 项通过。
- Release 字符对照：`cargo +1.99.0 test --manifest-path rust/Cargo.toml --release -p baka-core search_text --lib`，6 项通过，1 项计时默认忽略。计时复现：`cargo +1.99.0 test --manifest-path rust/Cargo.toml --release -p baka-core search_normalization_measurement --lib -- --ignored --nocapture`。
- 变更 Dart 文件定向 analyze、Dart／core Rust 格式检查及 `git diff --check` 通过。未修改导航／主题，未重跑或声称修复上一轮插件组合网络测试失败。

## 2026-10-17：流动背景采样坐标与像素视图复用

`lib/player/flowing_background.dart` 的既有 worker 管线在两次网格扭曲中，为每个输出像素重复计算仅取决于列／行的采样坐标，同时为每次源图读取创建 Pixel 视图。本轮只优化现有采样循环，不新增图像算法、渲染路线或跨封面的全局缓存：

- 横向采样位置在单次调用内按列计算一次；纵向采样位置移到内层循环之外按行计算。600×600 输出的坐标计算从 720000 次降为 1200 次，仍保留原来的浮点运算顺序、clamp、round 和最近邻取样。
- 使用 `image` 包既有 `getPixel(x, y, pixel)` 重用同源 Pixel 视图；`setPixel` 立即复制通道值，不保留视图。600×600 阶段的源 Pixel 视图创建从每像素一次变成每次采样调用一次，不改变源图数据。
- 唯一新增的坐标表长度为输出宽度，每次调用结束即可释放；不提高封面缓存限额，不减少背景尺寸／模糊／饱和度，也不降低流动动画频率。封面色彩提取、亮度调整、加载与交叉淡化不变。

新增 `test/flowing_background_warp_test.dart`，先在未优化的生产实现上验证冻结的原始采样规则，再对优化后实现逐字节比较完整输出。18 组测试覆盖 RGB／透明 RGBA 输入、单像素／单行／单列、横竖比例、非整数缩放、边缘截断及实际 150×150、600×600 尺寸，并检查源图没有被修改。另用观测源图断言整张 600×600 输出只有 1 次不传旧 Pixel 的读取，随后 360000 次读取均复用该视图。

主机 `flutter test` 采样阶段计时：每组预热 3 次，记录 7 次并取中位数，参考实现与生产实现交替运行。优化前后生产路径的测量如下：

| 输出尺寸 | 优化前 | 坐标及 Pixel 复用后 |
| --- | --- | --- |
| 150×150 | 0.899 ms | 0.255 ms |
| 600×600 | 14.863 ms | 3.567 ms |

600×600 阶段中位耗时约减少 76%。最后一次同进程对照中的冻结参考实现为 16.450 ms、生产实现为 3.567 ms；不同运行间存在 JIT／GC／调度波动，不以墙钟阈值作为测试成败条件。这只是背景图准备中的网格采样阶段，不是完整管线、每帧 Shader、真机帧率或功耗结论；没有 APK／真机／iOS 设备验证。

计时复现：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOWING_BENCHMARK=true test/flowing_background_warp_test.dart`。不传该 define 时只跑像素等价测试，跳过计时测试。

验证：

- 背景采样／加载／Shader 表面、封面颜色／缓存／工作区传输及三个导航转场回归文件：65 项通过，1 项手动计时默认跳过。覆盖后台／隐藏页面暂停与相位恢复、封面更换、背景仍绘制、预测返回／手势及明暗转场；这些仍是主机测试，不是设备证据。
- 命令：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/flowing_background_warp_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/artwork_palette_test.dart test/artwork_cache_test.dart test/workspace_artwork_transport_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。
- 变更 Dart 文件定向 `flutter analyze --no-pub` 无问题；格式检查及 `git diff --check` 通过。未修改 Rust／依赖，不把上一轮 Rust 组合网络测试失败记作已修复。

## 2026-10-17：歌词字形规划的增量 UTF-16 偏移

`rust/crates/baka-ffi/src/lyric_render.rs` 的 `glyph_plan` 原来为每个匹配的词重新统计从行首到词起点的 UTF-16 长度。对于长行／大量逐字片段，前缀会被重复扫描，偏移统计累计呈二次增长。现同时维护 UTF-8 游标与 UTF-16 游标，只统计新跳过的文本，复用字形遍历已经算出的词尾偏移；这部分扫描随文本长度线性增长，不增加全局缓存或持久内存。

改动只消除 Rust 字形规划中的重复工作。Flutter 字形塑形、纹理分辨率、逐字时间、渐变、模糊、弹簧、动画频率及背景均不修改，生产仍不启用 `native-lyric-renderer`。匹配／trim 回退规则、未匹配词的索引、UTF-16 选区、字素簇划分和时间取整保持不变。

回归测试保留修改前的前缀扫描算法作为对照，比较完整规划结果；覆盖组合字符、ZWJ emoji、非 BMP 字符、词间空白／未配时文本、重复词、空词、未匹配词、trim 回退、零／负时长及千词长行。另提供默认忽略的主机计时对照，不以墙钟阈值作为 CI 成败条件。

复现：`cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi glyph_plan_prefix_scan_measurement --lib -- --ignored --nocapture`。该命令比较同一进程内的新旧算法，计时不包含构造输入及结果等价断言，包含规划结果分配和释放；长行是压力样本，不代表普通歌词每行长度或整机性能。

Windows 主机 Rust 1.99.0 debug 对照（每组 20 次，第二次运行）：

| 单行词数 | 原前缀扫描 | 增量偏移 |
| --- | --- | --- |
| 100 | 13.969 ms | 6.9703 ms |
| 1000 | 739.3765 ms | 62.4504 ms |
| 4000 | 44597.3746 ms | 260.4381 ms |

千词压力样本累计耗时约减少 92%；数据为主机单次 debug 测量，存在运行波动，不外推为手机 release 帧率／启动速度／功耗改善，不承诺普通短行也有相同比例收益。未生成 APK、未做真机或 iOS 验证。

验证记录：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi lyric_render --lib -- --nocapture`：21 项通过，1 项手动计时测试默认忽略；显式计时测试通过。
- `cargo +1.99.0 build --manifest-path rust/Cargo.toml -p baka-ffi`：成功，更新被忽略的 Windows 测试 DLL；没有开启归档渲染特性。
- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded test/native_lyric_math_test.dart test/flutter_lyric_rendering_test.dart test/lyric_performance_test.dart test/lyric_group_timeline_test.dart test/lyric_paint_animation_test.dart`：29 项通过，覆盖像素／渐变／光晕、复杂文本、时序、60／120 Hz 下纹理复用和无逐帧 Widget 重建。
- 设置 `NO_PROXY=127.0.0.1,localhost,::1` 的 Rust workspace lib 检查中，core、crypto、ffi、local-library 均通过；plugin-host 的 `host::tests::axios_end_to_end` 因本机 HTTP 请求失败，单独定向复测通过，但 `-p baka-plugin-host -p baka-proxy` 组合复测仍失败（其余 61 项通过）。随后 proxy 单独检查 3 项通过。未修改该网络链路，也未修复组合运行失败；不能记作 Rust 全量通过。
- 变更文件独立 rustfmt 检查及 `git diff --check` 通过。crate 级 fmt 检查暴露既有 `playback.rs` 测试排版差异，未修改不相关文件。verify-change／verify-quality 脚本仍因用户目录 ESM／CommonJS 配置冲突不能运行；不声称辅助扫描通过。

## 2026-10-11：约束与排查范围

本轮以消除重复工作为目标，不降低封面分辨率、歌词排版／逐字效果、流动背景、模糊、转场或动画频率，不改变歌曲身份、队列所有权、进度保存频率和来源授权。主机算法／操作次数验证不等于真机帧率、功耗或启动时间证明。

源码排查涉及 Flutter 启动／工作区恢复、共享播放器／进度保存、歌词时钟／视口、流动背景／封面、共享歌单／SQLite、搜索惰性列表、本地列表／歌单、下载状态与 Rust 队列／曲库。既有歌词纹理复用、隐藏页面 TickerMode、背景暂停、后台解析和列表惰性构建继续保留；本轮不为未经测量的模块改写算法或增加全局无限缓存。Android／iOS 原生平台代码未修改；没有新 APK、真机、模拟器或 iOS 验证。

## 播放队列进度保存

原 `workspacePersist` 在每次两秒进度保存时，先克隆当前队列，再创建完整 Value 快照，随后为持久化投影重复复制曲目 JSON。数据量随队列增长，而且这段 Rust 调用位于 Flutter 的同步取快照路径。

- 新的 `Queue::stored` 直接借用曲目、歌词来源／偏移和封面覆盖记录进行序列化，不生成临时整队列 Value。
- 定期保存只更新当前草稿的进度。草稿内容仍由既有队列变更提交链路同步；普通变更的 checkpoint、失败原子性、两侧草稿、dirty 重试语义与写入顺序不变。
- 字段、标量 ID 和 JSON 字段顺序保持不变。新增逐字节投影对照，覆盖歌词来源／偏移、封面、随机／循环、当前下标与空队列；既有重启、草稿编辑、权限和播放完成测试继续通过。

主机 debug 对照：同一测试的 5000 首／30 次保存，包含序列化、解码与队列一致性断言，修改前 1346.5 ms，修改后 628.6 ms，单次测量约减少 53%。这不是手机 release 性能、峰值内存或帧率结论，不设置不稳定的墙钟时间断言。

复现：`cargo test --manifest-path rust/Cargo.toml -p baka-ffi persistence_large_queue_measurement --lib -- --nocapture`。

## 滚动中的当前歌曲定位与本地歌单

- 共享 CurrentTrackLocator 原来在每次滚动通知、按钮构建和定位时对整个列表 indexWhere。现按歌曲平台／原始标量 ID 缓存结果；每次父组件更新均失效，因此同一个可变列表的刷新、筛选和重排不会沿用旧位置。切换歌曲会重新解析，队列实际下标仍优先，缺失歌曲也缓存为未命中。不新增整库身份表或常驻曲目副本。
- 回归测量：50000 首、10 次拖动，整列表查找从修改前 21 次降到 1 次，并断言后续滚动不继续查找；刷新同一 List 后重新查找。既有变高行、远距离定位、过滤顺序、重复队列下标、自动隐藏和固定工具栏测试不变。
- 本地歌单概览及添加目标页面使用 indexed 的当前位置构建 AutoScrollTag，不再对每个歌单调用 indexOf，去掉整组卡片构建的二次查找。卡片、顺序、字母分段、点击／菜单、编辑器和导航效果不变。

`flutter test --no-pub test/current_track_locator_test.dart test/local_playlists_page_test.dart` 45 项通过；全量测试中的歌词性能、转场、预测返回及横竖屏／明暗回归没有新增失败。没有把无真机帧率数据的操作次数改善描述为保证零掉帧。

## 歌单概览的封面候选分页

共享 LibraryService 查找第一个有效封面时，原来每 32 条使用 OFFSET，深页需要先遍历并跳过前面的位置。现使用最后一条的 position／rowid_index 继续查询，借用既有 idx_pl_tracks 的位置范围，不更改数据库版本、索引或持久化格式。仍按 position、rowid_index 原顺序选择第一个有效封面，保留负位置、同位置并列、损坏 JSON、非字符串／空封面、空歌单和无封面歌单的行为。

新增 130 条负位置／并列候选的真实服务测试，覆盖多页末尾命中、页边界同位置命中和完全无封面；SQLite EXPLAIN QUERY PLAN 断言既有索引与 position 范围生效、没有临时排序。保持 32 条读取预算和不依赖 JSON1 的 Android 系统 SQLite 兼容边界。位置大量相同时仍需检查并列候选，不宣称所有异常分布均为恒定时间，也不把分页改动当成数据库事务快照。

`flutter test --no-pub test/library_artwork_pagination_test.dart test/playlist_import_storage_test.dart test/playlist_order_test.dart test/playlist_sync_test.dart test/playlist_isolate_test.dart` 16 项通过；导入、备份、排序、同步与后台解析结果保持原行为。

## 本轮验证与已知基线

- `cargo test --manifest-path rust/Cargo.toml --workspace --lib -- --test-threads=1`：设置 `NO_PROXY=127.0.0.1,localhost,::1` 后，六个 crate 合计 488 项通过、1 项既有 live 测试忽略。第一次未设置该变量的全 workspace 运行在 playlist_sync 前后停滞，终止测试进程后重跑完成。初次新增存储等价测试揭示 preserve_order 的字段顺序差异，已修正并通过逐字节对照。
- `cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功，忽略的 Windows 测试 DLL 已更新；未开启 native-lyric-renderer。保留 video_download 中两项既有 unused 测试辅助函数警告。
- `flutter test --no-pub --concurrency=4 --reporter expanded`：1532 项通过、7 项失败。失败为 library_workspace_test 的 5 项、localization_test 的目录键缺失（“最近听过的歌曲”）和 lx_plugin_routing_test 的能力断言。把修改前 af8afe4 的 Dart／测试源码独立导出到临时目录，使用相同依赖与本轮 Windows 测试 DLL，对这三文件串行复测，15 项通过、相同 7 项失败。没有为清空失败列表修改不相关页面／翻译／插件行为。
- 全项目 `flutter analyze --no-pub` 只有 third_party/just_audio 的 7 条既有 use_super_parameters info，退出码为 1；变更 Dart 文件定向分析无问题。不能把全项目分析描述为零告警。
- verify-change／verify-quality 辅助脚本因用户目录 package.json 的 type=module 与 CommonJS require 不兼容而无法运行；改用原生测试、分析器、格式检查和手工 diff／授权边界审查，不声称辅助扫描通过。

## 2026-10-18：大歌单重复搜索的页面级文本复用

共享 `CollectionPage` 原来逐首调用 `collectionTrackMatches`，每首重复查询归一化后的关键词；歌曲可搜索文本也依赖最多 2048 条的全局 LRU。按固定顺序反复筛选 5000／10000 首时，已淘汰的前部文本挤出后部文本，下一轮仍需对几乎整份列表执行同步 Rust FFI／JSON 转换。

新增页面持有的 `CollectionTrackFilter`：每轮只归一化一次关键词，按完整标题／歌手／专辑文本复用既有 Rust 归一化结果。不修改 Rust 转换规则，不扩大全局 LRU，不引入数据库或跨页面常驻索引。页面筛选时只保留当前列表中的文本；删除、重新排序、同 ID 换元数据和原地修改歌手列表不会错误复用。空关键词释放本页缓存并保持原来的独立列表副本语义，超过 4096 个 UTF-16 单元的文本正常搜索但不保留。

缓存内存与当前已加载歌曲的不同可搜索文本数相关，最多每个不同文本一份键值，不保留 Track 副本；页面销毁后随 State 回收。首次搜索仍需转换文本，不宣称冷搜索零成本。筛选结果仍为原 Track 对象，保持顺序、重复项和原始标量 ID；原函数通过原路径继续导出，既有调用方无须修改。

不改布局、封面、歌词、模糊、动画频率、导航、播放和设置。该优化直接减少共享歌单浏览／筛选流程中 UI isolate 的同步工作，不扩大本地音乐 P0 功能范围，也不代表真机发布验收已闭合。

Windows 主机 Flutter 3.47.7／Dart 3.13.5，冻结原逐项算法与新实现同进程交替运行：预热 3 次，采样 7 次取中位数，完整结果等价断言放在计时之外。数据是缓存预热后的重复筛选，不包含取歌、排序或 Widget 帧耗时：

| 已加载歌曲数 | 原逐项筛选 | 页面缓存筛选 |
| --- | --- | --- |
| 1000 | 0.322 ms | 0.238 ms |
| 5000 | 39.412 ms | 1.452 ms |
| 10000 | 68.018 ms | 2.842 ms |

一万首压力样本本次主机测量约减少 96% 筛选耗时；不设置墙钟断言，不外推为 Android／iOS 真机帧率、功耗或整体启动速度。另通过可计数的归一化边界验证：5000 首首轮调用 5001 次，下一关键词仅调用 1 次，重排不再转换曲目；移除后重新加入会重新转换。

复现：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_COLLECTION_SEARCH_BENCHMARK=true test/collection_track_filter_test.dart test/search_text_test.dart`（10 项通过）；不传 define 默认跳过计时。

验证：

- 歌单相关 10 个测试文件合计 74 项通过、1 项计时默认跳过：`collection_track_filter_test`、`search_text_test`、`collection_sort_test`、`collection_alphabetic_scope_test`、`discovery_and_large_collection_test`、`local_collection_detail_test`、`local_collection_stability_test`、`workspace_collection_pages_test`、`collection_header_layout_test`、`collection_orientation_regression_test`。覆盖简繁／混输／Unicode／标点、空搜索、超长元数据、缓存失效、共享详情、懒加载、横竖屏／明暗、筛选编辑及工作区保留。
- 三个导航守卫及 `current_track_locator_test.dart` 合计 31 项通过，包含预测返回、取消／完成手势、转场 underlay 和大列表定位。两组命令均为 `flutter test --no-pub --reporter expanded` 后接对应 `test/*.dart` 文件。
- 变更 Dart 文件定向 `flutter analyze --no-pub` 无问题；格式检查、`git diff --check` 通过。verify-change 辅助脚本仍因用户目录 ESM／CommonJS 配置冲突无法运行，不计作扫描通过。
- 没有修改 Rust、依赖或持久化格式；没有执行 APK／Apple 构建或真机 Profile，不将主机回归描述为设备视觉／性能证据。

## 2026-10-18：流动背景亮度叠色的通道查表

完整背景管线的最后一步在 600×600 RGB 缓冲上按亮度叠加黑色或白色，透明度仍为 79／255。原实现对 360000 个像素的三个颜色通道各计算一次乘加及 round；8 位通道只有 256 个可能值，相同计算大量重复。

现在仅为无调色板的 uint8 图像在单次叠色调用内预计算通道映射，再用原 Pixel 读写路径查表。黑／白叠色的三个通道共用一份 256 项映射；不同颜色至多三份，调用结束即可回收，不增加全局缓存、不保留图像副本。浮点／高位深／调色板图像继续使用原逐像素算法，避免截断、越界或改变既有索引写入语义。

映射使用完全相同的浮点表达式和 round，而非近似整数公式。背景尺寸、模糊、饱和度、亮度阈值、叠色强度、输出透明度、Shader、动画频率和封面切换均不改；处理仍在原 worker isolate 中执行。没有变更导航、主题或播放行为。

先添加测试入口与冻结的原算法，在未修改生产算法时完成 21 项测试及计时，再启用查表重跑。逐字节对照覆盖 1／2／3／4 通道，各通道的全部 256 个输入值和全部 256 档透明度，分别使用黑、白及不同 RGB 颜色；另覆盖单像素／单行／单列／横竖图及真实 600×600 尺寸、uint16／float32 和调色板输入。

Windows 主机 Flutter 3.47.7／Dart 3.13.5 的手动计时：每组对同一 600×600 缓冲连续叠色 5 次，预热 3 组，原算法／生产算法交替采样 7 组取中位数；不包含构造、图像解码、其他管线步骤或像素等价断言。

| 叠色 | 修改前生产路径／5 次 | 修改后同进程冻结原算法／5 次 | 修改后生产路径／5 次 |
| --- | --- | --- | --- |
| 黑色，79／255 | 63.320 ms | 63.130 ms | 19.404 ms |
| 白色，79／255 | 63.329 ms | 62.515 ms | 18.273 ms |

该阶段主机测量约减少 69%–71% 耗时。重复叠色压力测试不代表完整背景加载、手机 release 耗时、真机帧率或功耗；不设置不稳定的墙钟阈值。此前背景启动与切歌体验仍需设备 Profile，不能仅凭此结果关闭设备验收。

验证及复现：

- 单项对照：`D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_FLOWING_OVERLAY_BENCHMARK=true test/flowing_background_overlay_test.dart`，优化前／后均 21 项通过；不传 define 时 20 项通过、1 项手动计时默认跳过。
- 背景叠色／模糊／采样／加载／Shader 表面、封面颜色／缓存／工作区传输及三个导航守卫合计 169 项通过、3 项手动计时跳过。命令为 `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded` 后接 `test/flowing_background_overlay_test.dart test/flowing_background_blur_test.dart test/flowing_background_warp_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/artwork_palette_test.dart test/artwork_cache_test.dart test/workspace_artwork_transport_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。
- 变更 Dart 文件定向 analyze 无问题，Dart 格式及 `git diff --check` 通过。未改 Rust／依赖／持久化格式，未运行 APK／Apple 构建或真机 Profile；不把主机转场／Shader 测试当作设备视觉证明。

## 2026-10-18：歌词视口高度前缀按需复用

`LyricViewportMetrics.centerBeforePadding` 原来每次定位都从首行累加到目标行；长歌词的连续定位会重复访问相同的实测／估算行高，顺序访问全部行时总读取量呈二次增长。这个类只管理 Flutter 排版几何，不接管 Rust 时间轴、逐字规则或数值动效。

现在按需保存从零开始、与原实现同顺序累加的高度前缀。重复查询已覆盖的目标只读取目标行本身；向后定位时只补齐尚未计算的前缀。某行高度变化时只丢弃包含该行及其后的前缀；间奏留白插入、移位、改变高度或移除均从受影响的最早位置失效。仅切换间奏的偏移标志而行高未变时不重新累加。重排版 invalidate 和换歌 reset 都清空缓存。

不使用会改变浮点累加顺序的减法更新／树状求和，中心位置、跟随偏移及手动浏览锚点与冻结原算法直接精确比较。保留行高变化 0.5 px、留白变化 0.01 px 的原容差及未知行估算；不改字体、换行、间距、滚动弹簧、背景、时间轴或动画频率。缓存是视口实例内的一份前缀列表，随查询惰性增长至当前行数量级，不是全局歌词缓存；首次远距离查询或前部几何变化后仍可能执行线性累加。

先在原生产实现上通过几何对照和手动计时，再启用缓存。新增确定性读取次数断言：顺序查询 20000 行只读取 39999 次行高（原算法需 200010000 次）；预热到第 19000 行后，对邻近目标进行 240 次定位只读取 240 次；第 18000 行改高后重新定位第 19000 行只读取 1001 次。另覆盖布局签名、换歌后空／单行／长文档、间奏高度及非法输入、负／越界目标和 150 轮固定种子的混合更新。

Windows 主机 Flutter 3.47.7／Dart 3.13.5，同进程交替执行冻结原算法和新实现，预热 3 组、采样 7 组取中位数。每组对末尾邻近 32 行查询 240 次，消费全部结果，等价断言放在计时之外；这是已预热、几何不变的重复定位压力样本：

| 歌词行数 | 修改前生产路径／240 次 | 修改后同进程冻结原算法／240 次 | 修改后生产路径／240 次 |
| --- | --- | --- | --- |
| 200 | 0.300 ms | 0.146 ms | 0.001 ms |
| 2000 | 3.183 ms | 1.697 ms | 0.003 ms |
| 10000 | 14.780 ms | 8.882 ms | 0.003 ms |

不同进程间存在明显 JIT／调度波动，极短时间也受计时分辨率影响，不以墙钟阈值判断测试成功。上述数字不包含布局／绘制、锚点反查或完整滚动帧，也不代表常规歌曲、频繁前部重排版、真机帧率或功耗收益。

验证及复现：

- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_LYRIC_PREFIX_BENCHMARK=true test/lyric_viewport_prefix_test.dart`：7 项通过；普通运行时 6 项通过，1 项手动计时默认跳过。
- 33 个歌词／几何／时序／渲染／手动浏览／转场测试文件扩展回归：198 项通过、1 项失败、1 项手动计时跳过。PowerShell 选择方式：`$tests = @(rg --files test | Where-Object { (Split-Path $_ -Leaf) -match '^(lyric|flutter_lyric|native_lyric|mini_lyric|immersive_lyrics|blank_lyric_rows|app_page_transitions|secondary_navigation|adaptive_detail_workspace_transition).*_test\.dart$' }); & D:/flutter/bin/flutter.bat test --no-pub --reporter expanded @tests`。
- 失败为 `lyric_line_seek_wiring_test.dart` 的源码字符串断言：要求桌面 overlay 不包含 `NativeLyricFollowTimeline()`，但当前 overlay 已使用它。该测试不导入本次几何实现，只读取三份源码；测试及三份源码均与优化前 HEAD 一致（`git diff --exit-code HEAD -- test/lyric_line_seek_wiring_test.dart lib/player/player_page.dart lib/services/bluetooth_lyric_service.dart lib/desktop_lyrics/desktop_lyric_overlay.dart` 返回 0），单独复跑仍为 1 项通过／同一项失败。未为消除失败改动桌面歌词行为或放宽断言；不能把扩展回归报告为全绿。
- 变更 Dart 文件定向 analyze 无问题，格式及 `git diff --check` 通过。未改 Rust、依赖或存储格式，未做 APK／Apple 构建或真机 Profile；现有设备验收状态不变。

## 2026-10-18：界面翻译跳过无占位符的替换扫描

`lib/l10n/strings.dart` 的 `translate` 是界面、通知及后台适配器共用的轻量文案入口。此前每次调用都获取正则并执行 `replaceAllMapped`，普通按钮／菜单等不含占位符的文案也走完整替换流程。现在先按原语言规则取出模板；不含左花括号时直接返回模板，其余情况复用一份惰性初始化的占位符正则并执行原来的一次替换。

不缓存翻译结果、不改变词库或生成文件，不调整语言回退、文案、布局和动画。参数内容中的花括号不会再次插值，缺参／前导零／重复占位符及 null 转换保持原行为；即使没有参数，超出整数范围的数字占位符仍抛出原来的 FormatException，不能用“参数为空就直接返回”跳过。这里只优化 Flutter 侧文案适配，不迁移或新增重型应用逻辑。

新增冻结原算法的全词库精确对照：两份词库键并集、四种语言路径、四组参数；另覆盖未知文案、空字符串、非数字／嵌套／Unicode 花括号、整数上界／溢出及连续切换语言／参数。先在未修改的生产函数上通过全部 5 项（包括手动计时），再启用快路径重跑。

Windows 主机 Flutter 3.47.7／Dart 3.13.5，预热 3 组、交替采样 7 组取中位数，消费全部结果；计时外比较校验和，不以墙钟阈值判定通过。全词库样本为 1146 个键 × 三种语言 × 50 轮，另独立重复含数字占位符的文案，以免混合样本掩盖插值路径的退化：

| 样本 | 调用数 | 修改前生产函数 | 修改后同进程冻结原算法 | 修改后生产函数 |
| --- | --- | --- | --- | --- |
| 全词库混合 | 171900 | 73.909 ms | 72.790 ms | 21.083 ms |
| 仅数字占位符文案 | 172176 | 未单独采集 | 130.218 ms | 123.220 ms |

混合批次同进程约减少 71% 耗时，插值批次约减少 5%。这是集中调用的主机压力样本，不代表日常单帧会调用这些次数，也不是手机 release 帧率、冷启动、内存或功耗证明。

验证及复现：

- `D:/flutter/bin/flutter.bat test --no-pub --reporter expanded --dart-define=BAKA_TRANSLATION_BENCHMARK=true test/localization_strings_performance_test.dart`：5 项通过；普通运行时 4 项通过、1 项手动计时跳过。
- 14 个翻译／通知／设置及三个导航守卫文件扩展回归：113 项通过、1 项失败、1 项手动计时跳过。文件为 `localization_strings_performance_test.dart`、`localization_test.dart`、`media_notification_test.dart`、`audio_mixing_settings_test.dart`、`app_icon_settings_test.dart`、`lyric_display_settings_test.dart`、`lx_network_settings_test.dart`、`playback_settings_test.dart`、`player_appearance_settings_test.dart`、`wallpaper_settings_test.dart`、`settings_keyboard_layout_test.dart`、`app_page_transitions_test.dart`、`secondary_navigation_test.dart`、`adaptive_detail_workspace_transition_test.dart`，均位于 `test/`。
- 失败来自 `localization_test.dart:155` 对 JSON 和已生成词库的一致性断言：JSON 有额外键 `播放页隐藏状态栏`。该断言在调用翻译函数之前失败；测试、词库和两份 JSON 均与修改前 HEAD 一致（`git diff --exit-code HEAD -- test/localization_test.dart lib/l10n/catalog.dart lib/l10n/en.json lib/l10n/zh_Hant.json` 返回 0），单独复跑同样失败。本轮未修改无关词库，也不将扩展回归报告为全绿。
- 两份变更 Dart 文件定向 analyze 无问题，格式与 `git diff --check` 通过。未改依赖／Rust／持久化格式，未执行 APK／Apple 构建或真机 Profile，现有设备验收状态不变。

## 2026-10-18：混合文本中的 ASCII 跳过繁简字典查询

`rust/crates/baka-core/src/search_text.rs` 此前只在整串均为 ASCII 时走快速路径；歌曲标题／歌手／专辑同时包含中文与英文时，每个英文字母、数字、空格和 ASCII 标点仍会执行 HashMap 字典查询。现在在混合文本的字符遍历中直接保留 ASCII，仅为非 ASCII 字符查询原来的已解析繁简映射。原生搜索归一化仍留在 Rust；不增加缓存、依赖或 FFI 接口，不改变搜索匹配和显示文本，也不修改索引格式或重建策略。

字典不含 ASCII 键的既有穷举断言继续约束这个快路径。保留整串 Unicode `to_lowercase`，不能改成逐字符小写而破坏希腊词尾 sigma 等上下文规则。新增将全部 128 个 ASCII 值分别嵌入繁体中文／希腊文／土耳其文／emoji 的精确对照；原有全部 Unicode scalar、字典字符、幂等性及跨文字搜索测试一并通过。

先添加冻结本轮修改前算法的计时入口并在原生产实现上运行，再加入字符快路径。Windows 主机 Rust 1.99.0，每样本 10000 次 fold，预热 3 组、交替采样 7 组取中位数，用 black_box 消费输入／输出，等价断言置于计时之外。debug 下修改前生产函数四组分别为 4.562／43.711／43.561／94.278 ms，冻结算法为 4.563／41.830／42.939／93.343 ms，确认基线量级一致。最终优化构建的同进程结果如下，不能与 debug 数字混算：

| release 样本 | 修改前冻结算法／10000 次 | 修改后生产函数／10000 次 |
| --- | --- | --- |
| 纯 ASCII 标题 | 0.385 ms | 0.375 ms |
| 纯繁体中文 | 7.049 ms | 6.427 ms |
| 中英／组合音标／希腊文／emoji 混合 | 5.054 ms | 3.827 ms |
| 少量中文、主要为英文的标题 | 7.807 ms | 3.249 ms |

两个混合样本的批次耗时约减少 24% 和 58%；纯 ASCII 仍使用原先整串快路径。HashMap 随机种子、编译器与主机调度会带来波动，不设置墙钟通过阈值，也不将该结果外推为整个搜索页面或真机帧率收益。首次字典初始化不在这些预热计时中；重复调用已被上层搜索文本缓存命中时，本轮也不会再节省一次原生查询。

验证及复现：

- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-core -p baka-local-library --lib`：143 项通过、3 项手动压力／计时测试跳过，包含本地索引和跨源／分页／繁简搜索回归。
- `cargo +1.99.0 test --manifest-path rust/Cargo.toml -p baka-ffi search_text --lib`：1 项通过，验证实际重新编译的 C ABI 所有权、大小写开关、非法／空指针输入。构建有未修改的 `video_download.rs` 两个测试辅助函数 dead_code 警告，不宣称该构建零警告。
- `cargo +1.99.0 test --release --manifest-path rust/Cargo.toml -p baka-core --lib`：68 项通过、2 项手动计时跳过。手动基准：`cargo +1.99.0 test --release --manifest-path rust/Cargo.toml -p baka-core mixed_ascii_lookup_measurement --lib -- --ignored --nocapture`，1 项通过；去掉 `--release` 可复现 debug 对照。
- `cargo +1.99.0 clippy --manifest-path rust/Cargo.toml -p baka-core --lib --tests -- -D warnings`、变更文件 rustfmt 检查及 `git diff --check` 通过。未替换应用内已打包的动态库，未构建 APK／Apple 包或执行真机 Profile；需随正常原生应用构建集成，不能把宿主原生测试视为已安装应用验证。

## 后续测量门槛

下一轮需在 Android profile／release 实机记录冷启动、5000／50000 首滚动及 A–Z、歌词与流动背景同时运行、后台保存的 frame timing 和内存／功耗。未测量前，不提高全局图片缓存、降低效果或把本轮局部改善称作全项目性能已经优化完毕。现有 P0 真机发布验收仍未闭合。
