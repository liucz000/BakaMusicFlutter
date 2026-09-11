# iOS 工程接入与构建状态

## 当前边界

本页记录 **M1 工程骨架**，不是可运行 IPA 的发布指南。`ios/` 由 Flutter
3.47.2（`d3b14c8769`）生成：单个 Runner、测试 target、Swift SceneDelegate、
自动插件注册；应用标识基值 `cc.baka.music`，显示名 BakaMusic，版本来自 pubspec。
未设置开发团队、证书或 profile。RunnerTests 是测试 target，不随 App 打包为扩展。

部署目标使用当前 Flutter 模板的 iOS **15.0**，最终支持范围仍待 Xcode、全部插件、
Rust Apple target 和设备验证。保留 iPhone/iPad 布局配置不等于 iPad 已验收。

**关键缺口：Rust `.a`/XCFramework 尚未接入 Runner。** Dart 使用进程符号查找，
仅生成此工程后直接启动业务入口预计会出现 FFI 缺符号。当前没有 Apple 编译、
Swift 测试、模拟器或真机通过记录，也没有 IPA；详见 [持续状态](IOS_STATUS.md)。

## 工程配置

- 保留 Flutter 3.47.2 默认 Swift Package Manager 集成。
- `Podfile` 与 xcconfig 保留 Flutter 官方 CocoaPods fallback 接法，供暂未支持
  SPM 的插件使用；不手工重复注册插件。Mac 首次解析后需审查并提交实际产生的
  Podfile.lock/Package.resolved，记录 Xcode、SDK、CocoaPods 版本；本轮没有伪造锁文件。
- `UIBackgroundModes` 仅声明 `audio`。这只是系统配置；会话、中断、媒体控制、
  锁屏代理及自动换曲仍属 M2 验证范围。
- 不添加全局 ATS 放开、不暴露 Documents、不预先请求麦克风/相册/通讯录权限。
  loopback HTTP 与 LAN/WebDAV 策略留在网络专项实测后配置。
- 复用 `assets/branding/logo.png` 生成各尺寸图标和启动图；AppIcon 使用无 alpha
  RGB PNG。重新生成：`dart run scripts/generate_ios_branding.dart`。
- `Generated.xcconfig`、插件注册产物、Pods、SPM 临时目录及本机签名信息不进仓库。
  Android 文件保持原样；`.metadata` 仅新增 iOS 生成版本记录。

## 当前可执行的主机检查

```powershell
flutter pub get --enforce-lockfile
python -m unittest discover -s scripts -p test_ios_shell.py -v
flutter analyze --no-pub
```

Python 检查 XML/plist、标识与部署目标、后台配置、插件注册声明及图标尺寸/颜色类型；
它不是 Xcode 项目语义解析、链接检查或设备证明。`RunnerTests.swift` 中的配置断言
留待 Apple 集成后在 Xcode 执行。

## Mac 下一步接入顺序

1. 记录 `flutter --version`、`rustc -V`、`xcodebuild -version`、
   `xcrun --sdk iphoneos --show-sdk-version`、`pod --version`；验证固定依赖获取。
2. 用当前锁定 Rust 构建 `aarch64-apple-ios` 与 `aarch64-apple-ios-sim`，
   检查 QuickJS C bindings/SDK 与依赖兼容性；生产保持 renderer feature 关闭。
3. 实现静态 XCFramework 与薄插件/pod 集成，针对 Dart 查找的全部活动 ABI 保留符号；
   用 `nm` 检查 Release 链接结果，避免 dead stripping。此步骤尚待实施。
4. 生成并验证 Flutter/SPM/CocoaPods 构建产物，先模拟器 FFI/插件探针，再构建
   `flutter build ios --release --no-codesign`。这是集成后的验收步骤，非当前成功记录。
5. 在本机 Xcode 选择个人 Team 与账户可用的 Bundle ID，验证 Release 脱离调试启动。
   私钥、账户及 profile 留在本机；不要把个人标识提交进工程。
6. 记录系统音频/锁屏验证，再推进未签名 IPA 打包和真实免费账户续签观察。
   免费签名周期、覆盖安装与更换身份的数据限制继续按工作计划跟踪。

完整范围与门槛见 [iOS 工作计划](IOS_WORK_PLAN.md)。
