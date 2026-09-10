# PORTING.md — CyreneMusic 取材清单

> 本文是 `PLAN.md` §M4 引用的详细取材清单。
> 上游：`D:\Github\Music\CyreneMusic`（Flutter 3，248 个 Dart 文件）。
> 结论基于对 4 个文件的逐行通读：`player_fluid_cloud_lyrics_panel.dart`(1541 行)、
> `mobile_player_fluid_cloud_lyric_panel.dart`(1569 行)、`player_karaoke_lyrics_panel.dart`(786 行)、
> `lyric_parser.dart`(357 行) + `lyric_line.dart`(88 行)。
>
> 变更记录
> - **2026-08-28** — 初版。

---

## 0. 一句话结论

**歌词引擎从流体云面板拿，交互设计从卡拉OK面板拿，两者不要整体照搬任何一个。**
解析层（`lyric_line.dart` + `lyric_parser.dart`）可近乎直接复制，但必须带上 §4 的 5 个修复。
移植前先建 §5 的 6 个抽象，否则会把 CyreneMusic「三套歌词模式零共享抽象」的债一起继承过来。

---

## 1. 取材总览

| 要素 | 取自 | 上游文件 | 可移植度 | 备注 |
|------|------|----------|----------|------|
| 逐字填充引擎 | 流体云面板 | `player_components/player_fluid_cloud_lyrics_panel.dart` | ~90% | 零 pub 依赖，只用 `dart:ui` + `dart:math` |
| 行位移/缩放/模糊动画 | 流体云面板 | 同上 `_ElasticLyricLine` | ~90% | 累积半高偏移 + 正弦扰动 |
| 间奏呼吸点 | 流体云面板 | 同上 `InterludeDots` | 100% | 逐行从 JS 移植，注释里留着原 JS |
| 窗口化滚动 + 时间胶囊 | 卡拉OK面板 | `player_components/player_karaoke_lyrics_panel.dart` | 交互设计参考 | **代码不要**，重绘驱动是坏的 |
| 拖拽步进手感 | 移动端流体云面板 | `mobile_player_components/mobile_player_fluid_cloud_lyric_panel.dart` | 逻辑参考 | 累积 delta，替掉桌面的滚轮 |
| 单行模式 | 沉浸式布局 | `player_components/player_immersive_layout.dart` | 布局参考 | miuix 下需重排 |
| 歌词模型 | 直接复制 | `models/lyric_line.dart` | 100% | 88 行，纯数据 |
| 歌词解析 | 直接复制 + 修复 | `utils/lyric_parser.dart` | 95% | 见 §4 |
| Flowing 背景 | 直接移植 | `services/dynamic_bg_processor.dart` + `player_fluid_cloud_background.dart` | ~80% | 6 步流水线 + `drawVertices` |
| 播放器接口面 | 只抄接口 | `services/player_service.dart`(113KB) | 13 个成员 | 见 §6 |

---

## 2. 逐字填充引擎（从流体云面板拿）

### 2.1 为什么是它而不是卡拉OK面板

卡拉OK面板（`player_karaoke_lyrics_panel.dart`）的逐字重绘驱动是坏的：它没有独立 Ticker，
依赖外层 `AnimatedBuilder` 的重建节奏来推进填充进度，实际表现是掉帧和跳变。
流体云面板的 `_KaraokeTextState` 持有自己的 `Ticker`（`SingleTickerProviderStateMixin`），
每帧自行外推进度，这才是能用的实现。

### 2.2 必须照搬的 5 个数值决策

这些是上游反复调过的，别自己重新猜：

| 机制 | 值 | 位置 | 作用 |
|------|-----|------|------|
| 进度外推上限 | **500 ms** | `:903` / `:1371` | `position` 每 ~200ms 才更新一次，逐字要靠外推补帧。超过 500ms 判定为 seek，停止外推，避免跳转瞬间位置乱飞 |
| 重绘阈值（ASCII） | **0.001** | `:1131` | 拉丁文本按字母切分，粒度细，阈值必须小 |
| 重绘阈值（CJK） | **0.005** | `:1131` | 汉字整字填充，阈值放大 5 倍省重绘 |
| 渐变淡出宽度 | **固定 64 px** | `:1243` | 关键：**不是按比例**。短词不会被整体糊掉，长词也不会显得突兀 |
| 首帧淡入 | `< 500ms` 时 `opacity *= (t-500)/500` | `:1404-1407` | 行激活瞬间的淡入 |

```
外推逻辑（伪码，来自 :888-916 / :1359-1371）
  timeSinceSync = now - lastPositionUpdateTime
  if (isPlaying && 0 < timeSinceSync < 500ms)
      effectivePos = position + timeSinceSync     // 补帧
  else
      effectivePos = position                     // 停止外推
  newProgress = (effectivePos - word.start) / word.duration
  if ((newProgress - _lineProgress).abs() > threshold) setState/markNeedsPaint
```

