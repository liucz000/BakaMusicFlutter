# Apple Music / Temari 原生集成方案

日期：2026-11-16。范围：客户端方案设计 + 外部插件仓库接口实现。
客户端已实现 Android 优先的原生 AAC/ALAC 流式播放链路；合成主机测试通过，真实音源及设备音频尚待验证。Apple 平台另行评估。
这不是本地音乐 P0 的新增前置项，不改变本地文件直读政策或既有本地 P0 顺序。

## 依据与现状

| 依据 | 精确位置/版本 | 已确认 |
| --- | --- | --- |
| Temari 本地源码 | `../Temari`，85c67622adb339142a1dc22841a09e0b81373694，Cargo 0.3.1 | Rust 标准库实现、无第三方依赖；template_from_json + rounds::decrypt |
| kunyin | `../kunyin`，a76f2f353be1508bc92ac68654a27885709c0dbe | platform/am 下 HLS、初始化段、索引、虚拟 MP4、Temari 模板调度；PlayerViewModel 的 AAC/ALAC 分流 |
| 歌词参考 | `D:/Downloads/apple-music-lyrics.js`，导出版本 1.0.0 | TTML 原文交给宿主，不移植其独立 token/第三方 API 路由 |
| 已有解码 | `rust/crates/baka-proxy/src/local_alac.rs` | Symphonia 0.6.1 的 ALAC/isomp4 已启用，本地可 seek FD → PCM/WAV |
| 已有桥接 | baka-ffi/src/local_alac_jni.rs、third_party/just_audio/android/.../BakaAlacDataSource.java | 原始本地文件描述符入口，不可直接用于网络 HLS |
| 已有代理 | baka-proxy/src/lib.rs、baka-ffi/src/playback.rs、plugin_call.rs | 只按 ekey/cek 识别加密源；普通取流在分流前要求顶层 url |

以上是源码观察，不是参考应用运行或当前设备播放证明。
Temari 与 kunyin 保留 MIT 许可/版权；复用代码前记录对应源文件及版本。

## 职责边界

插件负责所有音源业务 HTTP：搜索、专辑、歌手、歌词、取流、解密模板 API。
`../baka-plugins/plugins/am.js` 是通用模板；音源地址、鉴权与适配由分发端注入。
客户端不硬编码 c.wwwweb.top、不保存音源账号、不实现备用搜索/歌词业务。

Rust 负责 HLS/MP4 解析、Range 音频下载、Temari 解密、ALAC 解码、seek、会话缓存和取消。
Flutter 复用原播放器/歌词 UI，只接收可播放的本机代理地址、时长和用户可理解的错误。
不引入 JS/WASM 解密、FFmpeg 或 kunyin 的第二套 ALAC 解码器。

```mermaid
flowchart TD
  A[插件 getMediaSource] --> B[原生识别 apple-hls v1]
  B --> C[下载清单与初始化段 / 构建样本索引]
  C --> D[所属插件 getAppleMusicKey]
  D --> E[Temari 模板 / 分片样本解密]
  E --> F{实际编码}
  F -->|AAC| G[虚拟 M4A]
  F -->|ALAC| H[已有 Symphonia 解码核心 / 虚拟 WAV]
  G --> I[本机 MediaProxy / Range]
  H --> I
  I --> J[just_audio / Media3]
```

## 插件与宿主协议

规范及 HTTP 合约见 `../baka-plugins/docs/APPLE_MUSIC.md`。
`getMediaSource` 返回 type=apple-hls、quality、可选 expiresAt，
appleMusic={version:1,playlistUrl,adamId,keyEndpoint,codec,audioGroup}。
不含顶层 url；旧版按无可用源失败，避免将加密 HLS 标成普通音频。
首个客户端改动必须在 playback.rs 的 URL 校验之前识别此描述，且 plugin_call.rs
直接 getMediaSource 和下载入口要一致处理。未知版本明确失败，不落回普通 URL。

Key callback 只从当前 provider 的已注册实例调用 `getAppleMusicKey`，
参数 {adamId,uri,keyEndpoint}，得到原始模板 JSON。
仅在取流 promise 已结束后调用，不在 QuickJS 锁内回调同一实例，避免死锁。
以 WorkspaceRequestGuard 和播放请求 token 约束实例归属、账号配置版本和会话寿命。
remove/reload、切工作区、停止或下一首后，旧模板和异步结果不得再发布。
插件不可在 descriptor 指定别的 provider、任意 JS 入口或注入客户端请求头。

## 原生模块与实现顺序

