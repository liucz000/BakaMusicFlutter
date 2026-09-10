# BakaMusic (Flutter + Rust) 开发计划

> 建立于 2026-08-28。本文件是决策与里程碑的**唯一真源**。
> 与代码冲突时以代码为准，并回来更新本文。
> 严禁把计划写成成果——这是 Compose 废案的直接死因之一（详见 §1.2）。

---

## 1. 为什么重做，以及前两次为什么失败

### 1.1 参考源定位

| 源 | 路径 | 角色 |
|---|---|---|
| **CyreneMusic** | `D:\Github\Music\CyreneMusic` | **UI / 骨架 / 播放页的直接蓝本**（同技术栈，可移植代码） |
| flutter_miuix | `D:\Github\flutter_miuix` | 容器 / 控件 / 设置页 / 导航的组件供应 |
| BakaMusic (Electron) | `D:\Github\Music\BakaMusic` | 功能清单 + 插件宿主设计 + 备份格式 v3 |
| MusicFree | `D:\Github\Music\MusicFree` | 插件协议细节 + 音质降级策略 + 踩坑记录 |
| baka-plugins | `D:\Github\Music\baka-plugins` | 存量插件生态（7 平台，已在线运行） |
| 废案 A（Compose） | `D:\Github\Music\baka-music` | 反面教材 + provider 契约 + 协议知识 |
| 废案 B（Flutter） | `D:\Github\baka-music` | 反面教材 + KRC 解密 + LX 脚本样本 |

### 1.2 两个废案的死因（同一个，无例外）

**都把「拿到真实可播 URL」这唯一的关键环节留到最后，然后都没做。**

废案 A（Compose，4 个月，22760 行 Kotlin）：
- `MediaSourcePlugin` 接口**零实现**，`toMediaSourcePluginCatalog()` 恒返回空
- 全仓只能播一个常量：`SearchPreviewPlaybackUrl = "https://storage.googleapis.com/exoplayer-test-media-0/play.mp3"`
- `bridge/` 目录 4 个月只有一个 457 字节的 CLAUDE.md，`settings.gradle.kts` 里从未注册过任何 `:bridge:*` 模块
- `docs/DEVELOPMENT_PROGRESS.md` 声称「已支持导入 LX .js 音源、安装后启用、点击启停」——**代码里全仓无任何 LX / WebView / JS 引用**

废案 B（Flutter，3 周，8193 行 Dart）：
- `assets/plugins/` 下备齐 **6 个真实 LX 音源脚本共 261KB**，`flutter_inappwebview` 依赖也装了
- `plugin_service.dart` 18 行，两个 TODO，`getMediaSource` 直接 `return null`
- 素材齐全，执行器零行

两案几乎**同日开工**（B 案 04-15，A 案 04-16），B 案 05-04 停手。注意力分裂。

### 1.3 由此确立的硬约束

这七条不是建议，是纪律。违反任何一条都在重走废案的路。

1. **M0 必须先跑通插件宿主**，在写任何 UI 之前。UI 用最丑的 `ListView` 都行。
2. **不允许「空 catalog 静默通过」**。未解析状态必须显式失败且在 UI 可见。废案 A 的 `if (plugins.isEmpty()) return` + 假 URL 常量让系统在完全不可用时看起来一切正常，掩盖了唯一致命缺口 4 个月。
3. **不允许在文档里写计划当成果**。未验证的一律标 `[计划]`，跑通了才改 `[完成]`。
4. **不跨运行时嵌桥**。废案 A 想在 Kotlin/KMP 里嵌 Dart 运行时，成本高到没开工。Rust + QuickJS 是同一进程内的 FFI，性质不同——但同样不允许留「以后接上就行」的空接口。
5. **一次只做一个项目**。此仓库开工后，两个废案与 Electron 端进入只读参考状态。
6. **不自研液态玻璃**。两案在两个技术栈上都没做成（A 案 backdrop 参数搏斗后退化为朴素模糊；B 案最后两周只在调透明度）。视觉交给 miuix 的 blur 模块。
7. **单平台主力音源不锁死在单平台**。废案 A 的网易/QQ 因依赖 JCA 只能放 `androidMain`，iOS 拿不到，跨端承诺当场破产。Rust 侧做协议正好解决——一份实现，全平台。

---

## 2. 已定决策

| # | 决策 | 取值 | 依据 |
|---|---|---|---|
| D1 | 插件运行时 | **Rust + QuickJS（rquickjs）** | 存量插件是全部价值；baka-plugins 7 个插件的 15 个函数（搜索/歌词/榜单/评论/歌手/专辑/导入）都是可用资产；重写协议单平台 1000-1900 行，已被两案证伪 |
| D2 | 首个目标平台 | **Android** | 用户指定 |
| D3 | UI 设计语言 | **miuix 单一**（后续可能加 Cupertino） | 跳过 CyreneMusic 三套 UI 各写一遍的负担——其 `mini_player.dart` 79KB 里约 60% 是三框架重复分支，单套约 700 行足够 |
| D4 | 动态背景 | **Flowing** | 视觉更接近 Apple Music，CyreneMusic 生产在用 |
| D5 | 备份格式 | **兼容 `bakamusic.music-sheet-backup` v3** | 用户可从 MusicFree / Electron 端无损迁移歌单，是继任者最强说服力 |
| D6 | 目录与命名 | `D:\Github\Music\BakaMusicFlutter`，包名 `baka_music` | 避开已占用的 `BakaMusic` / `baka-music` / `baka-plugins` / `BakaThemePacks` |
| D7 | 播放器所在层 | **平台侧**（just_audio + audio_service），Rust 只做插件宿主+解析 | 2026-08-29 拍板，理由见 §D7 |

