> 插件体系更新：应用不再内置音源。请从 **设置 → 插件管理** 导入普通插件与 LX 音源。
> 插件持久化、LX 适配、12 档音质、构建方法与兼容边界见 [插件移植说明](docs/PLUGIN_PORT.md)。

# baka_music

跨平台音乐播放器，界面使用 Flutter，歌词、插件宿主、代理与关键解析逻辑使用 Rust。

## 点歌与播放队列

音质偏好行显示 `Master` 等短名称，展开 Miuix 选择面板后显示完整音质名称；说明简化为「不可用时自动降级」。

在「设置 → 播放」中，音质偏好下方的「点击歌曲时」使用 Miuix 选择面板：

- **播放整个列表**（默认）：点击歌曲后，用所在列表替换播放队列。
- **仅加入并播放该歌曲**：保留已有队列，仅追加并播放点击的歌曲；歌曲已在队列时直接播放，不重复加入。

设置行外显「整个列表／仅此歌曲」，说明随选择显示「替换当前播放队列／保留队列，加入并播放」，选择面板保留完整选项名称。

设置会持久保存，对搜索、音乐库和歌单中的歌曲点击生效；「全部播放」和随机播放整个列表的按钮保持原有行为。

## 自定义主题壁纸

在「设置 → 外观 → 自定义主题壁纸」选择本地 JPG、PNG 或 WebP 图片，支持预览、模糊、主题遮罩、居中裁剪/完整显示，以及关闭和移除。

壁纸统一用于首页、搜索、音乐库和设置；播放/歌词、详情页、弹窗保持原有背景与可读性。图片由 Rust 处理并保存为应用内副本，移动原图后仍可使用，设置在重启后保留。范围、存储与验证说明见 [主题壁纸](docs/THEME_WALLPAPER.md)。

## Android 正式版构建

正式版已启用 R8 代码优化/混淆、资源裁剪、Dart AOT 混淆、图标树摇、Rust LTO、
ABI 拆包、独立调试符号与 SHA-256 清单。推荐通过统一脚本构建：

```powershell
Copy-Item android/key.properties.example android/key.properties
# 填写 android/key.properties 后：
pwsh ./scripts/build-release.ps1
```

完整的签名、CI 环境变量、产物目录和符号归档说明见
[Android 正式版构建指南](docs/ANDROID_RELEASE_BUILD.md)。

## iOS 开发计划

iOS 端以免费 Apple 账户自签安装为首发路线，完整的功能差距、架构、
安装续签、后台播放/下载、备份迁移与分阶段验收见
[iOS 工作计划](docs/IOS_WORK_PLAN.md)。实际进度、验证结果与下一步见
[iOS 开发状态](docs/IOS_STATUS.md)，随每次 iOS 开发同步更新。

## 开发入门

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