1. 固定依赖与协议：将 Temari 以保留许可的 vendored Rust crate 加入 workspace，
   基于上表提交固定源码；正式构建不得引用开发机 `D:/Github/Music/Temari` 绝对路径。
   rlib 静态链接到已有 baka 原生库，不增加 Temari JNI/.so。定义 AppleHlsDescriptorV1，
   加入严格解析、未知版本、不可用编码错误和代理分流；保留现有 ekey/cek 回归。
2. `baka-proxy/src/apple/`：拆为 playlist、mp4、index、decrypt、reader、session；
   基于 kunyin 移植行为，Rust 解析版本以本地 fixture 验证。新增异步 key-provider trait，
   由 baka-ffi 实现插件回调；proxy 不依赖某家后端或业务字段。
3. AAC 先闭环：解析媒体清单、EXT-X-MAP、BYTERANGE、KEY 切换和相对 URL，
   拒绝直播/未支持 master 或编码组合并明确错误；需要 master 支持时明确选择目标变体，
   不把 master 当媒体清单继续解析。解析 moov/trex/tfhd/tfdt/trun/senc 的实际样本与子样本范围，
   保留明文范围，只解密受保护样本；重建正常 moov/mdat 表，输出可 Range 的虚拟 M4A。
4. ALAC 复用：从 local_alac.rs 提取与文件来源无关的解码/PCM/WAV 核心，
   本地 OriginalFile/FD 包装保持原行为。新增网络 ApplePacketSource 或可 seek MediaSource，
   将解密后的 ALAC 包和真实 codec config 交给同一 Symphonia decoder。
   优先包级输入以免重复网络读；验证 reset/seek 初始化、bit depth、sample rate、channels，
   不能仅按 flac/hires 标签选择解码器。不得更改本地源为复制到缓存的路径。
5. 接回现有播放与歌词：代理消化 descriptor 后才返回本机 url、空上游鉴权头、实际媒体信息。
   使用当前 Rust TTML/富歌词解析和 vocal/timeline 规则，JS 不降级排版或时间。
   `chroma/chase` 及 translation/romanization 补充字段须验证当前宿主是否消费，缺口单独列清。

## 流式读取、seek 与生命周期

- 先读取索引所需范围，不能等整首下载完成才能起播；为每个 box/sample/index 设置长度上限，
  对范围、加法溢出、畸形 sample count 和 Temari 模板长度做验证，避免不可信输入触发 panic/OOM。
  Temari 原始 template parser 有简化 JSON 处理；宿主先用 serde 校验、大小限制后再转换，
  不以未经验证的字符串直接进入含断言的辅助加载函数。
- 按 (session,keyUri) 合并模板请求，解密分片 LRU 暂定 24 MiB；合并相同在途 Range，
  阻塞解密/解码在 spawn_blocking 上，限制并行数并检查取消。
  逐包 PCM 缓存而不是缓存全曲 PCM；模板随会话释放，不持久化到歌曲/日志。
- seek 按样本时间索引定位分片/包，解码后丢弃前导帧，按请求的 WAV 字节位置精确输出；
  覆盖 AAC priming、ALAC 时标换算、最后不足一包和首尾边界；大于 RIFF 上限不能截断长度，
  必须选 RF64 支持或明确拒绝该输出路径。
- 代理校验 Range/Content-Range、EOF、短响应和源变化；音频请求不携带插件 API Key，
  沿用工作区网络守卫、超时和重定向规则。代理会话使用随机令牌，撤销后不可继续读取。
- URL/模板鉴权失效最多刷新一次，通过所属插件重新取流；核对歌曲/编码/采样参数后重建会话，
  无法保持参数时安全重新准备，不能将两种质量的数据拼接；普通网络重试单独限次。
- 第一阶段仅会话内缓存；现有下载器不得直接存储加密 m3u8 并报告成功。
  播放闭环之前下载明确不支持；后续共享解密读取器写 M4A，不以解密成功宣称下载可播放。

## 验收与体积

| 阶段 | 必须通过 | 当前状态 |
| --- | --- | --- |
| 插件 | 分发注入、搜索分页、专辑全部页、歌手作品、原始 TTML、媒体描述和 key 回调、无凭据泄露 | mock 合约已实现；真实 API 待联调 |
| Rust 协议 | 旧 ekey/cek 不回归；新旧宿主可预期失败；未知版本/越界明确拒绝 | 已实现，主机回归通过 |
| 解密 | Temari 对照向量；公开分片/多 key/subsample；逐包输出与参考一致 | 合成向量及模板回调通过；真实源待验证 |
| 播放 | AAC + 16/24-bit ALAC、不同采样率，PCM 与可信解码参考一致；真实起播、暂停/切歌/seek | 主机 PCM/seek 通过；真实设备待验证 |
| 稳定性 | 短读、超时、过期刷新、取消、工作区切换、移除插件、无死锁与残留会话 | 核心会话实现及合成测试通过；设备待验证 |
| 歌词 | TTML 翻译/罗马音/双声部/背景声/时间轴和封面滑动复用 | 待设备验证 |
| Android | arm64 release APK，仅 arm64 库；真实设备音频与前后台证据 | 待实现后验证 |