### D7：播放器放哪一层 `[已决定 2026-08-29]`

**播放留在平台侧（`just_audio` + `audio_service`，Android 上即 ExoPlayer/Media3），Rust 只做插件宿主 + 协议 + 解析。**

理由（讨论结论，2026-08-29 拍板）：
- **系统集成是决定性差距**：通知栏/锁屏媒体控件、音频焦点、耳机线控、蓝牙 AVRCP、Android Auto 语义全是平台 API，`audio_service` 封装完毕；Rust 侧则要手写 JNI + foreground service + 每平台一套——正是废案 A 死掉的那类工作量。
- **解码路径**：ExoPlayer 走 MediaCodec 硬件路径，功耗和 Hi-Res/高码率兼容性有保障；symphonia 纯软件解码在这两点上吃亏，而 flac24bit/hires 恰在项目音质目标内。
- **流媒体行为**：渐进式 HTTP、Range seek、SimpleCache 边播边下，ExoPlayer 全部现成。
- **播放状态就留在平台侧**：`MediaSource {url, headers, expires_at}` 天然无状态（URL 带签名会过期，断了要重解析），"重解析再喂 URL"的编排无论如何都跨 FFI；让 just_audio 持有队列/进度，经 `positionNotifier`（PORTING.md §6 接口面）单向喂 UI，Rust 不需要知道播放位置。
- **headers 已验证**：bilibili 的 URL 缺 Referer 直接 403，`AudioSource.uri(..., headers: ...)` 一行接住——M0 的 `MediaSource.headers` 字段就是为这条链路准备的。
- 三个参考源全是此方案（MusicFree=rn-track-player、废案 A=Media3、CyreneMusic=audio_service+audioplayers 生产在用）。

Rust 侧方案被否的关键点：唯一真实优点是"全栈单运行时"，但队列/降级逻辑放 Rust 只是把每条指令经 FFI 转发进状态机再转发出来，复杂度纯增，能力零增。

**M1 落地形态**：队列/循环/三级降级的**编排**在 Dart 层（降级的"解析"动作回 Rust 调）；Rust FFI 只暴露插件能力。

---

## 3. 里程碑

进度标记只允许两种：`[计划]` / `[完成]`。跑通了才改。

### M0 — QuickJS 宿主 spike `[完成]`

**这是整个项目的 go/no-go 闸门。纯 Rust，不碰 Flutter，不碰 UI。**

**2026-08-29 通过，且超出验收线**：`cargo test -p baka-plugin-host --test acceptance` 对 **7/7** 个脚本跑通 `search("晴天")` → `getMediaSource(…, "128k")` → 打印真实可播 URL（验收标准：≥3）：网易、QQ、酷狗、酷我、咪咕、B站、**JOOX**。同时通过的还有 21 个单元/集成测试（隔离性、CommonJS 加载、crypto NIST 向量、axios 本地端到端、shim 重声明兼容）。已知波动：QQ 自家搜索端点偶发空返回，重试即恢复——第三方端点行为，非宿主问题。

范围：
- `rust/crates/baka-plugin-host/` 建立 QuickJS 宿主，每插件一个 `Context`（真隔离）✅
- 实现插件宿主 API 的最小子集，够跑通脚本 ✅（见下方实测面）
- 用 `reference/harvested/lx-plugins/` 的 6 个真实脚本做验收样本 ✅

实测 shim 面（全部由脚本实际调用驱动，无一凭空预置）：

| JS 侧 | 实现方式 |
|---|---|
| `axios` | `reqwest`（validateStatus / JSON 解析 / arraybuffer 语义对齐 axios；**text/plain 里的 JSON 体也会解析**——网易 weapi 就是这么发的） |
| `crypto-js`（MD5/SHA1/SHA256/HmacSHA256/AES-ECB/CBC/Pkcs7/enc.*） | RustCrypto（`md-5` 0.11 / `sha1` 0.10 / `sha2` 0.11 / `hmac` 0.13 / `aes` 0.9 / `cbc` 0.2），hex 边界，NIST 向量测试 |
| `cheerio` | **纯 JS 迷你 DOM**（HTML 词法器 + 单 compound 选择器）。不用 `scraper`：其文档树非 `Send`，无法跨 await 持有 |
| `pako.inflate` | `flate2` zlib（KRC 歌词） |
| `he` / `qs` / `dayjs` / `big-integer` / `buffer` / `TextEncoder` / `btoa` / `setTimeout` | `html-escape` / 纯 JS / 纯 JS / 原生 BigInt modPow / Uint8Array 子类 / 纯 JS / 纯 JS / `futures-timer` |

**过程中确立的关键事实**（影响后续里程碑，已写进代码注释）：

