# 导入歌单手动同步

## 入口与规则

- 通过插件导入并保存的歌单记住插件身份及原始链接/ID。音乐库歌单卡片的「更多」、鼠标右键、触屏长按菜单提供「同步歌单」。同步中禁用重复操作。
- 同步重新调用该插件的 `importMusicSheet(input)`，不绕开插件抓取服务端数据。
- 按 `(platform, String(id))` 去重；数字 42 和字符串 "42" 属于同一首，同 ID 的不同平台歌曲分别保留。插件返回的原始 ID 标量类型保存在歌曲 JSON 中。
- 保存每首歌曲的手动标记和来源集合。来源删除歌曲时，只删除不再被任何来源引用、且未手动保留的歌曲；手动再次添加已有歌曲会将它标记为手动保留，不产生重复行。
- 全部来源获取成功后在同一 SQLite 事务中应用差异。插件错误、缺失/停用、配置变化、明确的分页未完成、无效歌曲或歌单已删除时，不应用本轮变更。
- 插件返回合法空列表表示来源已清空；首次导入空歌单仍提示错误。插件应返回完整快照；静默返回部分列表且没有任何不完整标记的情况仍依赖插件自身契约。
- 保留已有本地歌曲顺序，新歌曲按返回顺序插入顶部；同步不覆盖用户的歌单名称、封面及自定义排序。打开的详情页收到刷新通知，保留 State 和排序/筛选设置。

## 实现与性能

参考桌面端 `f08eb71`（来源及归属）和 `56dde57`（增量及调度），不是该仓库 HEAD 的构建/合并提交。

- Rust `baka-core::playlist_sync` 负责身份校验、去重、来源归属、增删改计划；调用通过现有 FFI 工作 isolate 执行。Flutter 仅编排插件调用、SQLite 持久化和 UI。
- 哈希索引避免逐曲扫描，存量曲目位置保持稳定，仅写入变动行；语义 JSON 相等时保留原始存储字节，完全相同的刷新没有 SQLite 写入。
- 请求按歌单合并；跨歌单的相同来源/插件上下文请求也合并。最多 3 个不同插件并行，同一插件串行，队列最多 200 个来源。没有常驻歌曲快照缓存，每次手动同步均请求插件。
- 原生导入请求设 120 秒超时。插件上下文版本在变更开始时递增，即使变更失败回滚，也丢弃此前的过时同步结果。
- 网络请求在事务外执行；应用时重新读取当前歌曲和来源，保留期间的手动编辑，防止删除后的歌单被复活。
- SQLite schema 5 为旧曲目补充 `manual=1` / `source_keys=[]`，不猜测历史归属。备份升级为 v4，保留来源和归属，继续读取 v3/v2/MusicFree v1。每个恢复歌单的元数据、歌曲和归属作为一个事务提交。

## 兼容边界

- 未记录来源的旧歌单不显示同步入口。使用原链接/ID重新导入同一歌单可补记来源；历史歌曲保守保留为手动歌曲。
- 导入桌面 v4 备份时保留来源字段，但桌面插件 hash 与 Flutter 插件 ID 不保证一致；不自动猜测替换插件。未匹配的来源会明确提示插件缺失。
- 本次没有移植桌面端的可选 `knownVersion/notModified` 缓存协议，也不强制跟随远端重排存量歌曲。普通完整快照插件无需升级。
- 本次验证为 Windows 主机 Rust/Flutter 测试，不作为 Android/iOS 真机或在线提供方证明。打包需重新编译对应平台 Rust 库；不提交本地主机 DLL、生成缓存或设备资料。

## 验证

- `cargo test -p baka-core playlist_sync --manifest-path rust/Cargo.toml`：7 项通过；覆盖多来源、去重、手动保留、无变化、非法归属、稳定位置以及 50,000 曲目无变化计划。
- `cargo test -p baka-ffi music_input --manifest-path rust/Cargo.toml`：4 项通过；在线 QQ 测试按已有配置忽略 1 项。
- `cargo build -p baka-ffi --manifest-path rust/Cargo.toml`：通过，默认特性，不启用归档歌词纹理渲染器。
- Flutter 集成覆盖同步成功/失败、重复请求、手动保留、备份往返和回滚、旧库迁移、删除竞态、调度上限、右键/长按入口、详情刷新。5,000 曲目通过 SQL 触发器检查无变化零写入，单曲新增仅 INSERT 一行。

