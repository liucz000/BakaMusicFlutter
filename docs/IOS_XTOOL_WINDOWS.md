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

现有 macOS 构建流程已产出实际 BakaMusic Release IPA，保存在
`build/ios-unsigned/`，通过编译、链接、打包及本机完整性检查，详见
[iOS 状态](IOS_STATUS.md)。WSL xtool 的 Apple 身份认证、签名与设备安装仍待验证；
本次按用户要求交付未签名 IPA，由用户自行签名安装。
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

## 已安装 Darwin SDK 与 Apple 登录

2026-10-19 已使用用户提供的第三方 DMG 安装精简 SDK，无须 Apple 登录。
输入为 `D:\Downloads\Xcode_27.1\Xcode_27.1.dmg`，实际版本 Xcode 27.1
（27A9275），含 iPhoneOS / iPhoneSimulator 27.1 和 MacOSX 27.0 SDK。
安装路径为 `/home/zako/.swiftpm/swift-sdks/darwin.artifactbundle`，占约 3.4 GB；
状态为 slim / `epoch=3,darwinTools=1.1.0,oam=1.3.0`。

```bash
xtool sdk status
swift sdk list
xtool auth status
```

目前前两项分别显示已安装与 darwin，Apple 身份状态仍为 Logged out。
编译未签名示例无需身份登录；申请设备签名证书、描述文件和部署时另行处理。

DMG SHA256 为
`5458d22b559b8c2e0e05658b842bc03267b60ff43e3946ceef1527a3f5d8f79a`，
与随附第三方清单一致。使用 Ubuntu 7zip 26.00 在 D 盘 ext4 暂存镜像提取，
检查后恢复 459 个内部符号链接；依据 CodeResources 与文件哈希恢复 5,569 个
被镜像改名的 macOS 手册文件及一处等价链接拼写，再安装精简 SDK。
59,856 个 SDK/工具链文件哈希、8,589 个链接记录复核全部匹配。
这不构成完整 Apple 签名/信任链验证：rcodesign 0.29.0 自述 verify 不完整，
其签名信息命令也无法解析本包的 DER 数据。未执行归档中的 macOS 程序。
安装、资源校验和构建记录保存在 `D:\Tools\Xcode`。
临时 16 GB ext4 提取镜像已在验证后卸载并删除；已安装 SDK 无须该镜像。

Apple ID、密码、API Key 和双重认证只在本机交互流程输入，不写入仓库、
命令行示例或状态文档。个人免费账户的签名有效期、能力限制和续签仍需验证，
见 [自签名说明](IOS_SELF_SIGNING.md)。xtool 登录不等于浏览器已取得 Xcode 下载会话。

## 无法登录 Apple 时的替代渠道（2026-10-19）

以下保留此前调查结果；本次已从用户提供的 SYSIN DMG 完成安装，见上一节。

| 渠道 | 已确认内容 | 使用边界 |
| --- | --- | --- |
| [SYSIN Xcode 发布页](https://sysin.org/blog/apple-xcode-27/) | 提供 Xcode 27.1 DMG；[百度网盘](https://pan.baidu.com/s/1oL18YPqtjvHapQTdqsHRxQ?pwd=k3x3)，提取码 `k3x3` | 用户提供的本地文件已安装，实际 3,110,340,012 字节；清单哈希匹配，完整 Apple 签名仍未验证。可能需要百度账号/客户端；这是第三方来源。 |
| [GitHub macOS runner 软件清单](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) | 镜像预装 Xcode，可直接用于未签名构建，无须用户登录 Apple | 本仓库已有 `.github/workflows/ios-unsigned.yml`，使用 macOS 15 / Xcode 26.3；本轮未运行。下载或导出本机 SDK 是额外步骤，尚未验证。 |
| [xybp888/iOS-SDKs](https://github.com/xybp888/iOS-SDKs) | 可公开访问独立 iPhoneOS SDK 目录 | 缺少完整 xtool 输入所需的其他平台 SDK 与工具链库，不能直接当作 darwin.xtoolsdk 安装。 |

xtool 的 `sdk install` 接受 Xcode XIP、完整 Xcode.app 或生成的
`darwin.xtoolsdk`；不直接接受 DMG。若从第三方取得 DMG，须先确认
能完整提取 Xcode.app、保留符号链接，并核验来源和完整性，之后才能尝试：

```bash
xtool sdk install /path/to/Xcode.app
swift sdk list
xtool sdk status
```

也可以在已有完整 Xcode 的 macOS 机器上，使用对应版本 xtool 为本机
Linux x86_64 准备 SDK，再传回本机；此路径仅完成命令/源码核对，尚未实测：

```bash
xtool sdk build /Applications/Xcode.app /path/to/output --arch x86_64
# 传回 WSL 后：
xtool sdk install /mnt/d/path/to/output/darwin.xtoolsdk
```

[Xcode Releases](https://xcodereleases.com/) 的下载仍托管在 Apple；
[xcross](https://github.com/arxdeus/xcross) 虽提供另一套 Flutter 跨平台
构建流程，其官方要求仍包含完整 Xcode XIP，不能消除本次下载依赖。
本轮仅调查这些方案，未安装 xcross，也未迁移 Flutter/CocoaPods 工程。

对当前 BakaMusic 工程，已有 macOS unsigned workflow 是较直接的编译路径。
本机 GitHub CLI 已登录，但仓库尚无 remote；本轮未创建远端仓库、上传代码
或触发 workflow。未签名产物仍需另行完成签名才能正常装到未越狱设备；
取得 SDK 与 Apple 开发者服务登录是两个独立步骤。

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
后者现已使用 Darwin SDK 成功构建 iOS 应用，不属于 BakaMusic 成品。
系统和内核升级后，使用 Swift 6.4.1 执行 `swift package clean`、`swift run`
已重新编译成功并输出 `Hello, world!`，`swift package dump-package` 通过。
默认 zsh 和 bash 登录 shell 均可找到工具链。以上不作为 iOS 编译证据。

本次新增的 Apple 目标编译证据为 `XtoolSmoke` 中执行 `xtool dev build --ipa`
成功；产物复制到 `D:\Tools\Xcode\XtoolSmoke.ipa`。已校验 ZIP、arm64 Mach-O、
SwiftUI 链接与 Bundle ID；没有 embedded.mobileprovision，也没有真机安装证据。
该示例不证明 Flutter Runner、CocoaPods 插件或 BakaMusic Rust 库的 Apple 构建成功。
卸载提取镜像后，`swift package clean` 与 `xtool dev build --ipa` 再次成功
（8.33 秒），并重新通过上述 IPA 内容检查，确认精简 SDK 可独立使用。

## 上游依据

- [xtool Linux / Windows 安装说明](https://xtool.sh/documentation/xtooldocs/installation-linux)
- [xtool 1.22.2 发行版](https://github.com/xtool-org/xtool/releases/tag/1.22.2)
- [Apple Xcode 官方下载](https://developer.apple.com/download/all/?q=Xcode)
- [微软 WSL USB 连接说明](https://learn.microsoft.com/windows/wsl/connect-usb)

实际安装和验证状态持续记录在 [IOS_STATUS.md](IOS_STATUS.md)。
