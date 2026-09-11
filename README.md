> 插件体系更新：应用不再内置音源。请从 **设置 → 插件管理** 导入普通插件与 LX 音源。
> 插件持久化、LX 适配、12 档音质、构建方法与兼容边界见 [插件移植说明](docs/PLUGIN_PORT.md)。

# baka_music

跨平台音乐播放器，界面使用 Flutter，歌词、插件宿主、代理与关键解析逻辑使用 Rust。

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
