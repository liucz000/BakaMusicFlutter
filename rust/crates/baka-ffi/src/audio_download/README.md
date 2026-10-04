# 原生任务音频下载

本模块由 ../audio_download.rs 与此目录的 integrity.rs、tests.rs 组成，为受工作区管理的实际 DownloadService runner 提供原生 HTTP 传输、断点文件校验和无覆盖发布。音频数据不经 Flutter FFI；Flutter 只轮询进度和结果。

## 使用

先通过 __workspaceDownloadTask 用原始 Download 许可建立任务租约，再调用 __audioDownload：start 带 taskLease、source（url/headers）和绝对 destination；poll/cancel 带同一 taskLease 与 job id。完成轮询可传 forget:true。任务所有者必须在 runner 结束时释放租约。

## 职责与依赖

复用 workspace_download_tasks 的原生任务根和单次传输派发、workspace_transport 的后续请求及发布闸门。依赖 reqwest、Tokio、tempfile 和既有 regex，无新增依赖。稳定 .part 文件名与 Dart 历史 UTF-16 哈希一致，可读取既有断点。旧非托管下载和 iOS 后台下载兼容路径继续使用原实现。

模块不解析插件、不下载封面/歌词、不修改原始本地音乐文件，不提供继续下载 UI。设计与限制见 DESIGN.md，产品收尾状态见 docs/design/local-music/P0_STATUS.md。

## 验证

cargo test -p baka-ffi audio_download --lib

真实 ABI 与实际生产 runner 的主机回归位于 test/workspace_audio_task_chain_test.dart、test/workspace_audio_download_test.dart；运行前构建并复制匹配的 baka_ffi 原生库。
