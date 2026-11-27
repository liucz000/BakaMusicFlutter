# 保持效果的性能优化审查（2026-11-28）

审查基线：`8d74d1d`。本轮只交付审查，不修改生产代码。目标是减少重复查询、对象分配、序列化和过期任务，保持现有视觉、动画频率、歌词算法、音质、导航、权限和持久化行为。

这是有调用链依据的源码审查与宿主回归，不是整机性能认证。优先级表示建议处理顺序；实际耗时、峰值内存、手机帧率和电量收益尚未测量，不提供收益百分比。不对未检查的可访问性、主题或设计质量打分。

## 建议顺序

| 顺序 | 优化点 | 发生条件 | 建议范围 |
| --- | --- | --- | --- |
| 1 / P2 | 跳过无用歌单封面回退查询 | 进入在线音乐库，歌单已有明确封面或为空 | 低风险局部修改 |
| 2 / P1 | 大备份编解码移出界面线程 | 导入、导出较大备份 | 中风险，保留 Rust 规则与并发保护 |
| 3 / P2 | 本地歌单缓存实际数据对应的显示视图 | 大歌单页面重建、搜索或排序 | 中风险，完整失效条件 |
| 4 / P2 | 按查询退休旧歌词探测 | 选择歌词时连续换关键词或来源 | 中风险，生命周期与缓存上限 |
| 5 / P2 | 备份大小检查避免重复完整字符串分配 | 每次备份编解码，数据越大越明显 | 低至中风险，保留字节限制和诊断 |
| 6 / P3 | 插件能力检查借用清单 | 每次插件能力调用 | 低风险局部修改，收益需测 |
| 7 / P2 | 预取判重前避免复制完整下一首元数据 | 在线播放的最后 20 秒 | 低风险局部修改，保持判重键 |
| 8 / P3 | 历史与时长变更分开通知 | 播放累计时长落库，以及暂停/结束 | 中风险，完整事件覆盖 |

P1 在这里指大数据输入下可能阻塞整个界面的路径；P2 为明确重复工作；P3 为局部小开销。没有发现必须通过删特效、降刷新率或改音频处理才能解决的性能问题。

## 1. 已有封面和空歌单仍逐个查备用封面

位置：`lib/services/library_service.dart:752`、`:761`、`:786`；封面优先级在同文件 `:88`。触发入口为 `lib/features/library/library_page.dart:104`、`:131`。

`playlists()` 先查歌单及曲目数量，再串行对每个歌单调用 `_playlistArtwork()`。即使 `metadata.artwork` 已是非空字符串，最终展示只会使用它，备用查询仍然发生。空歌单也会额外查一次曲目表。

回退查询每页 32 行，但总页数不限；无封面的长歌单可能读遍所有曲目并在 Dart 解码 JSON。它已有范围索引和 keyset 分页，问题是可以省掉的查询，不是缺少索引。若 P 个歌单都有有效显式封面，当前仍至少多发 P 次查询。

建议先解析一次 metadata；有效显式封面或 `track_count == 0` 时跳过回退。其余歌单保留现有分页与损坏记录容错。进一步缓存回退结果需补齐成员、顺序、元数据、同步和恢复的失效条件，建议作为后一步。

验证：统计查询次数；比较显式封面、空歌单、空白字符串、非法类型、损坏 JSON、同 position 成员、尾部才有封面及完全无封面的结果。保留 `test/library_artwork_pagination_test.dart` 的索引断言。无需依赖 Android 不一定具备的 SQLite JSON1。

## 2. 备份 Future 内仍有同步大数据编解码

位置：`lib/data/backup/backup_v3.dart:55`、`:77`、`:88`；`lib/services/library_service.dart:971`、`:1034`、`:1045`、`:1080`；实际 Settings 调用为 `lib/features/settings/settings_page.dart:397`、`:468`。

导出最终直接执行 `createBackupPayload()`；导入在第一次工作线程转换之前执行 `parseBackupPayload()`。这些同步函数包含 Dart JSON 编码、UTF-8 分配、同步 FFI、Rust 解析/校验/投影、返回字符串及 Dart JSON 解码。外层函数返回 Future 不会把这段 CPU 工作移出界面 isolate。当前格式允许最多 128 MiB、20 万首曲目，较大输入下值得优先量测。

建议增加内部异步入口，将现有 Rust codec 及相关 JSON/UTF-8 转换放入工作 isolate，界面只提交可发送输入并等待结果。保留 Rust 的版本迁移、类型 ID、完整 opaque metadata、128 MiB/条数限制和错误语义。`lib/rust/native_library.dart:4` 已按 isolate 懒加载，不能传递原生库句柄或 FFI 指针。先处理 CPU 阻塞，再评估文件路径/流式接口；单独移线程不等于降低峰值内存。

