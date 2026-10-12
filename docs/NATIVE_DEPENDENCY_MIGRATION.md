# 底层依赖迁移（2026-10-12）

本轮对应已有 P0 插件解析、HTTP 播放/下载与原文件解码发布门槛，不新增功能、不改变 UI 或应用版本。不通过删除补丁、关闭证书验证或复制本地音乐完成升级。Windows 开发/验证使用共享 D:\flutter；机器路径保留在忽略的 local.properties，不写入构建脚本。

## reqwest 0.13.5

- 三个应用 crate 共用工作区版本，保留 gzip、multipart、HTTP/2 与流式读取特性。
- 生产客户端统一使用 http_client_builder：显式 ring provider、WebPKI 公共根与正常证书/主机名验证，保留 0.12 的公共根信任语义。不采用尚未接线的 Android 平台验证器初始化，不隐式接受系统/用户新增 CA，不调用 danger_accept_invalid_certs。
- reqwest 仍传递依赖 rustls-platform-verifier；预配置 TLS 绕过其运行时初始化，不宣称该传递组件已移除。上层现有代理、超时、重定向、安全域与头部策略不变。
- 新增本机 TLS 握手回归：公共根拒绝自签证书；显式测试根可成功请求；即使根受信任仍拒绝错误主机名。测试根仅在测试中使用，不写入生产信任库。
- 主机验证：TLS/HTTP 客户端定向 3 项、FFI 290 项（1 ignored）、代理全套 33 项（3 ignored）通过；41 个 Apple FFI 符号检查、Rust 格式与差异检查通过。Apple 与 Android 设备网络证据待验证；全量既有失败保留在 DEPENDENCY_UPGRADE.md。

## QuickJS-NG 0.16.2 / rquickjs 0.14.0

- 更新 sys 原生源码、内联函数、头文件与绑定，移植本版本 Android ARM64/x86_64 LP64 绑定；两架构 GNU/musl 上游绑定逐字节一致。保留 Apple cc 目标/SDK bindgen、禁用 iOS 主机 include discovery 和上游 host bundled-binding guard。源码包来源、SHA-256 与改动范围见 vendor/rquickjs-sys/BAKA_PATCHES.md。
- 不移除 futures/parallel、运行时隔离、执行时间/内存限制、异步 job queue 或原插件 shims。移除旧版引擎文件和不参与原生构建的上游 examples/文档/缓存；未加入上游 WASM libc 预编译归档，当前 vendor 不支持 WASM。
- 主机验证：62 项 host 单元测试及 15 文件共 53 项插件/生命周期/并发/LX/MusicFree/歌词回归通过，3 个外部样本 ignored。LX HTTP fixture 最初出现 Windows ConnectionReset；将完整响应 flush 后等待对端释放，并允许取消通过 EOF/reset/aborted 表示关闭，保留响应字节、状态、取消次数与两次重试上限断言，9 项重跑通过。这是测试 socket 生命周期修正，不修改生产重试或取消语义。
- Android：plugin-host ARM64/x86_64 cargo check 成功，包括新版 QuickJS C 编译与 Rust 绑定；不是设备执行证明。Flutter 2 项绑定契约通过。Apple 构建脚本测试 33/34，通过绑定策略项；另一项既有库存断言仍期待 40 个符号，而实际是 41，未改动无关断言。Apple 构建/插件运行仍待设备门禁。

## Symphonia 0.6.1

- FLAC vendor 与 core、ALAC、MP4 格式组件同步到 0.6.1，移植按 STREAMINFO 最大帧大小缩小 seek 区间及尾部 EOF 重试边界补丁。
- 迁移 AudioDecoder、可选音频参数、Track 时间基和帧数、带符号 Timestamp、显式音频轨道与可选 packet EOF。PCM 仍使用整数交错转换，无浮点往返；保留原 FD、provider 偏移/长度、声道掩码、字节级 seek 和截断失败行为。
- 主机代理全套 33 项通过、3 项外部样本 ignored；显式原报告 FLAC 全曲验证另 1 项通过，192 kHz/24-bit 双声道 PCM_s24le SHA-256 与本次 FFmpeg 独立解码一致。HTTP 截断用例首次等待约 166 秒，独立重跑 15.42 秒通过并明确记录 unexpected end of file；未修改网络策略或宣称错误反馈时延已优化。
- 上游 vendor 源码保留发行包空白格式；应用自有代码采用 cargo fmt，不把上游空白提示当成应用逻辑故障。Android 集成编译与最终打包在 JNI 阶段统一验证；Apple 和设备运行仍待验证。

## JNI 0.22.4

- Android Java native 参数迁移到 FFI-safe EnvUnowned，四个原文件读取入口均通过 with_env 获取 Env，阻止 Rust panic 穿过 Java ABI。保留导出名称、IOException、原文件 FD duplication、provider 偏移/长度、读取失败值与 256 KiB 分块上限。
- 显式编码 JNIString；数组长度与写入迁移到 JByteArray::len/set_region，消除新版弃用调用。锁文件统一 JNI 0.22.4，移除旧 0.21.1/jni-sys 0.3 与仅用于旧 JNI 的传递依赖。
- 归档纹理入口仅迁移 EnvUnowned/raw pointer 接口，生产仍不启用 native-lyric-renderer；没有恢复 Rust 歌词渲染迁移。
- 集成验证：新版完整 FFI Android ARM64/x86_64 cargo check 通过，无本次 JNI 弃用警告；Rust 工作区单元测试 490 项通过、1 ignored，Flutter 底层契约/SDK/音频依赖定向 12 项通过，契约文件静态分析无问题，Rust 格式与应用自有差异检查通过。41 个 Apple FFI 符号与 Apple bindgen 策略检查通过，未重新宣称全部 Apple 脚本测试通过。
- HTTP 复验：首次工作区单元测试有 1 项 selected_http_body 失败；测试服务器随流结束立即关闭、早于消费方读取完整响应。94ce7b8 改为在完整响应断言和取消断言后关闭 fixture，保留 partdone、selected 未提前完成、skipped 取消等全部断言；独立用例和工作区重跑通过，未调整生产重试、授权或取消策略。前轮未复跑的完整集成套件已知失败仍保持独立记录。
- 构建：Windows release FFI 库（2m18s）、Android ARM64/x86_64 release 原生库（2m17s）成功；两个 Android ELF 均保留四个原文件读取 JNI 导出。Flutter 3.47.7 双 ABI release APK 成功（116.8s，36.9 MB），APK 内原生库 SHA-256 与本次 strip 产物逐架构一致。
- APK：build/app/outputs/flutter-apk/app-release.apk，应用 0.2.0、构建号 2002，minSdk 24、compileSdk/targetSdk 37、ARM64/x86_64。2002 仅是构建参数，不修改 pubspec 的 0.2.0+1。未安装 APK、未覆盖设备数据，不把 host/source contract、ELF 导出或打包成功当成 Android JNI 运行或 Apple 证明。

## 后续步骤

在 Android/Apple 环境分别验证新版运行。完整 P0 设备矩阵与前轮全量既有失败不因本轮定向检查、工作区单元测试和打包成功而关闭。
