# 汽水 Luna 播放修复（2026-09-09）

## 根因与变更

- 插件：汽水音乐[K]；歌曲：`7459253364225722407`，歌手甲《动乱》。
- 设备已安装插件原样导出后，在当前 Rust 插件宿主复现：音源接口返回成功，但插件在 `decodeSpadePlayAuth` 调用 `Buffer.concat` 时抛出 `not a function`，随后捕获异常并返回空 URL。
- 因此本次故障发生在插件生成 `cek` 之前，并非 CENC 流式解密算法错误；播放器的换源兜底可能掩盖原始错误。
- 在 `baka-plugin-host/src/shim/js.rs` 补齐通用 `Buffer.concat` 兼容接口：Buffer/Uint8Array、视图偏移、复制、显式长度截断/补零、空数组与参数检查。
- 保留第三方插件执行契约；没有修改用户插件、Flutter 播放逻辑或引入新的 JS 框架。CENC/QMC2 算法、Range 代理继续由 Rust 实现。

## 验证

- `cargo test -p baka-plugin-host --test buffer_compat`：2 项通过。
- `cargo test -p baka-plugin-host --lib`：34 项通过。
- `cargo test -p baka-crypto -p baka-proxy`：12 项通过，包含 QMC2 黄金向量、并发 seek、Luna subsample、constant IV、尾部 moov。
- `cargo fmt --all --check`：通过。
- 同一测试歌曲 AAC（128k）与无损 FLAC：Rust 代理输出与桌面 `res/.service/native/ence.node` 输出整文件逐字节相同；FFmpeg 整曲解码无错误。均为 44.1 kHz 双声道，231.665986 秒。

| 音质 | 明文大小 | SHA-256 |
| --- | ---: | --- |
| 128k / AAC | 1,894,560 | `bee7b889d8c61e06d08c641bc67b6c3f4b00a759cbeb0df7f221d1494adf10aa` |
| FLAC | 25,915,298 | `b49106e67876b3a4fb182da0b7414cc99e406cfe39c1e011aab42821aa39607f` |

## Android

- 重建 arm64-v8a / x86_64 Rust 动态库；构建 debug x86_64 APK，覆盖安装至 `127.0.0.1:5559`，保留应用数据。
- 测试歌曲 FLAC 播放进入 `PLAYING`，时长 231666 ms；检查实际 AudioSource 指向 Rust 本机 `/stream/*.m4a`，不是外部换源 URL。
- 对该 Android Rust 代理请求头部、中部与尾部 Range，均返回正确 `206 / Content-Range`，内容与桌面 FLAC 输出对应区间一致。
- 从约 3 分钟回拖至约 41 秒后恢复 `PLAYING`；前拖至约 204 秒并恢复播放，缓冲到 231666 ms。测试日志未出现 ExoPlayer Source error / PlaybackException。
- Android 实播覆盖 FLAC；AAC 的验证为宿主整曲解码和桌面字节对比。本记录不代表所有 Luna 格式或所有设备均已覆盖。

本机诊断数据（设备偏好、插件、临时 URL/密钥、媒体样本）位于被 Git 忽略的 `artifacts/luna-debug/`，不作为测试夹具提交。

## 普通汽水插件补充（3.2.7）

- 普通“汽水音乐”插件的 X-Headers 链路另依赖 `axios.getUri()`。宿主原先缺少该接口，故异常发生在签名请求发出前。
- 补齐 Axios URL 构造后，签名服务已返回完整 X-Headers；随后发现插件以 `Buffer` 发送 `media_v2` JSON 正文，而宿主会把该值再次 JSON 序列化，造成实际正文与签名正文不同。
- Axios 兼容层现支持 `getUri`（查询编码、数组、空值、片段、相对 baseURL）与 Buffer/Uint8Array/ArrayBuffer 二进制正文的逐字节透传。
- 指定歌曲现从 `android_media_v2` 获得 `medium/higher/highest/lossless/hi_res/spatial` 音源；设备上选择普通“汽水音乐”后实播成功，实际 AudioSource 为 Rust 本机 `/stream/*.m4a`，并从约 27 秒 seek 至约 199 秒后保持 `PLAYING`，无 ExoPlayer 播放错误。