验证：输入从小备份扩展到 6,000/50,000 首，测主 isolate 最长事件间隔及堆峰值；校验 V1–V5、损坏输入、边界、导入排序/来源归属和完全一致的导出字段。保留最近加入的外部备份互斥、队列恢复及页面销毁保护，不能为了异步化放松这些约束。

## 3. 本地歌单在 build 中重复转换整表

位置：`lib/features/local_music/local_playlists_page.dart:669`、`:681`、`:685`、`:711`，排序重复过滤在 `:228`；匹配逻辑为 `lib/features/collections/collection_track_filter.dart:7`；全局归一化缓存为 `lib/rust/search_text.dart:19`。

详情 build 先对每个成员创建 Track 进行过滤，再为匹配成员创建一遍 Track 传入共享 `CollectionView`。空查询、全部匹配时，这两步约创建 2N 个 Track 和 2N 个 raw Map；空查询的短路不能省掉已计算的 `_memberTrack(entry)` 参数。懒构建行组件没有消除这段整表预处理。

非空查询调用无状态 `collectionTrackMatches()`。全局 LRU 只有 2,048 项，查询占据其中一个键；当独特歌曲文本超出可容纳数量并按同序遍历时，下一次整表扫描可能再次逐项走同步 FFI。查询自身通常命中，不应报告为每首两次原生转换。打开编辑器、busy 切换等无关重建也会经过这条路径。

建议按实际成员数据版本物化 Track 一次，按查询/排序版本生成一次显示视图，显示、排序和定位共用。沿用现有 `CollectionTrackFilter` 的文本缓存思路，查询只归一化一次。失效输入包括成员、顺序、元数据、来源状态，以及影响占位标题的语言；只按歌曲 ID 缓存不够。保留 Rust Unicode 折叠和原始 asset 身份。

验证：5,000/50,000 项构造计数与 native fold 次数；无关弹窗重建不重复转换，元数据更新仍能即时被搜到；比较筛选、字母排序、定位、重复成员和真正播放身份。不要只做输入 debounce，也不要扩大共享全局缓存来掩盖失效问题。

## 4. 换查询后旧歌词探测仍排队执行并保留完整结果

位置：`lib/features/search/lyric_search_result.dart:16`、`:25`、`:39`；`lib/features/search/search_page.dart:112`、`:298`、`:327`、`:596`。

选择歌词的结果行通过一个页面级 `LyricSearchProbes` 启动探测。三个串行通道只检查整个对象是否 dispose。新查询和回到搜索首页会清空显示列表，但不会退休旧 probes；旧查询尚未开始的探测仍会读取歌词，阻挡同通道新结果。`_results` 持有完整 `Future<LyricText?>`，完成后的原始/解析歌词会跨多轮查询保留到页面销毁。调度通道数有上限，结果条目数量没有上限。

建议用查询 generation 管理任务，切换查询/来源时退休尚未开始的旧任务并释放旧结果引用。保留当前结果去重、三个调度通道、30 秒前台等待和显式重试。这里的 timeout 不会取消底层 read，不能把三个通道视为底层实际并发一定不超过三的证明。展示只需要类型/翻译/罗马音等徽标，可研究保存同规则计算的紧凑摘要；当前点击选择仍重新读取歌词，不能把探测缓存误当成选择时的授权结果。

验证：受控异步请求下快速换查询，确认过期任务不再启动、新查询不等旧队列全部跑完；多轮查询后检查存活对象。加入超时而底层尚未结束的用例，测实际并发；新旧查询共享调度，避免重建通道或超时释放槽位后持续叠加底层任务。退休不等于取消已启动操作，不能误取消当前的选择操作。

## 5. 备份大小检查分配完整字符串后又重新序列化

位置：`rust/crates/baka-core/src/backup.rs:238`、`:255`；FFI 返回在 `rust/crates/baka-ffi/src/lib.rs:2330`。

create 分支为了判断字节上限执行 `envelope.to_string().len()`，临时字符串随即丢弃；FFI 返回又对同一结果执行 `.to_string()`。parse 分支也会把整份输入 Value 序列化一遍，只为检查其规范序列化大小。大备份因此额外遍历和分配至少一份完整 JSON 字符串。这与第 2 项分别针对分配成本和界面阻塞，可以独立验证。

建议 create 路径尽可能复用最终序列化字节；parse 的额外大小检查可评估有上限的计数 writer，避免创建整份临时字符串。计数 writer 仍要遍历输入，不应宣称 O(1)。不能仅用原输入字符串长度替代所有检查，Object 输入及规范化序列化的大小语义需要保留。