1. **这 6 个脚本是 baka-plugins 的"服务端变体"**：`getMediaSource` 委托给服务端注入的 `requestMusicUrl(source, songId, quality)`，脚本头部还有 `UPDATE_URL` 引用。宿主据此提供 `load_script_with_prelude`（注入加载器前导码），源配置由调用方选择——验收测试注入的是免密的"全豆要"配置（handler 代码逐字取自 baka-plugins `functions/plugin.js`）。
2. **加载约定属于宿主而非调用点**：`API_URL`/`API_KEY`/`UPDATE_URL` + `requestMusicUrl` 的注入函数在 M1 封 FFI 时要跟着暴露给 Flutter 层（源选择是产品配置）。
3. **harvested 副本会过时**：mg.js 已从 baka-plugins 主干刷新（旧副本没有内置咪咕官方线路）；kw.js 换成用户 Vkey 研究区的 **v2.1.8 直连版**（自带酷我 web 解析链 + 纯 JS DES，不再依赖远端 handler）；新增 **joox.js v2.0.9**（同出该研究区，music_express vkey 链路直连）。其余未动（能用不动）。
4. **QuickJS 顶层 `const` 不进 globalThis 但进全局词法环境**——shim 若裸声明 `const qs` 会和脚本自己的 `const qs` 撞成 SyntaxError（MusicFree 记录的坑 #2 的 QuickJS 版）。整个 shim 包在一个 IIFE 里，全局只以 `globalThis` 属性暴露。
5. RustCrypto 2026 代际 API 有改名（`KeyIvInit::new_from_slices`、`BlockCipherEncrypt` 等），旧教程的 `cbc = "0.8"` 会直接解析失败。

**若失败的备选路线未启用**：远端音源保底 / 声明式音源配置——QuickJS 路线本身成立，无需分叉。

QuickJS 相对 MusicFree 的结构性收益（每插件独立 Context = 真隔离），自动消解它记录的四个 Hermes 坑：
- 嵌套 `Function('return function(){}')` 大插件 hang
- env/process 作形参导致插件 `let` 重声明冲突
- 多插件共用 global，需每次调用 `activateSandboxGlobals()` 重绑
- Hermes 无 gb18030/gbk，酷我歌词乱码需自制 TextDecoder

### M1 — 出声 `[完成 2026-08-29]`

**UI 用最丑的 `ListView`。这个里程碑的唯一目的是让链路活着。**

- ~~Rust FFI → Flutter（`flutter_rust_bridge` v2 + cargokit）~~ → **改用手写 C-ABI + JSON 边界**（`crates/baka-ffi`，6 个导出函数）。理由：宿主在 `call_entry` 本来就说 serde_json，M1 的 FFI 面只有 3 个真实函数，FRB 的代码生成链路收益不抵复杂度；类型安全绑定等面扩大后再评估
- Android 交叉编译 ✅ `aarch64-linux-android` + `x86_64-linux-android`（x86_64 是 5559 设备本体，arm64 备真机；`scripts/build-android.sh` 一键出双 .so 进 jniLibs）
- 搜索 → 点击 → 播放：UI（最丑 ListView）✅，`just_audio` + `audio_service` 接入 ✅
- Windows 冒烟测试 ✅：Dart Isolate → DLL → QuickJS → 真网，拿到网易云真实 URL

**链路验证证据（5559 设备，2026-08-29）**：搜索（wy/qq/kg/kw/mg/joox 全部真网返回结果）→ 点击解析 → ExoPlayer 发起拉流。最终一步（音频字节经 ExoPlayer 入耳）被**设备网络层的抓包代理**挡住：

> 模拟器网络 LinkProperties 带 `HttpProxy: 10.23.216.225:9000`（模拟器以 `-http-proxy` 方式启动，指向局域网抓包工具）。Java 栈（ExoPlayer/okhttp）走该代理，代理对音频流直接掐断连接（EOF）；Rust/Dart 不读系统代理所以搜索/解析/封面全部正常。**铁证**：同一咪咕 URL 直连 `206 + 1024B`，走该代理 `000/连接被断`。

**已解除（2026-08-29 12:5x）**：用户关闭抓包代理后，设备上咪咕《唯一》成功出声——进度从 00:00 走到 00:06、时长 04:13 从音频流真实读出（ExoPlayer 拉流 + 解码 + AudioTrack 全链工作）。kuwo 个别 web 直链 204 空响应属上游链接质量问题，归插件生态。M1 验收「真机从搜索到出声」达成。

**M1 过程中确立的工程事实**：
1. `rquickjs-sys` 0.9 不带 android 预生成绑定，其 bindgen 回退会用宿主头文件（类型布局错误）——已 vendor 到 `rust/vendor/rquickjs-sys` 并补上 android 绑定（与 musl 版字节一致，已 diff 验证），`[patch.crates-io]` 接管。升级 rquickjs 时同步维护
2. cc-rs 在 Windows 宿主交叉编译 android 时只认**连字符形式**的 `CC_<target>` 环境变量（bash 变量名不允许连字符，须用 `env` 前缀传递）；`AR_<target>` 同理必须给
3. 本机 Gradle 需要显式代理（`~/.gradle/gradle.properties`）；Kotlin 增量编译在本机损坏（JDK 21），已用 `kotlin.incremental=false` 绕过（android/gradle.properties）
4. Flutter assets 在 Android 上 C stdio 不可见——插件脚本必须以**源文本**过 FFI（`baka_engine_new` 收 JSON map），桌面调试直接读仓库文件
5. Dart 静态状态不跨 isolate：FFI 封装里每个 worker isolate 各自 open 动态库，引擎指针以地址（int）传递