构建使用 D:/flutter，APK 默认 `--target-platform android-arm64 --split-per-abi`。
比较同一提交基线、相同 release 配置的 APK 总大小、压缩后 native entries 与库未压缩大小；
复用 ALAC/HTTP/MP4 能力，预计新增主要为 Temari 与解析适配。
kunyin 的 arm64 libtemari.so 为 690288 字节，仅是参考，不能当作本项目最终 APK 增量。
集成后再给体积结论，不把此前 0.5–1.5 MB 估算当测量值。

## 方案阶段交付记录（实施前历史）

仅新增本方案与插件仓库的通用 am.js、ikun 注入、订阅/页面配置及 mock 测试。
没有修改现有 Rust 播放器或本地 ALAC，未导入整个 kunyin、未引入 FFmpeg、未构建新 APK。
下一步按上述 1→5 实施客户端；真实接口联调需要有效音源 Key，但不应把它写进仓库或文档。
插件验证：`npm test` 142 项，109 通过、33 跳过、0 失败（AM 9 项通过）；
`node --check plugins/am.js`、插件仓库 `git diff --check` 通过。
安全扫描新增插件无发现；未执行客户端构建或设备测试，因为本次客户端只有方案文档。


## 实施进度（2026-11-16，本次提交）

已实施：Temari 固定源码 vendoring，静态 rlib；apple-hls v1 严格分流；
注册插件所属的 key/refresh 回调；VOD BYTERANGE/MAP、单音轨 MP4 初始化段与
样本/子样本索引、按需 Range、Temari 解密、虚拟 M4A；共享 Symphonia ALAC
入口输出可随机 seek 的虚拟 WAV；会话内 24 MiB 缓存、签名流过期单次刷新、
工作区/插件 generation 撤销；下载明确返回暂不可用，不保存加密清单冒充音频。
客户端不绑定后端地址，搜索、取流、歌词、模板业务继续通过通用 am.js 插件。

已验证：Rust proxy 单元 31 项通过（含增补刷新分片布局回归）；集成测试 39 项通过、4 项外部样本跳过；
FFI 全量 367 项通过、5 项跳过。Windows 扩大测试栈 `RUST_MIN_STACK=16777216`；
默认测试栈下 DTS 现有集成用例发生 stack overflow，不能称默认参数全量通过。
Apple 专项包含实际 QuickJS 插件回调→模板→本机 HTTP 的闭环，Temari 与固定
版本原库 DLL 的合成向量一致；16/24-bit ALAC PCM 与已有冻结 SHA-256 一致；
AAC 经 Symphonia 独立解复用验证样本边界；覆盖随机字节 seek、签名刷新、
坏模板/样本布局、未知协议版本与撤销。测试材料没有真实歌曲或账号凭据。

歌词沿用插件宿主已存在的 Rust `lyric_parse` 桥：rawLrc、translation、
romanization 会原生解码与解析；TTML 原文由插件提供，不增加 JS 排版/时间处理。
富歌词及双声部仍需使用真实服务返回值与设备验证，不能将主机音频测试当作歌词设备证据。

剩余限制：不支持 master/live/discontinuous HLS、多轨、跳块 pattern encryption；
要求上游精确 206 Range，未支持的布局明确失败；初始化模板 API 失败直接报告，
不中途无限刷新凭据。未实现下载、Atmos。模板/会话内存按已有代理 TTL 回收，
插件撤销后禁止读取，但并非立刻擦除每个空闲会话的内存。


Android 构建记录：Rust 1.100.0 + NDK 29.0.14206865，aarch64-linux-android
release 编译通过；Flutter 使用 D:/flutter，执行
`flutter build apk --release --target-platform android-arm64 --split-per-abi` 成功。
APK 检查仅含 arm64-v8a，原生库为 libapp、libbaka_ffi、libdartjni、
libdatastore_shared_counter、libflutter；没有新增 FFmpeg/Temari 独立动态库。
签名 v2/v3 验证通过。最终包见 build/app/outputs/flutter-apk/app-arm64-v8a-release.apk。
真实源播放、设备音频、前后台与字幕视觉证据仍未验证，不能用构建成功替代。
最终打包使用当前工作区原生源码；本提交仅包含 Apple 集成，未包含原有未提交的 Live PV 修改。