验证：冻结原实现比较返回 JSON/错误，覆盖 UTF-8 多字节、转义、空白、Object 和 String 输入、接近上限及超限。统计请求字节/分配与峰值内存；不放宽限制、不改变旧版迁移和字段顺序。

## 6. 仅检查一个 capability 却复制完整插件清单

位置：`rust/crates/baka-plugin-host/src/host.rs:395`、`:438`。

每次 `call_entry()` 为检查 capabilities 调用 `manifest()`，后者深拷贝整个不可变 JSON。搜索、分页、歌词和媒体准备都走这一入口。当前成本含 O(manifest 大小) 的复制，虽然清单一般较小，但这是明确且局部的多余工作。

建议在短锁内借用 capabilities 得到检查结果，释放锁后继续异步处理。保留公开 `manifest()` 的独立快照输出和原错误；不能持锁跨 await。无需引入新缓存或改变插件权限。

验证：`baka-plugin-host/tests/v2_contract.rs` 中合法/未声明能力和未加载清单语义；大 extra metadata 下比较重复检查分配数。此项不能据源码直接推导显著整机收益。

## 7. 预取已有去重，但判重前先复制完整下一首

位置：`lib/services/player_service.dart:865`、`:2104`；`rust/crates/baka-ffi/src/playback.rs:105`、`:125`、`:132`；采样间隔定义在 `third_party/just_audio/lib/just_audio.dart:711`。

在线曲目最后 20 秒的每次有效 position 采样都会进入进度处理。默认采样周期被限制在 16–200 ms，实际周期取决于曲长。原生层先把完整 next-track 放进 owned `json!` 请求并序列化，再比较已预取 key。重复网络请求和媒体解析已经被阻止；剩余浪费是重复构造临时 Value 树和 key。

保守方案：先用借用字段的 Serialize 结构生成完全相同的 key，命中时直接返回，变化后才创建 owned 请求。这仍需一次与元数据大小成正比的序列化，但省掉重复 tick 的完整 JSON 深拷贝。`preserve_order` 已启用，字段顺序必须与原来相同；直接改成 Value 相等比较会改变现有键顺序语义。更早的队列版本快路径需要独立证明失效条件。

验证：冻结原函数比较每次返回和预取次数，覆盖队列修改、换曲、token、音质、softwareFlac、typed ID、metadata 和键顺序。现有 `native_prefetch_is_bounded_and_reused_by_next_track` 已证明网络/解析去重，不是本建议已优化完成的证据。

## 8. 仅更新听歌时长也触发最近历史重读

位置：`rust/crates/baka-ffi/src/playback_stats.rs:74`；`lib/services/library_service.dart:350`、`:420`、`:452`；`lib/features/local_music/local_listen_page.dart:71`、`:86`、`:109`；`local_playlists_page.dart:128`、`:201`。

历史和统计共用 `listeningRevision`。累计时长通常每 15 秒 flush，暂停/结束也可能 flush；`addListenedDuration()` 落库后提升共用 revision。本地 Home 的最近四首因此重新查询/启动解码 isolate/setState，即使 history 表没有变化。Library overview 也把历史与统计一并重读。

建议增加更精确的 history revision，最近历史只订阅历史变化；统计继续按原时机更新。覆盖 recordPlayed、删除、清空、身份迁移和恢复等真正会改历史的入口。保留落库节奏和统计刷新，不通过延迟写入或降低可见更新频率取得收益。

验证：纯时长更新不重复查询历史；播放/删除/清空/迁移后历史仍立即更新；本地/在线过滤与统计值不变。收益偏小，放在主要热点之后。

## 先测量再决定的候选

- **和声动画高度重复通知。** `lib/lyric/lyric_group_view.dart:48` 的监听器和 `:143` 的 AnimatedBuilder 都计算并通知高度，父级 `lib/player/player_page.dart:1675` 又遍历和声。可先统计每帧调用数。两条路径的浮点累加顺序及通知时机不同，不能直接删除任一回调；首次布局、暂停、隐藏恢复、seek、reflow 和滚动修正需要逐帧等价证明。
- **在线歌词传输/解码共享。** 预热、播放器页、蓝牙和桌面歌词都会调用 `lib/rust/bridge.dart:2099`。Rust 已有共享请求和 32 项成功缓存，不能重复宣称节省 HTTP/算法执行。剩余可能是多消费者各自的 isolate、完整 JSON 传输和 Dart 行/词构造。先测次数与字节；完整 track、来源、permit/scope、token、engine 和插件上下文都必须进入键。LyricText 的嵌套 List 可变，不能直接共享；本地 sidecar 必须每次新读。
- **position JSON FFI 与通知按钮分配。** 每次 position 有两个同步 JSON 传输，typed/combined transport 涉及 ABI、导出和事件顺序，优先级低于局部优化。通知按钮可按播放/收藏/歌词/语言状态复用，但必须继续原有状态发布时间。先测每秒分配和 CPU，不节流位置通知。