### M2 — 播放核心 `[完成 2026-08-29]`

- 队列 ✅（替换列表播放 `playQueue`、插播 `insertNext`、删除 `removeAt`、随机打散=顺序表重排；UI 面先放开了 playQueue/next/previous/shuffle，队列管理页属 M3+）
- 三种循环模式 ✅（off/all/one，auto-advance 与手动 next 共用同一索引逻辑）
- **音质三级兜底** ✅（`services/quality_resolver.dart`：偏好档起播 → 阶梯有序降级 → 全败跨平台搜同名曲换源，换源候选要求时长 ±10s 吻合；阶梯与同曲判定是纯函数，单测 8/8）
- 通知栏 / 锁屏 / 音频焦点 / 耳机按键 ✅（audio_service MediaSession 全控件，真机通知栏截图验证；拔耳机暂停走 audio_session 的 becomingNoisy）
- 播放状态持久化与恢复 ✅（SharedPreferences 存队列/索引/模式/进度；重启恢复不自动出声，按播放先解析再 seek 到上次进度）

**没抄的**：MusicFree 的假轨 hack——auto-advance 用 just_audio 的 `ProcessingState.completed` 可靠语义（`_onTrackEnded → next(auto)`），与手动切歌共用同一条代码路径。

**真机验证（5559，2026-08-29）**：搜索 hello（wy）→ 点第 2 首（队列=全部结果，中途开播）→ next 切到第 3 首 → 通知栏媒体控件完整（标题/进度/上下曲/停止）→ force-stop 重启后当前曲恢复。单测：兜底阶梯 8/8；analyze 全绿。

### M3 — miuix 骨架 `[完成 2026-08-29]`

| 需求 | 状态 |
|---|---|
| 底部导航 `MiuixFloatingNavigationBar` | ✅ 悬浮胶囊三 Tab，真机切换正常 |
| 设置页 `MiuixSmallTitle` + Preference | ✅ `MiuixOverlayDropdownPreference`（音质偏好，持久化跨重启验证 128K）+ 关于（package_info_plus 真实版本号）；只放真实条目 |
| 提示 `MiuixSnackbar` + Host | ✅ 全局 host 接线完成，搜索 / 音乐库 / 设置页操作统一反馈 |
| 歌曲「更多」菜单 `MiuixOverlayIconDropdownMenu` | ✅ 插播 / 收藏 / 添加到歌单等真实动作 |
| 下拉刷新 `MiuixPullToRefresh` | ✅ M5 音乐库总览与列表详情接入 |
| 弹层 `MiuixOverlayBottomSheet` | ✅ 搜索结果「添加到歌单」选择器接入 |
| MiniPlayer | ✅ 从搜索页抽出为 `widgets/mini_player_bar.dart`，进 bottomBar 与导航栏组 Column，全 Tab 可见，底部 padding 由脚手架自动让位 |

**踩坑（重要，影响后续所有 miuix 页面）**：
1. `MiuixFloatingNavigationBar` 内部 `Align` 无 heightFactor，在 `MiuixScaffold` bottomBar 槽的**宽松约束**下会撑满全屏（把 body 挤没、自身画到顶上）。官方 example 也是放在有界容器（Stack/SizedBox）里的——必须给 `SizedBox(height: 52 + 底部留白)` 再入槽
2. miuix 文本在 debug 构建下有黄色下划线：主题引用了未打包的字体（MiSans）。release 不出现；要消掉就把字体文件加进 pubspec
3. `Material` 祖先：miuix 槽位里放 Material 控件（ListTile 等）需要自带 `Material(type: transparency)`——MiuixScaffold 不提供 Material 祖先
4. 二分定位法再次见效：bottomBar 依次只放 MiniPlayer / 只放 NavBar，两轮锁定元凶

要点沿用：miuix 是 Material 之上的皮，路由/GridView/TabBarView 照用 Flutter 原生；`MiuixSystemTheme` 外、`MaterialApp` 内、Builder 喂 ColorScheme（app.dart 已是此结构）；设置项保持 <30。

### M4 — 播放页 `[完成 2026-08-29]`

移植 CyreneMusic 的 Apple Music 风格实现。**溯源说明**：该实现的注释写的是「1:1 复刻 HTML」，复刻对象是某个 HTML/CSS/JS 原型（保留了 CSS transition 曲线、`transform-origin`、`InterludeDots.update` 的逐行移植）。**CyreneMusic 全仓无 AMLL 字样**，那份 HTML 也不在仓库里。

