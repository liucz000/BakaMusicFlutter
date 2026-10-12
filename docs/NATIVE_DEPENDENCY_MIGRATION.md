# 底层依赖迁移（2026-10-12）

本轮对应已有 P0 插件解析、HTTP 播放/下载与原文件解码发布门槛，不新增功能、不改变 UI 或应用版本。不通过删除补丁、关闭证书验证或复制本地音乐完成升级。Windows 开发/验证使用共享 D:\flutter；机器路径保留在忽略的 local.properties，不写入构建脚本。

## reqwest 0.13.5

- 三个应用 crate 共用工作区版本，保留 gzip、multipart、HTTP/2 与流式读取特性。
- 生产客户端统一使用 http_client_builder：显式 ring provider、WebPKI 公共根与正常证书/主机名验证，保留 0.12 的公共根信任语义。不采用尚未接线的 Android 平台验证器初始化，不隐式接受系统/用户新增 CA，不调用 danger_accept_invalid_certs。
- reqwest 仍传递依赖 rustls-platform-verifier；预配置 TLS 绕过其运行时初始化，不宣称该传递组件已移除。上层现有代理、超时、重定向、安全域与头部策略不变。
- 新增本机 TLS 握手回归：公共根拒绝自签证书；显式测试根可成功请求；即使根受信任仍拒绝错误主机名。测试根仅在测试中使用，不写入生产信任库。
- 主机验证：TLS/HTTP 客户端定向 3 项、FFI 290 项（1 ignored）、代理全套 33 项（3 ignored）通过；41 个 Apple FFI 符号检查、Rust 格式与差异检查通过。Apple 与 Android 设备网络证据待验证；全量既有失败保留在 DEPENDENCY_UPGRADE.md。

## QuickJS / rquickjs 0.14.0

- 更新 sys 原生源码、内联函数、头文件与绑定，移植本版本 Android ARM64/x86_64 LP64 绑定；两架构 GNU/musl 上游绑定逐字节一致。保留 Apple cc 目标/SDK bindgen、禁用 iOS 主机 include discovery 和上游 host bundled-binding guard。源码包来源、SHA-256 与改动范围见 vendor/rquickjs-sys/BAKA_PATCHES.md。
- 不移除 futures/parallel、运行时隔离、执行时间/内存限制、异步 job queue 或原插件 shims。移除旧版引擎文件和不参与原生构建的上游 examples/文档/缓存；未加入上游 WASM libc 预编译归档，当前 vendor 不支持 WASM。
- 主机验证：62 项 host 单元测试及 15 文件共 53 项插件/生命周期/并发/LX/MusicFree/歌词回归通过，3 个外部样本 ignored。LX HTTP fixture 最初出现 Windows ConnectionReset；将完整响应 flush 后等待对端释放，并允许取消通过 EOF/reset/aborted 表示关闭，保留响应字节、状态、取消次数与两次重试上限断言，9 项重跑通过。这是测试 socket 生命周期修正，不修改生产重试或取消语义。
- Android：plugin-host ARM64/x86_64 cargo check 成功，包括新版 QuickJS C 编译与 Rust 绑定；不是设备执行证明。Flutter 2 项绑定契约通过。Apple 构建脚本测试 33/34，通过绑定策略项；另一项既有库存断言仍期待 40 个符号，而实际是 41，未改动无关断言。Apple 构建/插件运行仍待设备门禁。

## Symphonia 0.6.1

- FLAC vendor 与 core、ALAC、MP4 格式组件同步到 0.6.1，移植按 STREAMINFO 最大帧大小缩小 seek 区间及尾部 EOF 重试边界补丁。
- 迁移 AudioDecoder、可选音频参数、Track 时间基和帧数、带符号 Timestamp、显式音频轨道与可选 packet EOF。PCM 仍使用整数交错转换，无浮点往返；保留原 FD、provider 偏移/长度、声道掩码、字节级 seek 和截断失败行为。
- 主机代理全套 33 项通过、3 项外部样本 ignored；显式原报告 FLAC 全曲验证另 1 项通过，192 kHz/24-bit 双声道 PCM_s24le SHA-256 与本次 FFmpeg 独立解码一致。HTTP 截断用例仍通过，但本机连接失败等待约 166 秒；未宣称网络错误反馈时延已优化。
- 上游 vendor 源码保留发行包空白格式；应用自有代码采用 cargo fmt，不把上游空白提示当成应用逻辑故障。Android 集成编译与最终打包在 JNI 阶段统一验证；Apple 和设备运行仍待验证。

## 后续步骤

JNI 0.22.4（Env 生命周期与异常契约）正在迁移，不作为已经验证的结果。