### 2.3 呼吸缩放

`:1389-1396`：目标周期 1500ms，`scale *= sin(1.5π - (t/breathe)*2)/20 + 1`。
振幅 1/20，即 ±5%。行内每个词错开相位。

### 2.4 ShaderMask 用法

`_KaraokeText` 用 `ShaderMask` + `LinearGradient` 做填充边界，
`transform-origin` 对应到 `Alignment.centerLeft`（上游注释直接写着 CSS 的 `transform-origin: left center`）。
拉丁文本先按字母切成独立 `TextSpan` 再逐个填充；CJK 整字填充。

---

## 3. 行动画与交互

### 3.1 行位移（从流体云面板拿）

核心是**累积半高偏移 + 正弦扰动**，不是等距排布：

```
// :355
sineOffset = sin(diff * 0.8) * 20.0      // diff = 该行到当前行的索引差
targetY = 累积(前面各行高度的一半) + sineOffset
delay   = |diff| * N ms                   // :407，波浪式错开
```

三个时长常量（`:32-34`）：

```dart
const kScrollDuration = Duration(milliseconds: 800);
const kShrinkDelay    = Duration(milliseconds: 400);
const kShrinkDuration = Duration(milliseconds: 500);
```

行动画曲线：`Cubic(0.34, 1.56, 0.64, 1.0)`（`:524`，上游注释标明来自 HTML 的
`transition: transform 0.8s cubic-bezier(0.34,1.56,0.64,1)`），800ms。
**注意**：上游这个 `elasticCurve` 是死代码（见 §7），桌面端实际没有回弹过冲。
我们要的是**启用它**，而不是继承这个 bug。

### 3.2 窗口化滚动（从卡拉OK面板拿设计）

| 参数 | 值 | 位置 |
|------|-----|------|
| 可见行数 | 8 行 | `:209` 附近 |
| 当前行位置 | 索引 3（第 4 行） | `:209` `currentLinePosition = 3` |
| 手动模式自动退出 | **5 秒** | `:87` |
| 时间胶囊淡入淡出 | 300ms | `:60-68` |
| 时间胶囊点击 | `PlayerService().seek(selectedLyric.startTime)` | `:104-111` |

**时间胶囊**是这个面板最值得抄的交互：手动滚动时在选中行旁浮出一个显示时间戳的小胶囊，
点它才 seek。避免了「滚到哪就跳到哪」的误操作。

### 3.3 拖拽步进（用移动端的，不用桌面的滚轮）

桌面卡拉OK面板用 `Listener` + `PointerScrollEvent`（`:126-146`）——鼠标滚轮，
Android 上没有意义。移动端流体云面板用累积 delta：

```dart
// mobile_player_fluid_cloud_lyric_panel.dart:91
void _onDragUpdate(d) => setState(() => _dragOffset += d.delta.dy);
// :96-104  松手后 600ms 回弹归位
_dragResetTimer = Timer(const Duration(milliseconds: 600), () {
  setState(() { _isDragging = false; _dragOffset = 0.0; });
});
```

**我们要做的合并**：拖拽位移用移动端的累积 delta（每 ~15 px 步进一行），
但触发的是卡拉OK面板那套「选中行 + 时间胶囊 + 5s 自动退出手动模式」的状态机。
上游没有任何一个面板同时具备这两者。

---

## 4. 直接复制的文件 + 必须带的修复

### 4.1 `models/lyric_line.dart` → `lib/data/model/lyric_line.dart`

88 行纯数据，`LyricWord` + `LyricLine` + `LyricLine.parseTime`。**原样复制**。

`parseTime` 已处理三种时间戳格式，其中一个坑上游处理对了，值得留意：
`[mm:ss:SS]` 两位数是「百分之一秒」，要 `*10` 转毫秒；三位数才是毫秒（`:60-68` 附近）。

### 4.2 `utils/lyric_parser.dart` → `lib/data/lyric/lyric_parser.dart`

357 行，5 个解析入口：`parseNeteaseYrcLyric` / `parseNeteaseLyric` /
`parseQQQrcLyric` / `parseQQLyric` / `parseKugouLyric`。

**必须带的 5 个修复：**