**进度 2026-08-29**：
- 歌词数据层 ✅：`lyric_line.dart` 原样复制；`lyric_parser.dart` 带 5 修复（二分查找 / ±50ms 翻译容差 / `[offset:]` 标签 / YRC-QRC 正则方向按上游保持）+ 两处顺手加固（QRC 两段式字级标签、行尾未计时文本保留——测试抓出来的）；`parseAuto` 嗅探分发
- 歌词测试 ✅ 16/16（YRC/QRC/LRC 样例、offset 位移、容差匹配、二分边界、外推 4 态、聚合权重、双阈值）
- 抽象 ✅：LyricClock（单 notifier + 500ms 外推，`lib/lyric/lyric_clock.dart`）、KaraokeProgress（进度/阈值纯函数）、LyricPalette/LyricFont（`lib/player/lyric_palette.dart`）
- 插件歌词链路 ✅：bridge.getLyric（契约 `{rawLrc, translation?}`）+ Rust 验收测试 kg 真网返回真实带时间戳歌词
- 播放页 ✅ 骨架真机可跑：封面（真图）/标题/preview-then-seek 进度条（拖动本地预览松手 seek）/上下曲控制/歌词视口（加载态/空态/错误态）
- **歌词显示真机验证 ✅（2026-08-29 晚）**：kw《Hello》播放页显示原文+中文翻译、视口跟随滚动。过程中抓到并修复一个真 shim 缺口：**kw 逐字歌词接口需要 TextDecoder（utf-8 + gb18030）**——正是 PLAN §1 预定 encoding_rs 承接的那个能力（Hermes 四坑之四），已补 `__baka.text_decode`（encoding_rs 后端）+ JS `TextDecoderShim`；解析器新增**增强型 LRC（A2，`<mm:ss.xxx>` 词级标签）**支持（kw 逐字接口的输出格式），含末词裁剪到下一行起点。测试 +3（19/19 全绿）
- **Flowing 动态背景 ✅（帧率实测）**：`lib/player/flowing_background.dart`。六步管线 isolate 化移植（image 包纯像素实现：降采样 150 宽 → box×3 近似 sigma90 → 网格扭曲强度 1.5 → 600² 一次逆映射放大+二次扭曲 → 饱和度 1.8 → 亮度检查 31% 压黑/提白）。**两个必记的坑**：(1) dart:ui 的 PictureRecorder 不能进 isolate，全管线必须纯 Dart；(2) async 实例方法里内联的 `Isolate.run` 闭包会共享方法上下文（含 this/Element 链）导致 unsendable——isolate 入口必须提为静态方法。**帧率实测（5559 模拟器 120Hz）**：120fps · worst 2ms——PLAN §4 风险项解除（管线在 isolate，主线程零负担）
- **行动画 ✅**：正弦扰动（sin(diff×0.8)×20，0.3 系数横移）+ 当前行弹性缩放（Cubic(0.34,1.56,0.64,1.0)——上游定义了却从未启用的曲线，已真正启用）。累积半高定位与滚动 ListView 的完整融合已在 M8 补齐
- 修复：值监听重建（音质选择后行内显示不刷新）、Material 祖先（MiniPlayer 进壳层后）
- 真机验证 ✅：Flowing 背景渲染、歌词+翻译+跟随、帧率徽标、行动画

必须先建 6 个抽象再动手，否则会把 CyreneMusic 的 7 处重复一起搬过来（`_shouldUseDarkText` 在两文件里字节级相同、`'Microsoft YaHei'` 散落 6 处、「暂无歌词」空态写了三遍、逐字进度公式至少三处）：

1. `LyricPalette` — 亮度自适应配色（current / normal / translation 三档）
2. `LyricProgress` — 纯函数，可单测
3. `LyricClock` — **Ticker + 500ms 上限外推 + 阈值节流**，产出单个 `ValueNotifier<Duration>` 供整行共享
4. `KaraokeFill` — 统一单字填充（ShaderMask + 64px 固定 fade + ASCII 分流）
5. `LyricViewport` — 窗口计算，且**换成真滚动**
6. 字体统一走一个 service，禁止字面量

详细取材清单见 `docs/PORTING.md`。

### M5 — 歌单 / 收藏 / 历史 + 备份 v3 `[完成 2026-09-06]`

- SQLite schema ✅（`lib/data/db/library_db.dart`）：playlists / playlist_tracks / favorites / history。曲目以完整 JSON 列存储（track_json）——保标量类型的关键设计；(platform, track_key) 只作索引键
- 备份 v3 ✅（`lib/data/backup/backup_v3.dart`，纯 Dart 照抄 MusicFree `backupFormat.ts`）：v3 往返标量类型逐字节一致（测试验证 number/string 双形态）、v2 字符串数字恢复、MusicFree v1 根级格式（平台缺省「本地」）、限额（128MB/2000 歌单/20 万曲/1000 插件）、非法 srcUrl 插件剔除。测试 10/10
- LibraryService ✅：收藏切换/歌单 CRUD/历史（500 条上限）/导出（歌单+我喜欢 → v3）/导入（收藏并入我喜欢表、歌单新建）
- Library 页 ✅ 真机渲染：总览（我喜欢/最近播放卡、听歌统计、我的歌单管理）、收藏与历史详情页、歌单重命名/删除对话框、下拉刷新
- 搜索菜单 ✅ 插播 + 收藏；播放成功自动记历史（真机 hist=4 验证）
- 设置页 ✅ 导出/导入备份（文档目录 MusicFreeBackup-*.json）