## Real-provider playback fixes (2026-11-16)

ADB native stacks symbolicated against the matching ARM64 library confirmed a
recursive workspace-policy mutex lock in the Apple provider check. A real
workspace-bound plugin lease also locks that policy; checking it inside another
policy publication blocked playback and subsequent UI policy calls. The checks
now run sequentially, with admission and generation publication still enforced.
A separate OS-thread watchdog and workspace-bound plugin-to-proxy test cover it.

The first device fix removed the freeze, but Apple playback fell back to another
provider. An isolated real-provider call identified
`apple_multiple_sample_descriptions`: the ALAC init has two equivalent protected
descriptions. The parser now validates every entry, accepts up to sixteen with
identical clear audio configuration and IV size, checks default/fragment indexes,
and collapses the clear output table to one entry. Incompatible audio entries
still fail. A synthetic test covers normalization, index bounds and disagreement.

The existing device-injected source key was used in memory for request checks;
no credentials, signed URLs, templates, native stacks or device databases are
tracked. Real search returned song quality declarations, media returned ALAC,
and the key callback returned the expected template fields. Windows native
plugin -> real media -> Symphonia ALAC -> HTTP WAV returned 206, 8192 bytes
including a RIFF/WAVE header and nonzero decoded PCM. This host probe explicitly
bypassed the local HTTP proxy for loopback requests.

Validation: FFI 368 passed / 5 ignored with
`RUST_MIN_STACK=16777216`; proxy 71 passed / 4 ignored (32 library + 39 integration), including the new
parser case. The default Windows stack still overflows in an existing DTS
integration test; rerunning with the documented 16 MiB test stack passed.
The generic security scanner does not cover Rust (zero scanned files); manual
review covered sequential policy checks, revocation, descriptor bounds and
absence of credentials in tracked changes. The final ARM64-only release APK was installed over the existing app. Android
17 device logs show native playback at flac quality using the Symphonia decoder,
with a successful source load in about 4.7 seconds. MediaSession reported PLAYING
and position advancing from about 6 to 72 seconds; the app remained responsive
and playback continued in the background. The device quality sheet opened
successfully and displayed flac and 320k choices. File sizes remain unknown
because the provider returned no sizes. Speaker/listening confirmation remains
a separate user check; no audio capture was performed.


## Apple downloads and desktop-aligned conversion (2026-11-16)

Apple download resolution retains the disposable plugin generation through
key/refresh callbacks. Task-bound proxy sessions return clear encoded M4A,
retaining ALAC/AAC rather than the playback WAV representation. Native integrity,
resumable task partials and collision handling apply; provider endpoints/keys
remain in the plugin.

Download settings now match desktop BakaMusic at e11c352e: Original (default) or
Auto, inspecting actual codecs only for MP4/M4A/M4B/M4R. Lossless selects FLAC,
AAC/MP3 selects MP3; Dolby/DTS, unknown codecs and native containers stay original.
MP3 offers 192/256/320 kbps CBR and default LAME V0 VBR, with a finalized seek
frame. Conversion failures keep and tag the original and complete with a warning;
cancellation/revocation still stop work. Successful outputs receive tags before
queue completion is persisted and the transferred source is removed.

See `rust/crates/baka-proxy/src/transcode/DESIGN.md` for exact source reference,
format/layout limitations, lifecycle and source/relinking notices. This change
replaces the earlier uncommitted forced-target implementation; its prior build
and real-provider measurements do not verify this correction.

Validation for this correction: `cargo test -p baka-ffi -p baka-proxy --locked`
passed (FFI 372 passed / 7 ignored; proxy 77 passed / 4 ignored), using
`RUST_MIN_STACK=16777216` on Windows. After adding the high-rate FLAC roundtrip,
all 6 focused conversion tests passed. Flutter download regressions: 57 passed,
including real ALAC/AAC/MP4-FLAC and unsupported-cookie fallback downloads,
metadata writing, durable cleanup, native source/task revocation, iOS submission
and queue/settings restoration. Targeted Dart analysis passed. ARM64 release
native build passed with bundled LAME; no APK install/device test was performed.
Clippy completed with existing workspace/vendor warnings; the new rate-selection
style warning was fixed. Change/quality scans and manual lifecycle/license review
completed; scans alone do not establish runtime or format parity.

iOS linking, background encoding and Android/iOS UI device journeys remain
unverified.
