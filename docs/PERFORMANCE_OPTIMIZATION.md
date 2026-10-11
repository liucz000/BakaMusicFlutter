# 性能优化记录

## 2026-10-11：约束与排查范围

本轮以消除重复工作为目标，不降低封面分辨率、歌词排版／逐字效果、流动背景、模糊、转场或动画频率，不改变歌曲身份、队列所有权、进度保存频率和来源授权。主机算法／操作次数验证不等于真机帧率、功耗或启动时间证明。

源码排查涉及 Flutter 启动／工作区恢复、共享播放器／进度保存、歌词时钟／视口、流动背景／封面、共享歌单／SQLite、搜索惰性列表、本地列表／歌单、下载状态与 Rust 队列／曲库。既有歌词纹理复用、隐藏页面 TickerMode、背景暂停、后台解析和列表惰性构建继续保留；本轮不为未经测量的模块改写算法或增加全局无限缓存。Android／iOS 原生平台代码未修改；没有新 APK、真机、模拟器或 iOS 验证。

## 播放队列进度保存

原 `workspacePersist` 在每次两秒进度保存时，先克隆当前队列，再创建完整 Value 快照，随后为持久化投影重复复制曲目 JSON。数据量随队列增长，而且这段 Rust 调用位于 Flutter 的同步取快照路径。

- 新的 `Queue::stored` 直接借用曲目、歌词来源／偏移和封面覆盖记录进行序列化，不生成临时整队列 Value。
- 定期保存只更新当前草稿的进度。草稿内容仍由既有队列变更提交链路同步；普通变更的 checkpoint、失败原子性、两侧草稿、dirty 重试语义与写入顺序不变。
- 字段、标量 ID 和 JSON 字段顺序保持不变。新增逐字节投影对照，覆盖歌词来源／偏移、封面、随机／循环、当前下标与空队列；既有重启、草稿编辑、权限和播放完成测试继续通过。

主机 debug 对照：同一测试的 5000 首／30 次保存，包含序列化、解码与队列一致性断言，修改前 1346.5 ms，修改后 628.6 ms，单次测量约减少 53%。这不是手机 release 性能、峰值内存或帧率结论，不设置不稳定的墙钟时间断言。

复现：`cargo test --manifest-path rust/Cargo.toml -p baka-ffi persistence_large_queue_measurement --lib -- --nocapture`。

## 滚动中的当前歌曲定位与本地歌单

- 共享 CurrentTrackLocator 原来在每次滚动通知、按钮构建和定位时对整个列表 indexWhere。现按歌曲平台／原始标量 ID 缓存结果；每次父组件更新均失效，因此同一个可变列表的刷新、筛选和重排不会沿用旧位置。切换歌曲会重新解析，队列实际下标仍优先，缺失歌曲也缓存为未命中。不新增整库身份表或常驻曲目副本。
- 回归测量：50000 首、10 次拖动，整列表查找从修改前 21 次降到 1 次，并断言后续滚动不继续查找；刷新同一 List 后重新查找。既有变高行、远距离定位、过滤顺序、重复队列下标、自动隐藏和固定工具栏测试不变。
- 本地歌单概览及添加目标页面使用 indexed 的当前位置构建 AutoScrollTag，不再对每个歌单调用 indexOf，去掉整组卡片构建的二次查找。卡片、顺序、字母分段、点击／菜单、编辑器和导航效果不变。

`flutter test --no-pub test/current_track_locator_test.dart test/local_playlists_page_test.dart` 45 项通过；全量测试中的歌词性能、转场、预测返回及横竖屏／明暗回归没有新增失败。没有把无真机帧率数据的操作次数改善描述为保证零掉帧。

## 歌单概览的封面候选分页

共享 LibraryService 查找第一个有效封面时，原来每 32 条使用 OFFSET，深页需要先遍历并跳过前面的位置。现使用最后一条的 position／rowid_index 继续查询，借用既有 idx_pl_tracks 的位置范围，不更改数据库版本、索引或持久化格式。仍按 position、rowid_index 原顺序选择第一个有效封面，保留负位置、同位置并列、损坏 JSON、非字符串／空封面、空歌单和无封面歌单的行为。

新增 130 条负位置／并列候选的真实服务测试，覆盖多页末尾命中、页边界同位置命中和完全无封面；SQLite EXPLAIN QUERY PLAN 断言既有索引与 position 范围生效、没有临时排序。保持 32 条读取预算和不依赖 JSON1 的 Android 系统 SQLite 兼容边界。位置大量相同时仍需检查并列候选，不宣称所有异常分布均为恒定时间，也不把分页改动当成数据库事务快照。

`flutter test --no-pub test/library_artwork_pagination_test.dart test/playlist_import_storage_test.dart test/playlist_order_test.dart test/playlist_sync_test.dart test/playlist_isolate_test.dart` 16 项通过；导入、备份、排序、同步与后台解析结果保持原行为。

## 本轮验证与已知基线

- `cargo test --manifest-path rust/Cargo.toml --workspace --lib -- --test-threads=1`：设置 `NO_PROXY=127.0.0.1,localhost,::1` 后，六个 crate 合计 488 项通过、1 项既有 live 测试忽略。第一次未设置该变量的全 workspace 运行在 playlist_sync 前后停滞，终止测试进程后重跑完成。初次新增存储等价测试揭示 preserve_order 的字段顺序差异，已修正并通过逐字节对照。
- `cargo build --manifest-path rust/Cargo.toml -p baka-ffi` 成功，忽略的 Windows 测试 DLL 已更新；未开启 native-lyric-renderer。保留 video_download 中两项既有 unused 测试辅助函数警告。
- `flutter test --no-pub --concurrency=4 --reporter expanded`：1532 项通过、7 项失败。失败为 library_workspace_test 的 5 项、localization_test 的目录键缺失（“最近听过的歌曲”）和 lx_plugin_routing_test 的能力断言。把修改前 af8afe4 的 Dart／测试源码独立导出到临时目录，使用相同依赖与本轮 Windows 测试 DLL，对这三文件串行复测，15 项通过、相同 7 项失败。没有为清空失败列表修改不相关页面／翻译／插件行为。
- 全项目 `flutter analyze --no-pub` 只有 third_party/just_audio 的 7 条既有 use_super_parameters info，退出码为 1；变更 Dart 文件定向分析无问题。不能把全项目分析描述为零告警。
- verify-change／verify-quality 辅助脚本因用户目录 package.json 的 type=module 与 CommonJS require 不兼容而无法运行；改用原生测试、分析器、格式检查和手工 diff／授权边界审查，不声称辅助扫描通过。

## 后续测量门槛

下一轮需在 Android profile／release 实机记录冷启动、5000／50000 首滚动及 A–Z、歌词与流动背景同时运行、后台保存的 frame timing 和内存／功耗。未测量前，不提高全局图片缓存、降低效果或把本轮局部改善称作全项目性能已经优化完毕。现有 P0 真机发布验收仍未闭合。
