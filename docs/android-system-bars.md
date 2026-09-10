# Android 导航栏沉浸修复（2026-09-09）

## 已定位配置问题
- 共享样式原先开启 systemNavigationBarContrastEnforced，Android 10+ 可为透明导航栏添加对比度遮罩。是否为特定华为机型的唯一原因仍待真机验证。
- Android 明暗启动/正常主题缺少导航栏透明配置。
- SystemUiOverlayStyle.dark 的导航栏图标默认仍为亮色，需要根据页面背景显式指定。
- MV 页面原先使用默认 light 样式，现统一使用共享透明样式。

## 修复
Flutter 关闭导航栏对比度遮罩，导航栏及分隔线透明，显式适配明暗图标；Android LaunchTheme/NormalTheme 同步透明及对比度属性。沿用已有 edgeToEdge 和恢复前台逻辑，保留内容安全区及 MV 全屏逻辑。此项属于平台窗口与 UI 配置，无需 Rust 业务逻辑。

## 验证
共享样式明暗主题及恢复前台测试通过。真机需覆盖：华为 EMUI/HarmonyOS Android 兼容环境及原生 Android；手势/三键导航；冷启动、首页、设置、播放器、MV 全屏退出、键盘收起、后台恢复和明暗切换。检查底色延伸到手势区域、图标可读、底部按钮不被遮挡。当前未确认华为真机结果，不宣称所有 ROM 已验证。

## 资料
- https://api.flutter.dev/flutter/services/SystemUiOverlayStyle/systemNavigationBarContrastEnforced.html
- https://developer.android.com/develop/ui/views/layout/edge-to-edge-manually
