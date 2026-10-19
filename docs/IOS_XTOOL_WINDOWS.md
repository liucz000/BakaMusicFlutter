# Windows / WSL xtool 开发环境

## 当前用途

本机通过 WSL Ubuntu 使用官方 xtool Linux 发行包。源码参考位于
`D:\Github\xtool`，安装版本为 **1.22.2**；源码快照为
`1.22.2-5-g8c46156`，不将二者视为同一版本。

xtool 的 `dev build` 面向 SwiftPM 工程。当前 BakaMusic 的 Flutter Runner、
CocoaPods 插件、Dart AOT 和 Rust XCFramework 构建仍采用
[现有 Apple 构建流程](IOS_BUILD.md)。安装 xtool 并不能直接在 Windows
执行现有 `flutter build ios`；本机 Flutter SDK 的
`packages/flutter_tools/lib/src/commands/build_ios.dart` 仍限制 macOS 主机。

可验证的接入方向是：现有 macOS 构建流程产生 IPA，再通过 WSL xtool
进行 Apple 身份认证、签名与设备安装。此流程尚未取得实际 IPA/设备验证。
若将完整 Flutter 工程改造成可用 xtool 的跨平台构建，仍需单独实现和验证
Flutter AOT、插件、资源、原生桥接、Rust 链接及打包，不能用一个 SwiftPM
示例代替本应用的构建成功。

## 安装位置与启动

WSL 发行版名称为 `Ubuntu`，用户为 `zako`。2026-10-19 已通过官方
`do-release-upgrade` 从 Ubuntu 25.04 升级到 **26.04.1 LTS**，并安装
Microsoft 官方签名的 WSL **2.7.13.0** MSI。重启后运行内核为
**6.18.33.2-microsoft-standard-WSL2**。升级后 APT full-upgrade 为零待升级，
`dpkg --audit`、`apt-get check`、Snap 刷新和 systemd 失败服务检查通过。

```powershell
wsl -d Ubuntu
```

在 WSL 中：

```bash
xtool --version
swift --version
xtool sdk status
xtool auth status
```

- xtool 入口：`~/.local/bin/xtool`。
- 解包目录：`~/.local/share/xtool/squashfs-root`。
- 官方 AppImage：`~/.local/share/xtool/downloads/xtool-1.22.2.AppImage`。
- 该下载文件 SHA256：`e3176cdf861f58b7f135c755c7bfaec92d0568ef826027b4e5e3d82b3219ddfe`，为本机记录值，不冒充上游校验清单。
- Swift 使用 Ubuntu 26.04 专用的官方工具链。升级前 Ubuntu 24.04 版
  Swift 6.4.0 的 SwiftPM 依赖 `libxml2.so.2`，无法直接使用 Ubuntu 26.04
  的 `libxml2.so.16`；因此改用 Swift 6.4.1 的 Ubuntu 26.04 发行包。
  已验证签名、设为全局默认并移除本次安装的旧 6.4.0 工具链。
  未通过更名或伪造动态库符号链接混用 ABI。按 Swiftly 的依赖提示补装了
  Ubuntu 仓库中的 `binutils-gold`。
- shell 环境：`~/.local/share/swiftly/env.sh`，已加入 `~/.profile`。
- Windows USB 转发：usbipd-win 5.3.0；WSL 安装 usbmuxd 与 libimobiledevice-utils。

## 尚需 Apple SDK 和登录

2026-10-19 实测 Apple 官方 Xcode 下载地址跳转到
`https://developer.apple.com/unauthorized/`，未取得 XIP，也未安装 Darwin SDK。
需在浏览器登录 Apple Developer 下载官方 Xcode 27 的 XIP，再在 WSL 执行：

```bash
# 将实际下载路径替换到下面的参数中。
xtool sdk install /mnt/d/Downloads/Xcode_27.xip
swift sdk list
xtool sdk status
xtool auth login
```

Apple ID、密码、API Key 和双重认证只在本机交互流程输入，不写入仓库、
命令行示例或状态文档。个人免费账户的签名有效期、能力限制和续签仍需验证，
见 [自签名说明](IOS_SELF_SIGNING.md)。xtool 登录不等于浏览器已取得 Xcode 下载会话。

## 设备与示例验证

连接 iPhone/iPad 后，在 Windows 管理员终端查询并绑定实际 BUSID：

```powershell
usbipd list
usbipd bind --busid <BUSID>
usbipd attach --wsl --busid <BUSID>
```

设备解锁、信任电脑并启用适用的开发者模式后，在 WSL 检查：

```bash
sudo usbmuxd  # 仅在服务尚未运行时启动
xtool devices
xtool install /mnt/d/path/to/BakaMusic.ipa
```

不要对未识别的 USB 设备执行绑定。实际签名、安装、启动、音频播放和续签
均须独立记录设备证据。

本机独立验证目录为 `~/Developer/xtool`：`HostSmoke` 验证 Linux Swift
编译运行，`XtoolSmoke` 由 `xtool new XtoolSmoke --skip-setup` 生成。
后者需要 Darwin SDK 才能构建 iOS 应用，不属于 BakaMusic 成品。
系统和内核升级后，使用 Swift 6.4.1 执行 `swift package clean`、`swift run`
已重新编译成功并输出 `Hello, world!`，`swift package dump-package` 通过。
默认 zsh 和 bash 登录 shell 均可找到工具链。以上不作为 iOS 编译证据。

## 上游依据

- [xtool Linux / Windows 安装说明](https://xtool.sh/documentation/xtooldocs/installation-linux)
- [xtool 1.22.2 发行版](https://github.com/xtool-org/xtool/releases/tag/1.22.2)
- [Apple Xcode 官方下载](https://developer.apple.com/download/all/?q=Xcode)
- [微软 WSL USB 连接说明](https://learn.microsoft.com/windows/wsl/connect-usb)

实际安装和验证状态持续记录在 [IOS_STATUS.md](IOS_STATUS.md)。
