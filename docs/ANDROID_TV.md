# Android TV 遥控器支持

## 2026-10-22：基础输入修复

本次解决共享音乐浏览入口在无触摸设备上无法可靠进入焦点、确认导航及辨认焦点的问题；不另建 TV 工作区，也不改变本地/在线启动策略、队列或原文件播放策略。不据此关闭本地音乐 P0 的设备验收项。

### 实现

- 根 `BakaApp` 的 `RemoteNavigation` 包含本地、在线、二级路由和弹窗。沿用 Flutter 的方向遍历、控件局部 Actions 和自动滚动；仅在焦点停留于作用域时，由首个方向键进入该作用域的首个可遍历控件。
- 全局键盘监听只决定焦点框是否显示，不消费按键。起始焦点由 `DirectionalFocusAction` 处理，避免同一个方向键同时触发全局处理和 Flutter 默认遍历而跳过首项。
- 焦点框使用当前焦点 RenderBox 的变换，绘制白色衬边与主题主色边框；方向键/确认键后显示，触摸后隐藏，滚动及焦点变化会重绘。不增加主题实色遮罩，不改变路由过渡。
- Flutter 3.47.7 默认已将 Select/gamepad A 映射至 `ActivateIntent`，Miuix 控件已有相应 Action，未重复包装所有设置行。自定义玻璃导航补充 Select、gamepad A、数字键盘 Enter，确认键长按重复事件不重复切页；折叠导航中的隐藏目的地不参与焦点遍历。
- 悬浮播放器使用共享 `MiuixPressable` 提供焦点及确认操作，保留原拖动手势、位置持久化和触摸点击。
- Android Manifest 增加非必需 Leanback、非必需触屏和 `LEANBACK_LAUNCHER`，提供矢量音乐图标横幅，保留手机 Launcher。
- Back 继续走 Android/Flutter 原有路由及 `maybePop` 委托，不将其全局绑定成强制 pop。媒体键继续由已有 audio_service 媒体会话负责。

### 主机验证

环境：Windows，`D:\flutter`，Flutter 3.47.7 / Dart 3.13.5。

```powershell
D:/flutter/bin/flutter.bat analyze --no-pub lib/ui/remote_navigation.dart lib/ui/app.dart lib/widgets/glass_dock.dart lib/widgets/floating_player.dart test/remote_navigation_test.dart
D:/flutter/bin/flutter.bat test --no-pub test/remote_navigation_test.dart test/floating_player_test.dart test/local_workspace_shell_test.dart test/workspace_shell_test.dart test/queue_panel_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart
cd android
./gradlew.bat :app:processDebugResources --console=plain
```

- 静态检查无问题；Manifest/Android 资源编译通过。
- 新增 10 个 widget 测试：冷启动方向键进入、设置与按钮确认、深浅主题导航确认及长按防重入、折叠导航排除隐藏项、横屏真实本地 Shell 切页与返回、悬浮播放器遥控与触摸、60 项懒列表连续导航、文本光标编辑、弹窗焦点进入/恢复，以及焦点框绘制/触摸隐藏。
- 同时执行原有导航过渡、嵌套 WorkspaceShell、队列弹窗焦点和悬浮播放器拖动测试。测试结果及 APK 构建结果见下方交付记录。

### 设备验收仍待完成

当前未连接 TV，未在电视或 TV 模拟器运行此版本；手机连接不作为 TV 证据。不宣称已完成全面 TV 适配。

1. 在 Android TV / Google TV 上安装测试 APK，确认 TV 桌面可见并能冷启动。
2. 不使用鼠标：本地首页 → 音乐 → 歌曲/专辑/歌单详情 → 播放 → 播放器/队列 → 返回；启用在线后重复共享导航和设置路径。
3. 验证多行网格、长歌单边缘滚动、对话框/下拉菜单、返回后的焦点位置、长按方向键及遥控器厂商的确认键映射。
4. 验证系统目录授权/软键盘、播放/暂停及上下曲媒体键、恢复与后台播放；主机 widget 测试不能证明系统界面或媒体会话的设备行为。
5. 对仍需滑动/拖拽的歌词分页、滑块和排序等入口逐项验收；本次没有声称它们均已具备遥控器等价操作。
6. TV 商店发布前补齐含应用名称的正式横幅、多语言资产，以及大屏可读性/安全边距的设备视觉验收。现有横幅是启动入口资产，不是商店认证证明。

调试设备可使用 `adb shell input keyevent 19` / `20` / `21` / `22`（上下左右）、`23`（确认）、`4`（返回）；这是注入按键，不替代实体遥控器验收。

### 依据

- [Flutter 焦点系统](https://docs.flutter.dev/ui/interactivity/focus)
- [Flutter Actions 与 Shortcuts](https://docs.flutter.dev/ui/interactivity/actions-and-shortcuts)
- [Android TV 应用声明](https://developer.android.com/training/tv/get-started/create)
- Select 默认映射与 Miuix Action 以本机实际 SDK 及锁定的 Miuix `3c6f64d7f49753ce58d16ea6f9149459962fe916` 源码核对，而非仅依据在线文档推断。

### 本次交付记录

- 上述 8 个测试文件合并执行：**100 项全部通过**。包含方向键、确认键输入的测试是主机 widget 验证，不是电视实机证明。
- `flutter analyze --no-pub`（上述 5 个变更 Dart 文件）无问题；`git diff --check` 通过。
- `:app:processDebugResources` 成功；`D:/flutter/bin/flutter.bat build apk --debug --no-pub` 成功，产物为 `build/app/outputs/flutter-apk/app-debug.apk`。这是调试包，不是正式发布包；未安装到当前连接的手机或任何 TV。
- 本提交只包含 TV 输入、共享控件、Manifest/启动横幅和对应测试文档，不包含已有的 iOS 状态暂存或其他未跟踪文档。
