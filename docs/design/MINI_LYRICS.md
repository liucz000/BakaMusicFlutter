# 封面页迷你歌词

2026-10-16：竖屏沉浸封面与横屏封面下方共用 `MiniLyricPreview`。本地和在线使用同一实现。

## 横屏封面下方布局（2026-10-17）

- 采用参考图封面下方的落点，不复制其中的作词署名内容。迷你歌词放在左侧封面下方，默认左对齐；宽度与封面实际绘制宽度一致，而不是铺满整个左侧窗格。屏幕高度受限或系统字号放大时，封面与歌词一起收窄并保持对齐。
- 封面到歌词触控区域留 4 dp，预览保留上下 8 dp 内边距与至少 48 dp 的点按区域；歌词组在窗口内居中，不将两行预留高度插入组内。无歌词时不预留间隔。
- 保留用户显式选择的居中/右对齐和对唱右对齐规则；译文、罗马音开关与固定高度策略不变。横屏主歌词仍为单行，不新增卡片或箭头，点击进入完整歌词，切句沿用 360ms 同步向上过渡。竖屏布局和右侧四组播放控件不变。

本次验证：8 个测试文件共 164 项通过（迷你歌词、真实播放页、自适应布局、在线/工作区队列，以及三个导航过渡回归）；四个修改的 Dart 文件静态分析无问题。额外使用真实字体、图标和封面运行 10 项渲染复验，检查 568×320 至 1600×800、带安全区的 1.0/1.6 倍字号，以及在线/本地、横屏/竖屏切句和点击。截图位于忽略目录 `artifacts/mini-lyrics/placement-rendered/`，属于主机渲染证据，不代表真机验证。

## 动效与排版

- 2026-10-17 间距修正：固定高度只属于整个切句窗口，不再让竖屏原文独占固定两行槽。罗马音、实际排版的原文和翻译以 4 dp 间距组成居中紧凑组；原文仍可换成两行，长短句切换不移动下方控件。预留行高向上取整，避免字体像素舍入造成溢出。横屏保持单行正文。
- 此次修正主机验证：`D:\flutter` 下迷你歌词、真实播放页、自适应布局及三个导航过渡测试文件合计 137 项通过，四个修改的 Dart 文件静态分析通过。新增间距断言覆盖普通/逐字原文、单/双行和 1.0/1.6 倍字号；不作为真机证据。

- 当前句向上移出并淡出，下一句从下方接入；进出统一 360ms，沿用 Rust 的 ease-out 曲线，按整个歌词窗口高度同步滚动，避免短距离叠字和旧句提前消失。仅在切句期间调度动画，不增加歌词时钟或每字 notifier。
- 以 Rust 主唱分组选择当前句，以歌词对象识别句子；重复歌词也会切换。连续切句或跳进度时从已经绘制的位置和透明度继续，直接呈现目标句。更换歌词文档不保留上一首的句子。
- 歌词窗口按文档是否包含翻译、音译以及当前显示选项预留高度。缺少副行的句子保留空间，长短句交替不移动歌曲信息、进度条和控制按钮。
- 竖屏正文最多两行，横屏正文最多一行，翻译和音译各最多一行；去除右侧箭头及其占位，歌词使用完整宽度。过长内容省略，点按整个预览区仍进入完整歌词。保留逐字高亮、逐字音译、对唱对齐与用户显示偏好。
- 横屏去掉原先 32dp 的固定裁切，使用至少 48dp 的点按区域，并按窗口宽度调整两栏间距。竖屏将歌曲信息、歌词和播放控制分组；短屏或大字体时信息可以滚动，播放控制固定在下方。
- 系统减少动画或关闭子树 ticker 时直接显示当前句，重新显示不补播历史切句。退出的句子只参与绘制，不重复进入无障碍语义树。

## 实现边界

