# 版本管理与首个提交

首个提交保存现有工程基线，不代表所有移植工作已经完成。剩余行为对齐与
原生歌词渲染归档情况，以现有迁移文档及 AGENTS.md 为准。

## 应当提交

- Flutter、Rust、Android 源码，资源与平台工程配置。
- 测试、测试向量、开发工具、构建脚本及文档。
- pubspec.lock、Cargo.lock，用于固定应用依赖解析结果。
- third_party/audio_service、rust/vendor 中实际使用的依赖源码及许可证。
- reference/harvested：移植参考源码，其中插件被 Rust 测试直接引用。
- AGENTS.md 和不包含真实凭据的配置示例。

## 不应提交

- build、target、Android 构建报告、缓存与生成的原生库、APK、符号文件。
- artifacts 下的设备诊断、截图、录像、下载媒体和临时运行产物；这些内容
  可能含媒体地址或账户信息。需要长期保留的测试样本应脱敏后放入测试目录。
- 签名私钥、android/key.properties、.env、设备本地配置和桌面快捷方式。
- rust/.cargo/config.toml：包含本机 NDK 路径，只在本地保留。

## 新检出环境

按 docs/BUILD.md 准备 Flutter、Rust、Android NDK 和仓库外的
../../flutter_miuix 路径依赖。该依赖当前尚未独立封装进本仓库。
首次 Android 构建前，复制 rust/.cargo/config.toml.example 为同目录下的
config.toml，并修改 NDK 路径。原生库由构建脚本生成，不从 Git 获取。
设备冒烟脚本使用的 artifacts 输入需自行准备。

## 后续提交

每完成一个功能或修复，执行相关验证，审查差异和暂存内容后主动建立原子提交。
一次提交只包含一个完整目的及配套测试、文档。无关工作分开提交，未完成工作
不混入；提交后报告哈希和验证结果。推送远程仓库需要用户授权。