### 本次最终结果（2026-09-20）

- 12 个相关 Flutter 测试文件合并运行：69 项通过。命令：
  `flutter test --no-pub test/library_playlist_actions_test.dart test/playlist_sync_test.dart test/playlist_sync_migration_test.dart test/playlist_import_storage_test.dart test/playlist_order_test.dart test/playlist_isolate_test.dart test/music_input_test.dart test/backup_v3_test.dart test/collection_sort_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`。
- 对本次改动的 12 个 Dart 源码/测试文件运行 `flutter analyze --no-pub`：零问题；`git diff --check` 通过。
- 额外运行 `library_workspace_test.dart`：3 项通过、2 项失败。在所有已修改的受跟踪文件临时恢复至 HEAD 后重跑，得到相同的两个失败（随后完整恢复本次改动）：英文大字号测试找不到 `navigation-rail-2`；播放器/MV 测试缺少 `DownloadService.open()` 初始化。此提交不混入这两个已有测试环境问题的修复。
- 本地详细日志位于忽略的 `build/playlist-sync-regression.log`、`build/playlist-sync-workspace-test.log` 和 `build/playlist-sync-workspace-baseline.log`，不提交构建产物。

### 工作区测试后续修复

- 修复 `library_workspace_test.dart` 的测试环境，不修改生产布局或移除断言：大字号/竖向折叠屏的可用窗口会选择底部导航，测试操作按实际侧栏、底栏或导航菜单切换音乐库，而非固定查找侧栏 key。
- 播放器/MV 操作菜单依赖下载服务；夹具按正常启动链初始化 `DownloadService` 和 `QualityResolver`，下载目录放入测试临时目录，并在测试结束后清理。
- 原先失败的英文折叠屏用例、播放器/MV 根导航器用例均通过；工作区单文件 5/5 通过，`flutter analyze --no-pub test/library_workspace_test.dart` 零问题。
- 将工作区文件加入上面的 12 文件回归命令，合并运行 13 个测试文件：74/74 通过，包含三项必跑导航转场测试文件；日志 `build/workspace-fix-regression.log`。

### QQ 同步数量误判修复

- `worksNum` 是来源展示总数，不是完整性校验字段。QQ 分页按来源槽位推进，接口可能省略歌曲，插件也会去重，因此合法完整快照的有效歌曲数可能更少。移除 `worksNum > musicList.length` 的错误拒绝条件；继续校验 `hasMore=true` / `isEnd=false`、列表类型及歌曲 ID。
- 用用户提供的 `baka-plugins/plugins/qq.js`、歌单 `2784566436` 实际执行 Rust 同步入口（`sync=true`）：成功，来源总数 1930、有效歌曲 1917。此为本次在线主机测试结果，数量可能随服务端变化，不表示手机端设备验证。
- 验证：`cargo test -p baka-ffi music_input --manifest-path rust/Cargo.toml`，4 项通过；设置 `BAKA_QQ_PLUGIN` 后执行 `cargo test -p baka-ffi live_qq_large_import_uses_plugin_only --manifest-path rust/Cargo.toml -- --ignored --nocapture`，在线测试 1 项通过。
- 重新构建主机 Rust 库后运行 `flutter test --no-pub test/playlist_sync_test.dart test/music_input_test.dart test/playlist_import_storage_test.dart`：14 项通过。同步夹具持续返回偏大的展示总数，覆盖无变化、增删、去重、手动保留及空快照。相关 Dart 静态检查通过。
- 修复位于 Rust 库，已安装的移动端应用需重新构建并安装包含新库的版本，Flutter 热重载本身不会更新原生库。
