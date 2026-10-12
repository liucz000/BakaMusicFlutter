# 底层依赖迁移（2026-10-12）

本轮对应已有 P0 插件解析、HTTP 播放/下载与原文件解码发布门槛，不新增功能、不改变 UI 或应用版本。不通过删除补丁、关闭证书验证或复制本地音乐完成升级。Windows 开发/验证使用共享 D:\flutter；机器路径保留在忽略的 local.properties，不写入构建脚本。

## reqwest 0.13.5

- 三个应用 crate 共用工作区版本，保留 gzip、multipart、HTTP/2 与流式读取特性。
- 生产客户端统一使用 http_client_builder：显式 ring provider、WebPKI 公共根与正常证书/主机名验证，保留 0.12 的公共根信任语义。不采用尚未接线的 Android 平台验证器初始化，不隐式接受系统/用户新增 CA，不调用 danger_accept_invalid_certs。
- reqwest 仍传递依赖 rustls-platform-verifier；预配置 TLS 绕过其运行时初始化，不宣称该传递组件已移除。上层现有代理、超时、重定向、安全域与头部策略不变。
- 新增本机 TLS 握手回归：公共根拒绝自签证书；显式测试根可成功请求；即使根受信任仍拒绝错误主机名。测试根仅在测试中使用，不写入生产信任库。
- 主机验证：TLS/HTTP 客户端定向 3 项、FFI 290 项（1 ignored）、代理全套 33 项（3 ignored）通过；41 个 Apple FFI 符号检查、Rust 格式与差异检查通过。Apple 与 Android 设备网络证据待验证；全量既有失败保留在 DEPENDENCY_UPGRADE.md。

## 后续步骤

QuickJS 0.14.0（含 Android bindings/Apple bindgen 补丁）、Symphonia 0.6.1（含 FLAC seek 修复）、JNI 0.22.4（Env 生命周期与异常契约）仍在迁移计划中，不作为已经升级的结果。