**踩坑**：Stack 只有 Positioned.fill 子节点时在宽松约束下收缩为 0×0（页面全白）——内容必须作为非定位子节点存在并配 StackFit.expand。IndexedStack 常驻缓存的 Tab 页需显式刷新通知器（切 Tab 重取数据）。

### M6 — 下载 `[完成 2026-09-08]`

- 下载队列 ✅：`DownloadService` 持久化任务，最多 2 个并发；支持取消、继续、移除、删除文件、清理已完成记录。应用重启后把中断任务恢复进队列，沿用稳定任务 ID 对应的 `.part`
- 断点与完整性 ✅：Range 续传严格校验 `206` / `Content-Range` 起点与总长；同时校验状态码、Content-Length、MIME 和 MP3/FLAC/M4A/OGG/WAV/AAC 文件签名；服务端忽略 Range 回 `200` 时安全重下；完成后在同目录原子 rename，错误扩展名按签名修正，已存在文件以 `(n)` 避免覆盖
- 下载后处理 ✅：写入 title / artist / album / album artist、原文+翻译歌词和封面；可另存同名 LRC。标签或封面失败以任务警告呈现，不抹掉已完成音频。封面 CDN 使用浏览器 UA，并保留插件请求头覆盖能力
- 文件命名模板 ✅：支持 `{title}` / `{artist}` / `{album}` / `{quality}` / `{platform}` / `{id}`，设置页可选预设或自定义并实时校验/预览；清理 Android/Windows 非法字符，按 UTF-8 字节数在 grapheme 边界截断
- 下载管理 UI ✅：miuix 页面展示排队/进度/完成/失败/警告，设置页提供管理入口、命名模板以及标签/封面/内嵌歌词/LRC 开关
- 数据归一化补强 ✅：`Track.fromJson` 同时兼容 LX 的 `singerList` / `artist`、字符串 album 和秒级 duration，修复此前搜索结果歌手为空、时长被当成毫秒及下载名出现 `Unknown` 的问题

**验证证据（5559，2026-09-08）**：真网搜索 wy `hello` → 下载 Adele《Hello》320k → 生成 `Adele - Hello.mp3`（12,958,360 B）与同名 `.lrc`（8,319 B）；ffprobe 验证 title/artist/album/album_artist、双语歌词和 4000×4000 front-cover 均已嵌入。`flutter analyze` 全绿、测试 76/76、debug APK 构建与覆盖安装成功。

**踩坑**：首选的 `flutter_taglib` Android 构建缓存按单文件复用，导致 x86_64 设备装入 32-bit so；改用 `audiotags` 的多 ABI 预编译库。其 Android 子模块仍声明 compileSdk 31，而当前 AndroidX 要求 34+，根工程在 `afterEvaluate` 仅把该 library 的 compileSdk 对齐到 36。

### M7 — 播放队列管理 `[完成 2026-09-08]`

- 队列可观察状态 ✅：`PlayerQueueSnapshot` 向 UI 同步完整列表与当前下标；替换队列、插播、切歌、删除、排序和启动恢复均主动发布快照
- 队列操作 ✅：新增点按指定曲目、拖动排序、删除单曲、清空队列；删除当前队尾时修正越界下标，清空会使并发中的旧解析 token 失效并停止当前播放
- miuix 队列页 ✅：展示曲序、标题、歌手、专辑与当前播放指示；支持随机/循环切换、长按把手排序以及带确认的清空操作；空队列有明确空态
- 入口 ✅：MiniPlayer 尾部与全屏播放页 AppBar 均可进入队列；MiniPlayer 播放/暂停图标改为监听真实 playing stream，修复状态图标不刷新的旧问题

**验证证据（5559，2026-09-08）**：从 MiniPlayer 打开 30 首恢复队列，列表正确显示 Adele / OMFG 等归一化歌手与专辑；点按第 2 首后系统 MediaSession metadata 切换为 `Hello / OMFG / Hello`，队列当前指示同步移动；清空确认弹层正常。`flutter analyze` 全绿、测试 80/80、debug APK 构建并覆盖安装成功。

### M8 — 歌词视口累计定位 `[完成 2026-09-08]`

- 独立 `LyricViewportMetrics` ✅：缓存每行实测高度，未构建的远端行使用稳定估高；任意行位置由前置行累计高度 + 当前半高计算，不再依赖惰性 ListView 中可能尚未创建的 GlobalKey
- 长歌词跟随 ✅：自动滚动可直接寻址列表远端行，当前行锚在约 8 行窗口的第 4 行（7/16）；首尾动态 padding 让第一行和最后一行也能落到合理锚点
- 主动失效 ✅：歌词切换会重建高度表；可用宽度或系统文字缩放变化时清空旧测量；活动行字号变化和换行高度更新后做无动画微调，避免累计漂移
- 实测高度回传 ✅：轻量 RenderProxyBox 仅在尺寸真正变化时于帧后上报，不在 build/layout 阶段触发状态修改；删除播放页整套逐行 GlobalKey

