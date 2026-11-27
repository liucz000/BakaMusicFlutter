# 下载旁车文件核对

- 当前 Rust 歌曲下载成功后保留 `.歌曲名.<任务哈希>.part.publication.json`。
- `audio_download/receipt.rs:17` 在临时文件路径后追加 `.publication.json`；字段为版本、任务/资源归属、目标路径、实际路径、大小、SHA-256 和 published。
- `audio_download.rs:513` 在发布前写入凭据，成功后 acknowledge 将 published 改为 true，未清除此凭据。
- `audio_download/receipt.rs:109` 用凭据恢复已发布结果，避免异常恢复时重复下载或误认已有文件。
- `.part.resume.json` 仅在存在有效强 ETag 时保存；正常成功路径 `audio_download.rs:517` 尝试删除。
- `.part` 在正常发布后被消费/清理；中断或失败时保留以便恢复。
- 应用下载任务记录独立存储在应用支持目录的 `download-v2.sqlite`，见 `lib/download/download_service.dart:661`。
- 验证：`cargo test -p baka-ffi audio_download::tests --lib`，8 passed，0 failed。现有测试验证传输、续传与发布；凭据保留结论来自源码检查，未做设备验证。
- 无产品代码修改，无需新增 spec 约定。按用户机器级指令未调用外部 Claude。
