# Android 桌面逐字歌词

## 使用

- 设置 → 桌面歌词 → 桌面逐字歌词；首次跳转系统悬浮窗权限，允许后返回自动开启。
- 通知栏左侧歌词按钮也可开关。
- 点击歌词展开工具栏；拖动歌词移动窗口；8 秒无操作收起工具栏。
- 工具栏支持播放/暂停、上一首/下一首、字号、底色透明度、最大宽度（25%–100%）、5 种高亮颜色、翻译和罗马音。收起时窗口按歌词内容自适应宽度，展开时为控件保留足够宽度。收起时保留白色底色，调节面板仍为深色。
- 锁定后触摸穿透；从设置页解除锁定或重置位置。重启默认解锁，避免锁定窗口丢失操作入口。
- 设置页提供暂停隐藏、恢复样式。全部设置项收纳在同一 MiuixCard 内。

## 实现边界

- `DesktopLyricService` 由主音频引擎持有；不依赖播放器页面生命周期。每 200ms 发播放快照，关闭后停止定时器，熄屏停止快照发送。
- `DesktopLyricsPlugin` 只管理 Android overlay、权限、窗口坐标/边界和消息转发。使用 application context，不持有 Activity；随主引擎释放。
- 独立 Flutter render-only engine 执行 `desktopLyricsMain`，禁用插件自动注册，无第二个播放器、数据库或 JS 运行时。
- 歌词通过现有 Rust `getLyric` 的 `parsedLines` 传输；解密、解析、Baka 修复和声部元数据继续由 Rust 管线负责。没有新增 Dart/JS 解析器。
- 选行复用 `baka_lyric_timeline`；新增 Rust `baka_desktop_lyric_clock`，按速度外推、按时长裁剪，断流最多外推 600ms，暂停/缓冲冻结，seek 快照立即覆盖。
- 渲染复用 `KaraokeText`，保留原字级/ruby 时间，不把整句伪装成逐字。并行显示所有活跃主唱/对唱/BG 行；按用户反馈，桌面窗口中所有声部和附属文本统一居中。普通 LRC 保持行级显示。底字、高亮和字形遮罩均按容器完整宽度排版，避免仅设置 `TextAlign.center` 却仍按文本自身宽度绘制而偏左。
- 设置以 `desktopLyrics.v1` JSON 由主引擎串行持久化；窗口横向位置保存为可移动范围内的相对锚点，右侧停靠在换行、展开/收起面板、旋转时仍保持右侧。兼容旧版位置存档；不把过宽工具栏的边界约束永久写回歌词位置。
- Android 12+ 锁定窗口 alpha 设为 .8，兼容不受信悬浮窗触摸穿透限制。调节窗口不抢焦点；超长内容可以滚动，最大窗口高度为屏幕 75%。

## 参考

- MusicFree：`android/app/src/main/java/fun/xwj/musicfree/lyricUtil/LyricView.kt`，参考点击控制条、拖动、颜色预设和锁定交互，未复制实现。
- BakaMusic：`src/renderer-lrc/pages/index.tsx`，参考声部分侧、翻译/罗马音和独立歌词窗口。
- Flutter embedding：[FlutterEngine](https://api.flutter.dev/javadoc/io/flutter/embedding/engine/FlutterEngine.html)、[FlutterView](https://api.flutter.dev/javadoc/io/flutter/embedding/android/FlutterView.html)。
- Android：[overlay 窗口](https://developer.android.com/reference/android/view/WindowManager.LayoutParams)、[悬浮窗权限](https://developer.android.com/reference/android/provider/Settings)。

## 验证与剩余差异

自动化覆盖设置边界/序列化、歌词声部与逐字信息跨引擎传输、Rust 时钟暂停/seek/倍速/断流/时长边界、三声部窄屏布局、点击调节/锁定和通知栏入口。

初版验证：9 个相关 Flutter 测试文件共 40 项通过；Rust 桌面时钟单测通过；两个 Android ABI 的 Rust 库已重新构建。`cargo fmt --all -- --check` 仍报告仓库原有其他代码格式差异，仅修整新增的 Rust 代码，未批量格式化无关文件。

右移/居中修复验证：`flutter analyze` 无问题；11 个 Flutter 测试文件共 57 项通过，覆盖全宽字形/高亮遮罩居中、长短歌词切换自适应宽度、面板展开收起及既有歌词渲染。`scripts/test-desktop-lyric-geometry.ps1` 对实际编译的 Kotlin 窗口几何执行 11 项 JVM 断言，覆盖右侧拖动、面板展开/收起锚点保持、旋转及全宽边界。运行该脚本前先构建 Android APK。

真机验收清单（本轮无 adb 设备，尚待执行）：

1. 首次授予、拒绝和撤销权限；开关/关闭后再次打开；杀进程重启恢复。
2. 回桌面/进入其他应用持续逐字高亮；暂停/缓冲不前进；seek、切歌无旧歌词回写。
3. 拖动无跳动，横竖屏旋转后位置可见；调节字号/宽度，长行及多声部无裁剪。
4. 锁定后下层应用触摸正常，设置页解锁/重置可恢复；Android 12+ 与 HyperOS 权限差异。
5. 熄屏/亮屏、后台电池限制、通知栏开关、连续进出工具栏；无孤儿窗口和残留引擎。

当前是 **Android 手机桌面悬浮窗**。仓库未配置 Windows/macOS/Linux runner，本轮未实现电脑桌面窗口。与 BakaMusic 桌面端尚未完全对齐：全屏游戏自动让位、自由拖边缩放、罗马音逐字渲染等仍待后续；罗马音目前按行显示。既有 `KaraokeText` 的字形布局/绘制仍属 Flutter 渲染层，未声称完成整个应用的 Rust 原生迁移。

改动 Rust 后使用 `scripts/build-plugin-android.ps1` 更新两个 Android ABI；Flutter APK 构建本身不自动更新 `.so`。