| # | 上游问题 | 位置 | 修复 |
|---|---------|------|------|
| 1 | `findCurrentLineIndex` 是 O(n) 线性扫描 | `:330` | 改二分。歌词行数 × 每帧调用 = 无谓开销 |
| 2 | 翻译按 `Duration` **精确相等**匹配 | `parseNeteaseLyric`/`parseQQLyric` 内 | 改为容差匹配（±50ms）。时间戳差 1ms 就丢翻译 |
| 3 | `[offset:]` 标签被忽略 | 全部解析函数 | 解析并应用到所有行的 `startTime` |
| 4 | YRC/QRC 逐字正则方向相反 | `:57` vs `:233` | 网易 `\((\d+),(\d+),\d+\)([^\(]+)`（时间在前），QQ `([^\(]+)\((\d+),(\d+),\d+\)`（文本在前）。移植时别抄错 |
| 5 | 无 `_heightCache` 清理 | 面板侧 `:68` | 见 §7 |

---

## 5. 移植前必须先建的 6 个抽象

CyreneMusic 的三套歌词模式（流体云 / 卡拉OK / 沉浸式）**零共享抽象**，
桌面与移动流体云面板是复制分叉（1541 行 vs 1569 行，改动要双向同步）。
我们在移植前先建这 6 个接口，把上游散落的逻辑收进来：

| 抽象 | 职责 | 替代上游的什么 |
|------|------|---------------|
| `LyricPalette` | 歌词配色（激活/非激活/翻译/填充色） | 散落在各面板的 `_textColor` 计算 + `themeColorNotifier` 直读 |
| `LyricProgress` | 单行进度：`double` + 当前词索引 | `_lineProgress` 与外推逻辑在两个面板各写一遍 |
| `LyricClock` | 唯一时间源，封装 500ms 上限外推 | 4 处重复的 `timeSinceSync` 判断（`:903`/`:916`/`:1371`/移动端同位置） |
| `KaraokeFill` | 填充渲染策略（ASCII 按字母 / CJK 按字 / 阈值） | `_KaraokeTextState` 内联的 `isAscii ? 0.001 : 0.005` |
| `LyricViewport` | 窗口化：可见行数、当前行位置、行高测量与缓存 | `_heightCache` + `_measureLyricItemHeight` + 卡拉OK的 `currentLinePosition` |
| `LyricFontStyle` | 单一字体服务 | 上游拆成 `LyricFontService` + `LyricStyleService` 两个单例，职责重叠 |

**关键约定**：`LyricClock` 每行只暴露**一个** `ValueNotifier<Duration>`。
上游流体云面板正是这么做的（每行一个共享 notifier，行内所有词监听同一个），
这是它比卡拉OK面板流畅的直接原因。别退化成每个词一个 notifier。

---

## 6. 播放器接口面（只抄接口，不抄实现）

`player_service.dart` 是 113KB / import 24 个内部服务的巨石，但**播放页 + 三个歌词面板 + MiniPlayer 只用到 13 个成员**（已穷举核对，含全部别名局部变量）：

```dart
abstract class PlayerFacade {
  // 状态读取
  Track?          get currentTrack;
  SongDetail?     get currentSong;
  String?         get currentCoverUrl;
  ImageProvider?  get currentCoverImageProvider;
  bool            get isPlaying;
  Duration        get position;

  // 高频状态（旁路 notifyListeners，避免每帧全局重建）
  ValueNotifier<Duration> get positionNotifier;
  ValueNotifier<Color>    get themeColorNotifier;

  // 动作
  Future<void> playTrack(Track track);
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);

  // 通用状态订阅
  void addListener(VoidCallback listener);
  void removeListener(VoidCallback listener);
}
```

**这 13 个成员就是 M1 播放层的最小契约。** D7 决策（Rust 播放 vs 平台播放）
不影响这个接口面，只影响它背后的实现。

`positionNotifier` 的存在理由要写进我们的代码注释：
监听播放进度**必须**用它，监听 `PlayerFacade` 本身会导致每帧全局重建。

---

## 7. 缺陷清单：不要带过来的东西

上游代码里的死代码、bug 和坏约定，逐条列出以免无意继承：

### 7.1 死代码 / 从未生效

| 项 | 位置 | 说明 |
|----|------|------|
| `elasticCurve` 未被使用 | `:524` | 定义了 `Cubic(0.34,1.56,0.64,1.0)` 但实际动画走 `Curves.linear`（`:617`/`:621`/`:625`）。**桌面端没有回弹过冲**。我们要真正用上它 |
| `_getScaleSync` 硬返回 1.0 | `:341` | 整个函数体计算完直接返回常量，缩放差异实际不存在。`_maxActiveScale` 也被从 1.1 改成 1.0（`:59`） |
| `visibleLineCount` 未使用 | `:40` | widget 参数传进来没人读 |
| `currentLyricIndex` 未使用 | `:38` | 同上，面板内部自己算 |
| `MeshGradientBackground` 从未实例化 | 背景相关文件 | 类定义完整，无一处 `new` |
| `player_lyrics_panel.dart` 无引用 | `player_components/` | 8805 字节孤儿文件 |
| 取色链路整段注释掉 | 背景相关 | 封面取色被注释，走了别的路径 |

