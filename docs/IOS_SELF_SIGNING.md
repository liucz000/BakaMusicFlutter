# iOS 测试包：下载、自签与结果回报

## 当前状态

**首次远程 Apple Release 构建、真实 IPA 及下载完整性校验已通过；自签安装仍待验证。**
已交付 `build/ios-unsigned/BakaMusic-0.3.0+1-unsigned.ipa`，源码 `df512e9`。
本文的签名/设备操作仍需用户实测，不是“设备已支持”的声明。最新结果见 [iOS 状态](IOS_STATUS.md)。
开发者本地无 Mac，Apple 编译交给 GitHub 托管 macOS runner；用户在自己的电脑上签名。

## 1. 取得正确的包

1. 仓库维护者按 [构建说明](IOS_BUILD.md#无本地-macgithub-actions) 手动运行
   **Actions → iOS unsigned IPA**。本工作流没有自动发布 Release。
2. 选择预期仓库/分支/commit 的成功运行，下载 `ios-unsigned-<run>-<attempt>`。
3. 解开 GitHub artifact 的外层 ZIP。内部应包含：
   - `BakaMusic-VERSION+BUILD-unsigned.ipa`
   - `SHA256SUMS`
   - `manifest.json`
   - `README.txt`
4. 校验 **IPA 本身**，不是外层 artifact ZIP。Windows PowerShell 示例：

```powershell
# 文件名以实际版本为准。
Get-FileHash -LiteralPath '.\BakaMusic-0.3.0+1-unsigned.ipa' -Algorithm SHA256
Get-Content -LiteralPath '.\SHA256SUMS'
```

SHA-256 应与 `SHA256SUMS` 及 `manifest.json` 中 `sha256` 相同。保留来源清单，
`sourceCommit` 用于反馈版本；`minimumIos` 是包声明的最低系统，不等于该版本已通过设备测试。
`requiresUserSigning: true`、`deviceTested: false` 是构建时状态，签名成功也不自动代表业务验收。

Artifacts 默认保留 14 天。维护者自行保存需要的测试包与校验文件，失效后可重新手动构建。

## 2. Windows 自签测试

首选待验证工具为 [Sideloadly](https://sideloadly.io/)，从其官方来源取得客户端，并按
当前工具指引配置 Apple 设备驱动等依赖。不要将外层 artifact ZIP 当成 IPA 导入。

1. 先备份已有应用数据。现有 v3 是兼容歌单备份，不是含全部下载/设置的完整迁移包。
2. 连接 iPhone/iPad，解锁并完成设备要求的电脑信任。
3. 在签名工具中选择设备与 `.ipa`，Apple 账户和必要验证只在用户自己的签名工具中完成。
4. 按工具及 iOS 提示完成安装、开发者信任；需要时开启 Developer Mode 并重启。
5. 记录工具实际使用的 Bundle ID，之后覆盖安装/续签尽量保持同一账户、签名身份及 Bundle ID。
6. 关闭签名工具、断开电脑后，再手动启动应用，验证 Release 脱离开发环境运行。

仓库、GitHub Actions 和问题反馈均不需要 Apple 密码、验证码、私钥、p12 或完整 profile。
本流程没有 App Store/TestFlight 分发，也没有共用开发者证书。

AltStore Classic/AltServer 为后续第二验证路径，安装器占额和刷新条件单独记录；不是已验收路径。
有 Mac 的测试者也可参考 [Mac 构建](IOS_BUILD.md#mac-构建)，但这不是普通用户测试的前置要求。

## 3. 第一轮最小测试

先验证安装和最短功能链，再做长时间后台测试。未预装音源，在线播放需测试者自行导入可信插件。

| 项目 | 操作与观察 |
| --- | --- |
| 安装/冷启动 | 首装、重启 App、断开电脑后启动；记录启动失败或闪退步骤 |
| FFI/插件 | 导入一个已知可用插件，打开其平台入口、搜索并尝试播放；保存脱敏错误 |
| Files | 从设置手动导入/导出测试备份；用系统“打开方式”冷/热启动导入，测试取消与重复打开 |
| 下载 | 前台下载一首小文件，播放离线结果；检查歌词/标签，重启后检查下载记录 |
| 播放 | 本地/在线各一首，暂停/seek/换曲；再检查锁屏控制、耳机拔出和回前台 |
| 分享/Keychain | 打开分享面板并取消；配置测试 WebDAV 后重启，检查密码读取和备份操作 |
| 布局 | 深浅主题、横竖屏、较大字号；iPad 使用者另记分享弹窗和分屏结果 |

已知待办：下载旧路径与任务相对化、完整迁移包、URLSession 后台下载、完整音频生命周期和
性能验收。默认下载目录修复不等于这些工作完成，挂起后的下载行为也不作成功保证。

## 4. 续签与更新

- 按工作计划将免费账户的 **7 天签名/续签周期**作为待实测限制，具体到期信息以工具、
  profile 和设备结果为准；建议在到期前留出重新签名时间，不只通过修改系统时钟模拟验收。
- 到期后使用电脑签名工具续签，再测试断开电脑启动、歌单/插件/下载记录是否保留。
- 优先覆盖安装；更换 Bundle ID/账户可能成为新 App，卸载会移除沙盒数据。
- Keychain 跨签名身份的保留与可访问性仍待验证，不作为完整备份的替代。
- 记录至少一个真实到期 → 续签 → 重新打开的周期；工具自动刷新依赖电脑运行、配对及网络。

## 5. 反馈模板

```text
来源 commit：
IPA SHA-256：
设备型号（不填序列号/UDID）：
iOS 版本：
签名工具及版本：
安装方式：首装 / 同身份覆盖 / 更换身份
Bundle ID 是否变化：是 / 否（不贴账户相关标识）
测试项目：
复现步骤：
预期结果：
实际结果：
状态：通过 / 失败 / 尚未测试
脱敏截图或日志：
真实到期/续签观察：
```

隐藏 Apple 账户、设备唯一标识、Cookie/Token、WebDAV 密码及订阅密钥，勿上传签名材料。
构建失败由维护者先查 Actions 失败步骤和 diagnostics artifact；安装失败与运行失败分别反馈。