- Flutter 负责文字排版、裁切、透明度与位移合成。`FlutterLyricText.maxLines` 仅约束预览排版；默认 `null`，完整歌词继续按原有规则换行。
- 句子时序、原有解密解析、主唱/伴唱规则和运动曲线继续复用 Rust，不增加 JS 或启用归档的原生纹理渲染器。
- 封面与歌词分页、播放会话和队列行为保持原有协议。本次没有把预览加到原本不含迷你歌词的经典竖屏封面。

## 本轮优化验证（2026-10-16）

- 同一组 13 个测试文件共 163 项通过，覆盖无箭头和全宽排版、进出句同步位移且不叠字、连续切句中断、倒退跳句、重复文本、换曲清除、减少动画和隐藏恢复。
- 三个修改的 Dart 文件静态分析通过。额外使用微软雅黑、Material 图标和已有海岸照片运行 4 项真实播放器渲染测试，覆盖本地/在线与横屏/竖屏；检查 0/48/96/144/240/360/384ms 帧，控制区位置保持不变。
- 新渲染输出位于忽略目录 artifacts/mini-lyrics/scroll-refined/。保留整个预览的点击与无障碍按钮语义，不增加常驻 ticker；这些是主机结果，不是 Android/iOS 真机流畅度证明。

## 初版验证

Windows 使用共享 `D:\flutter`（Flutter 3.47.7 / Dart 3.13.5），本次结果：

- 13 个测试文件共 160 项通过：`mini_lyric_preview_test.dart`、`player_landscape_test.dart`、`ui_layout_test.dart`、`lyric_pager_regression_test.dart`、`immersive_lyrics_test.dart`、`flutter_lyric_rendering_test.dart`、`lyric_paint_animation_test.dart`、`lyric_display_settings_test.dart`、`lyric_secondary_ink_test.dart`、`lyric_live_mask_test.dart`，以及三个导航过渡测试 `app_page_transitions_test.dart`、`secondary_navigation_test.dart`、`adaptive_detail_workspace_transition_test.dart`。命令为 `flutter test --no-pub <上述文件，带 test/ 前缀> --reporter expanded`。
- 检查第一帧和中间帧、连续切句、倒退跳句、重复文字、更换文档、减少动画、隐藏恢复、副行缺失、长歌词与大字体。真实 `PlayerPage` 覆盖在线/本地、竖屏/横屏的时钟驱动切句、进度条位置不变及点按进入完整歌词。
- 修改的五个 Dart 实现文件及两个测试文件运行 `flutter analyze --no-pub`，无问题。`verify-change` / `verify-quality` 脚本不识别 Dart，不以其零扫描结果作为代码质量证据；实际依据为 Dart 分析、Flutter 测试及差异审查。
- 使用微软雅黑、Material 图标和已有海岸照片额外运行 12 项渲染复验，全部通过。人工检查 390×844、844×390 的 0/48/96/144/240/360ms 切句帧，以及 320×480、568×320 和两倍字号的布局。输出位于忽略目录 `artifacts/mini-lyrics/rendered/`；歌词为测试数据。截图前等待真实图片解码和帧投递，避免将未加载的封面当成最终画面。

渲染复验参数：

```powershell
D:\flutter\bin\flutter.bat test --no-pub test/player_landscape_test.dart `
  --name 'mini lyric handoff|immersive cover keeps controls|real player primary controls' `
  --dart-define=player.qaDirectory=artifacts/mini-lyrics/rendered `
  --dart-define=player.qaFont=C:/Windows/Fonts/msyh.ttc `
  --dart-define=player.qaIcons=D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf `
  --dart-define=player.qaArtwork=file:///D:/Github/Music/BakaMusicFlutter/docs/design/immersive-player/cover.jpg `
  --reporter expanded
```

上述字体、SDK 与图片位置是本次主机复验参数，其他机器应替换为自己的路径。

当前未连接 Android 设备。本次主机测试与渲染图片不作为 Android/iOS 真机帧率、手势或系统行为的证据。