**验证证据（5559，2026-09-08）**：Martin Solveig / Dragonette《Hello》双语长歌词完整渲染；连续滚动到远端歌词并点按后显示 `00:59` 时间胶囊；最终构建首行中心落在视口 7/16 锚点，维持 120fps、worst 2ms。`flutter analyze` 全绿、测试 83/83、debug APK 构建并覆盖安装成功。

### M9 — 封面自适应歌词配色 `[完成 2026-09-08]`

- 封面主色提取 ✅：Flowing worker isolate 在已解码的 48×48 采样图上做透明像素过滤、4-bit 色桶聚合与饱和度加权，直接随背景产物返回 ARGB，不新增主 isolate 像素工作
- 歌词配色 ✅：当前行使用封面主色，并向黑/白最短方向校正到与歌词区 surface 至少 4.5:1 对比度；普通行与翻译仍沿用主题 onSurface 层级
- 封面网络链路 ✅：统一浏览器 UA / Accept，修复网易封面 CDN 对 Dart 默认 UA 返回 403；可见封面与 Flowing 背景共享同一份有界原图 Future，失败会逐出缓存供下次重试
- 换歌竞态 ✅：Flowing 加入 generation token；旧封面仍在处理时切歌，新封面不再被 `_processing` 短路，过期结果也不会覆盖当前页面

**验证证据（5559，2026-09-08）**：恢复队列中的 Martin Solveig / Dragonette《Hello》，原先 403 后显示音符占位的封面已加载为真实 `Club Sounds Summer 2014` 封面，Flowing 背景同步呈青蓝主色，歌词保持可读，120fps、worst 1–2ms；日志无 Flowing/Flutter 异常。`flutter analyze` 全绿、测试 87/87、debug APK 构建并覆盖安装成功。

### 延后（不进 v1）

悬浮歌词、桌面歌词窗口、迷你模式、WebDAV、评论、MV / 视频源、主题包、i18n、听歌识曲、Cupertino 第二套 UI。

**明确不做**：AMLL WebGL 逐字渲染（Electron 端那套是 WebGL + gl-matrix + shader，无法平移）、V2 CSS 主题包 + iframe 动态背景（Flutter 无对应物）、多窗口架构（Electron 端 MessageBus + extension preload 分权 + 三窗口 smoke 占了复杂度一大块，收益约 5% 场景）。

---

## 4. 早期需要实测的风险项

| 风险 | 说明 | 何时验 |
|---|---|---|
| **QuickJS shim 成本** | 整个项目最大的单点工作量 | M0，就是 M0 的全部内容 |
| **Flowing 背景在 Android 的性能** | 6 步管线**全在主线程**（`dart:ui` Canvas + `PictureRecorder` 无法跨 isolate）；亮度检测那步 `toByteData(rawRgba)` 是同步等 GPU 回读，CyreneMusic 自己的注释承认「readPixels is slow」；移动端 blur sigma 90/60 比桌面 12/6 高一个量级 | M4 开始前先单独做一个 demo 页实测帧率 |
| Rust FFI 在 Android 的构建链 | cargokit + NDK 配置 | M1 |
| 逐字歌词 60fps | 依赖进度外推（见 `PORTING.md`），CyreneMusic 卡拉OK面板那份实现的重绘驱动是断开的 | M4 |

Flowing 若实测不达标，`PlayerBackgroundService` 的枚举结构允许加一个 Mesh 分支——CyreneMusic 里有份完整的 Mesh 实现（纯 CustomPainter，性能可控），但它在那边是**死代码，从未实战验证**，且有个 `% 0` bug 要修。

---

## 5. 环境基线

| 项 | 版本 | 备注 |
|---|---|---|
| Flutter | 3.47.2 (stable) | 2026-08-28 升级；miuix 要求 3.44.4+ |
| Dart | 3.13.2 | miuix 要求 `^3.12.2` |
| Rust | 1.93.1 | Edition 2024 |
| Android target | `aarch64-linux-android` | 已装 |

**pubspec.yaml 的注释只写 ASCII。** miuix 1.1.1 修过这个坑：中文注释在中文 Windows（代码页 936）下让 `pub` 解析 YAML 直接失败。本机正是中文 Windows。

装 miuix 的 AI 技能包（让 Claude Code 用到 `Miuix*` 组件时自动加载精确签名，比凭记忆猜参数名可靠）：

```bash
npx flutter-miuix-skill
```

---

## 6. 变更记录