### 7.2 真 bug

| 项 | 位置 | 说明 |
|----|------|------|
| 卡拉OK面板重绘驱动坏 | `player_karaoke_lyrics_panel.dart` | 无独立 Ticker，见 §2.1 |
| `_heightCache` 从不清理 | `:68` | 换歌、改字号、改字体都不失效，会用旧行高。我们的 `LyricViewport` 要挂在字体/字号/歌词变更上主动 invalidate |
| 翻译精确 `Duration` 相等匹配 | 解析层 | 差 1ms 丢翻译，见 §4.2 #2 |
| `findCurrentLineIndex` O(n) | `lyric_parser.dart:330` | 见 §4.2 #1 |
| `[offset:]` 被忽略 | 解析层 | 见 §4.2 #3 |
| `_ensureMinColors` 取模自身 | 背景配色 | `result[result.length % result.length]` 恒等于 `result[0]`，永远拿不到期望的索引 |
| `main_layout.dart` `_pages` getter | `layouts/main_layout.dart` | getter 里 new 全部页面，每次 build 重建所有页 |

### 7.3 坏约定

| 项 | 说明 |
|----|------|
| MiniPlayer 底部留白靠隐式约定 | 20+ 个页面各自硬编码 bottom padding 给 MiniPlayer 让位。我们改成 MiniPlayer 自己上报高度，或用 `MediaQuery.viewPadding` 式的 InheritedWidget 下发 |
| 三套 slider 实现 | 播放页/MiniPlayer/歌词面板各一套进度条，**没有一个做 preview-then-seek**（拖动时先本地预览、松手才 seek）。我们统一成一个组件并实现 preview-then-seek |
| 桌面/移动流体云面板复制分叉 | 1541 vs 1569 行，文件头注释明写「由桌面端复制而来」。我们只做一套，用 §5 的抽象隔离平台差异 |
| 文件名陷阱 | `mobile_player_fluid_cloud_lyric_panel.dart`（类 `MobilePlayerFluidCloudLyricsPanel`，全屏面板）vs `mobile_player_fluid_cloud_lyric.dart`（类 `MobilePlayerFluidCloudLyric`，内嵌，仅 `mobile_lyric_page.dart:289` 用）。仅差 `_panel` 与复数 `s`。我们的命名不许出现这种对 |
| 硬编码缓存密钥 | `download_service.dart` 的 `_encryptionKey = 'CyreneMusicCacheKey2025'`（与 `CacheService` 共用）。我们的缓存密钥走设备派生，不进仓库 |

---

## 8. Flowing 背景移植

来源：`services/dynamic_bg_processor.dart` + `player_components/player_fluid_cloud_background.dart`。

6 步流水线 + `_meshFloats` 6×6 网格 + `ui.Vertices` + `ImageShader` + `drawVertices`。
强度 1.5，饱和度用 Rec.709 矩阵，亮度用 Rec.601。

**移植时的三个注意点：**

1. **移动端 blur sigma 是 90/60**，桌面是 12/6，高一个数量级。CyreneMusic 正是在 Android
   上生产使用这套参数，算验证过，但仍是 `PLAN.md` §4 标注的「需早期实测」项。
2. **主线程有一次 `toByteData` GPU 回读**。这是明确的卡顿源，移植时改成异步或移到 isolate
   （`image` 包已在 `pubspec.yaml` 里，就是为纯 Dart isolate 解码准备的）。
3. miuix 有自己的 blur 模块（`MiuixLayerBackdrop` / `MiuixTextureBlur` / `MiuixHighlight`）。
   先评估能否用 miuix 的实现替掉手写 blur，成则省一大块。

---

## 9. 移植顺序

按依赖倒序，每步可独立验证：

```
1. lyric_line.dart          原样复制                       → 无依赖
2. lyric_parser.dart        复制 + §4 的 5 个修复           → 依赖 1
3. §5 的 6 个抽象            新写接口 + 最简实现             → 依赖 1,2
4. LyricClock               外推逻辑（500ms 上限）+ 单元测试  → 依赖 3
5. KaraokeFill              ShaderMask + 64px + 双阈值      → 依赖 3,4
6. 行动画                    累积半高 + 正弦扰动 + 启用回弹曲线 → 依赖 3,4
7. LyricViewport            8 行窗口 + index 3 + 主动 invalidate → 依赖 3
8. 手动模式状态机            拖拽步进 + 时间胶囊 + 5s 退出     → 依赖 7
9. Flowing 背景              §8，含 isolate 化改造            → 独立
```

**第 4 步的单元测试是这一整块唯一容易测的部分**，务必写：
给定 `position` 序列 + `lastUpdateTime`，断言外推结果与 500ms 截断行为。
这是上游 0 测试覆盖里最该补的一处。
