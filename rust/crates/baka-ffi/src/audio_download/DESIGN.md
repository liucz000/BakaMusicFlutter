# 音频任务传输设计

## 目标与方案选择

让实际受工作区管理的音频下载沿用最初的任务许可，并让取消、正文写入、最终文件发布受到同一原生请求链约束。Rust 管理传输与校验，Flutter 管理队列、进度及完成检查点；避免逐正文块通过 FFI 往返检查与传递音乐数据。保留旧非托管与后台下载路径，不能用兼容路径绕过受管理 runner 的租约。

## 关键决策

- 音频和 MV 共用每租约一次传输派发限制。同一任务代际不能混用入口启动第二个 job。start 无有效原生所有者即拒绝；没有普通 Download 准入回退。poll/cancel 要求该 job 原始租约，过期租约仍可读取其已经终止的结果。
- HTTP 请求和手动重定向复用任务 followup guard；跨 origin 移除 authorization、proxy-authorization、cookie、cookie2。网络等待保留同一个 pinned future，每 100 ms 复查取消/原许可，最长等待 30 秒。原生 Owner release 会直接取消整个任务链，在线状态也不豁免。
- .part 名称沿用任务 ID 的 UTF-16 codeUnits 哈希，不引入新路径迁移。206 校验 Content-Range 起点、范围、长度和总量；200 则重新写入，不拼接旧断点。媒体类型、最终长度和魔数校验在原生执行，沿用 FLAC/ID3、MP3、AAC、WAV、Ogg、ISO、TS、WebM、ASF 与扩展名家族规则。
- 创建/截断、每次正文写入以及最终无覆盖发布均在原许可发布闸门内。与任务释放共用策略锁，旧代际不能在释放后写入同路径。完成发布在同一临界区记录 job result，迟到撤销不能抹去已发布结果。Flutter 先保存 transferComplete 检查点，再处理暂停状态。
- 取消和网络失败保留断点；完整性错误仅在原任务链仍有效时清理其断点，不能由过期回调删除新代际文件。tempfile 的无覆盖发布避免覆盖既有文件，碰撞依次使用名称后缀；无新增音乐复制。

## 已知限制

这只完成受管理的音频传输和文件发布，插件源解析、封面/歌词后处理及完整队列完成状态尚未原子接入任务链。继续所选任务只在原生内部回归中验证，产品切本地仍暂停下载，原始 continueTasks ABI 仍封闭。设备权限、磁盘与卷行为、默认入口和恢复生命周期仍待产品验收。正文完整性保持历史签名规则，并非全媒体解码或恶意媒体审计。

## 变更历史

2026-10-04，切片 137：将实际受管理音频 runner 接入原生任务下载，保留历史断点、校验和格式纠正行为；相关验证记录同步到本地音乐 IMPLEMENTATION.md。

## Android shared-storage finalize compatibility (2026-10-29)

User logs from 0.4.4+2007 contain SELinux `avc: denied { link }` on
FUSE immediately before `audio finalize failed`. Later attempts fail status
validation; the old message omits the HTTP code, so 416 is a plausible retry
path rather than a confirmed status from this device.

Publication first uses tempfile no-clobber persistence. PermissionDenied or
Unsupported errors fall back to exclusive target creation and native copying
of the already-validated download. This is online download publication, not
local source importing. Existing names are never overwritten. Sync completes
before reporting success or removing the partial. Copy/sync errors remove the
new target and retain the partial. Cleanup failure after successful publication
must not report failure and cause duplicate downloads. The fallback runs under
the original task publication guard. Unlike rename, fallback copying is not
atomic against process termination: interruption can leave an incomplete target;
the retained partial can be retried under a collision-suffixed name.

HTTP 416 is accepted only for a nonempty partial whose exact size matches
`Content-Range: bytes */N`. Its error body and MIME type are not media and are
not consumed. Final size and media signature checks still run before publication.
Other rejected statuses now include the numeric HTTP code without logging source
URLs or credentials. Signature detection remains format recognition, not a full
decoder integrity check.

Validation: `cargo test -p baka-ffi --lib` passed 329 tests (5 ignored).
The audio suite covers permission-denied fallback, collisions, failed target
creation, valid/invalid complete partials, 416 error-body exclusion and HTTP 403
diagnostics. `cargo check -p baka-ffi --target aarch64-linux-android` passed with
NDK 29 target CC/AR configured as in the build script. The verify-security
scanner does not recognize Rust (0 files); manual review checked exclusive
creation, partial retention, error cleanup and publication-guard boundaries.
Android shared-storage/device verification is still pending.

## Ledger handoff and artifact retirement (2026-11-28)

A publication receipt remains the recovery authority until the ledger accepts
and commits `transferComplete` with the published path. The same transaction
queues artifact cleanup; filesystem deletion starts only after COMMIT succeeds.
The audio transport does not delete its receipt when Flutter merely polls a
successful result. A crash or rejected/stale event before handoff retains the
receipt for publication recovery.

Cleanup uses known destination directories and both current opaque task-ID and
historical UTF-16-hash part names. Bounded, versioned receipt/resume proofs must
match the complete task owner and deterministic part path. Receipt destination
and result must be absolute siblings. It deletes only the internal part and its
proofs, preserving the final proof until dependent deletions succeed. Explicit
discard may remove a proofless part only at an exact ledger-owned destination
with the full opaque task ID. Historical hash names always require an owned
proof because distinct jobs can share their 31-bit filename hash.
Foreign, corrupt, oversized, non-file or symlink proofs make the group ambiguous
and leave it untouched. Symlink parts and symlink destination directories are
also skipped. No recursive directory deletion is used.

After durable handoff, audio bytes are no longer evidence for cleanup ownership:
tags, corrected extensions, collision suffixes and conversion can change the
bytes or consume the original publication. Cleanup never reads, removes or
rewrites the final audio or lyric file. Directory listings are shared within a
flush, while proof ownership and file types are rechecked for each task.

I/O failures retain a durable retry intent without changing successful download
state. Missing volumes remain retryable. Ambiguous/foreign artifacts are preserved
without further automatic retries. Historical completed/checkpointed ledger jobs
are seeded once; files without a surviving ledger owner are not globally swept.
The existing MV/conversion publication-recovery and hostile filesystem race
limitations remain; app-private ledger/proofs are trusted against modification
by another local process. These host checks do not establish device behavior.