## 2026-11-28 实施结果

本轮按上述顺序实施了 8 项优化，保留原有显示、搜索 Unicode 折叠、播放队列、歌词选择、备份格式/限制/错误、插件权限、历史持久化和统计更新语义：

1. 歌单封面已有明确非空值或曲目数为零时跳过备用成员查询；其余歌单继续使用原分页和顺序。
2. 大备份创建与解析通过 isolate worker 执行，Settings 导入/导出和云恢复接入异步入口；同步 API 保留给小型直接调用。
3. 本地歌单以完整成员版本、语言和查询建立有界显示视图缓存；详情/排序保留 Dart 预小写，播放队列保留原 trim-only 匹配，并在成员、来源、元数据、语言变化时失效。
4. 歌词探测按页面 generation 退休排队任务，实际读取完成前保留并发槽位；成功结果保留有界 LRU，点击选择仍独立读取。
5. Rust 备份大小检查改用受限计数 writer，创建 FFI 返回复用最终编码，未放宽原始字符串和规范化字节限制。
6. 插件能力检查在短锁内借用已验证清单，公开清单快照仍独立复制，未跨 await 持锁。
7. 预取判重先用借用字段生成与旧实现相同顺序的 key，变化后才构造拥有型请求。
8. 历史 revision 与听歌统计 revision 分离；时长落库继续刷新统计，只有真正的历史变更刷新最近播放。

宿主验证：备份/库/大数据回归 **76 passed / 1 optional skipped**；本地歌单与首页 **56 passed / 1 optional skipped**；搜索与歌词 **37 passed**。Rust backup **8 passed**、V2 host **7 passed**、FFI allocation/codec **4 passed**、prefetch performance **2 passed**。重点分配测量为：备份创建请求分配 `41,953,744 → 29,369,245 B`，备份解析 `12,583,980 → 510 B`，重复预取 tick `16,779,662 → 12,583,286 B`；这些是 warmed Rust requested bytes，不是 RSS、设备帧率或功耗。

本轮未安装 APK，未取得 Android/iOS 真机音频、帧率、峰值内存或功耗证据；这些仍需设备验证。外部 Claude 审查按机器级禁用要求未调用，已完成本地代码审查和 Rust/Flutter 回归。

## 已有保护与本轮验证

不重复列为待办：显示尺寸图片解码、72 项/24 MiB 封面 LRU、保留 tab、懒 sliver、当前曲目定位缓存、歌词字形纹理/快照复用、共享 header 测量、唱片架可见范围、PCM 转换、FLAC scratch、集合借用及队列位置快路径。历史详情见根目录 `PERFORMANCE_REVIEW.md` 和 `BUG_PERFORMANCE_AUDIT.md`。

已运行：

- Flutter：封面分页、大歌单加载、备份格式、Settings 备份、歌词性能和 PV 性能，**38 passed / 1 手动基准 skipped**。歌词 60/120 Hz 的 release 动画保持 0 行重建、初始/结束均 2 次 rasterization。
- Rust：`cargo test -p baka-core --locked backup:: -- --nocapture`，**4 passed**。
- Flutter 补充：歌词探测、本地歌单、和声组视图/几何及本地 Library overview，**53 passed**。两批共 **91 passed / 1 skipped**。
- Rust 插件契约：`cargo test -p baka-plugin-host --locked --test v2_contract`，**7 passed**。
- 原生审查代理运行预取既有用例 **1 passed**，`lyric_request::lifetime_tests` **4 passed**，保留现有 dead-code warning。
- `flutter analyze --no-pub lib test`：**0 errors / 0 warnings / 368 info**，因现有 informational lints 返回 1，不能报告为无问题通过。日志仅保留在 ignored artifacts。
- 报告经过独立本地审查，最终处理记录保留在归档任务的 `review.md`。

复用现有 `lib/core/frame_diagnostics.dart` 的 `BAKA_FRAME_TRACE`，在相同刷新率、曲目、输出路由和热状态下比较 profile 模式：大库进入/滚动、连续查询、大备份、完整歌词与暂停。分别记录 UI/raster p95、事件间隔、查询/分配/FFI 次数、堆峰值，再决定具体实施顺序。本轮没有安装 APK、设备播放/帧率/电量测量或 Apple 构建结果。

语义搜索返回 HTTP 401 后使用本地 rg。外部 Claude 按机器级规则完全跳过；Flutter 与 Rust 由本地原生子代理并行只读审查，报告合并复核。