- **2026-08-28** — 建立项目。完成五个参考源的全量扫描（九次深读）。确立 D1-D6，D7 待确认。M0 定为 go/no-go 闸门。
- **2026-08-29** — **M0 通过（7/7 平台出真实可播 URL，验收线 ≥3）**。详见 §M0。关键事实：验收脚本是 baka-plugins 服务端变体（加载器注入 `requestMusicUrl`，宿主以 `load_script_with_prelude` 承接该契约）；网易 weapi 以 text/plain 发 JSON 体（http shim 加 lookalike 解析兜底）；mg.js 从主干刷新、kw.js 升级直连版、新增 joox（补 `URLSearchParams` / `Buffer.isBuffer` shim）。
- **2026-08-29（下午）** — **D7 拍板：平台侧播放**（理由见 §D7）。**M1 完成**：手写 C-ABI FFI（弃 FRB，理由见 §M1）、双 ABI Android 交叉编译、just_audio + audio_service 接入、最丑搜索页真机搜索成功、Windows 冒烟测试整链通过。期间定位并解除设备抓包代理对 ExoPlayer 音频流的阻断（证据见 §M1），真机搜索→点击→出声全链达成，咪咕《唯一》实际播出。
- **2026-08-29（傍晚）** — **M2 完成**：队列/循环/随机（顺序表模型）、音质三级兜底（可单测）、通知栏媒体控件全量、拔耳机暂停、播放状态持久化与重启恢复。真机验证连播/切歌/通知栏/重启恢复（见 §M2）。剩余尾巴：队列管理页（M3+ 的 UI 里程碑）、音质偏好设置项（M3 设置页）、auto-advance 的长播实测（机制与手动切歌同路径）。
- **2026-08-29（深夜）** — **M4 歌词管线完成**：数据层复制+5修复+两处测试抓出的加固；LyricClock/进度阈值单测全绿；播放页骨架真机可跑。
- **2026-08-29（深夜）** — **M4 完成**：TextDecoder(gb18030) shim 补缺（kw 逐字歌词链路）、增强型 LRC 解析（kw 逐字格式）、播放页真机验证（歌词+翻译+跟随）、Flowing 背景 isolate 化 + 帧率实测 120fps/worst 2ms（§4 风险项解除）、行动画（正弦扰动+弹性缩放启用回弹曲线）。
- **2026-09-06** — **M5 完成**：备份 v3 纯 Dart 实现（与 MusicFree 双向兼容，标量类型保留有测试钉死）、SQLite 本地库（track_json 保类型设计）、LibraryService + Library 页真实化（我喜欢/历史/歌单管理/听歌统计）、搜索菜单收藏、播放自动记历史（真机 hist=4）、设置页备份导出导入。真机 Stack 零尺寸布局坑修复（见 §M5）。下一步 M6：下载。
- **2026-09-08** — **M6 完成**：持久化下载队列（并发 2、取消/继续/清理）、严格 Range/长度/MIME/签名校验、稳定 `.part` 与原子完成、标签/封面/双语歌词/LRC 后处理、可校验文件名模板、miuix 下载管理与设置项全部落地。同步补强 LX Track 字段归一化并修复搜索页 Stack 零尺寸。5559 真网下载 Adele《Hello》通过，ffprobe 验证标签、歌词及 4000×4000 封面；analyze 全绿、测试 76/76、debug APK 安装成功。
- **2026-09-08（续）** — **M7 完成**：补齐 M2/M3 遗留的播放队列管理页与可观察队列状态，支持点按切歌、移除、清空、拖动排序、随机/循环切换，并从 MiniPlayer 和全屏播放页进入；同步修复 MiniPlayer 播放态图标刷新。5559 恢复 30 首队列并切到 OMFG《Hello》，MediaSession metadata 同步；analyze 全绿、测试 80/80、debug APK 安装成功。
- **2026-09-08（续）** — **M8 完成**：补齐 M4 遗留的歌词累计半高定位。新增可单测的 `LyricViewportMetrics`，以实测高度 + 远端估高寻址惰性列表任意行，加入 7/16 锚点、首尾 padding、宽度/文字缩放失效与尺寸变化微调，移除逐行 GlobalKey。5559 双语长歌词滚到远端并显示 `00:59` 时间胶囊，最终首行中心精确落在 7/16，120fps/worst 2ms；analyze 全绿、测试 83/83、debug APK 安装成功。
- **2026-09-08（续）** — **M9 完成**：接通封面主色到 `LyricPalette`，加入 4.5:1 对比度校正；播放器封面请求统一浏览器头并与 Flowing 共享原图缓存，修复网易 CDN 403 占位图，同时修复快速换歌时旧 `_processing` 阻断新背景的竞态。5559 真实封面与青蓝 Flowing 背景同步显示，120fps/worst 1–2ms；analyze 全绿、测试 87/87、debug APK 安装成功。
- **2026-08-29（夜）** — **M3 完成**：悬浮胶囊导航（含 bounded-height 踩坑，见 §M3）、MiniPlayer 抽出进 bottomBar 全 Tab 可见、设置页真实条目（音质偏好下拉持久化跨重启验证 + 关于版本）、歌曲行 ⋮ 插播菜单生效。音质偏好从常量升级为可配置+持久化。尾巴：Snackbar 显示时机待复核、队列管理页（M4/M5）、下拉刷新与 bottom sheet 等有真实场景再加。下一步 M4：播放页（歌词引擎移植，先建 6 抽象 + Flowing 背景帧率实测）。
- **2026-09-03** — **M5 UI 接线完成，里程碑保持计划态**：音乐库接入收藏 / 历史 / 自建歌单 CRUD 与播放动作；搜索更多菜单接入添加到歌单；设置页备份 v3 接入 Android 系统文档选择器；补上 MiuixPullToRefresh / MiuixOverlayBottomSheet 的真实使用场景。同期修复 `just_audio.play()` 被 await 到整曲结束导致历史与 UI 阻塞的问题。analyze 全绿、测试 39/39、debug APK 构建成功；听歌统计与插件注册表仍待落地。
