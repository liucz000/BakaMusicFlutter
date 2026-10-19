# 搜索与大歌单 UI 联调（2026-09-08）

## 2026-10-19：歌曲菜单在列表更新后移除错误曲目

复现了导入/保存歌单同步时的菜单竞态：菜单打开后列表重新排序，原回调使用旧下标查询当前列表，可能移除另一首歌；同步后列表缩短时会下标越界，操作失败。行构建时现在捕获具体 `Track`，菜单显示与移除共用该对象；移除完成后仅在页面仍挂载时重新加载。

`collection_track_actions_test.dart` 覆盖菜单打开后重排、目标已被同步移除、异步移除期间离页。前两项在修复前分别出现目标错误和未调用移除，修复后 3 项通过。

最终验证：使用 `D:/flutter/bin/flutter.bat test --no-pub --concurrency=1` 分组运行本节和下一节测试文件，并补充 `track_identity_menu_test.dart`、`local_collection_detail_test.dart`，累计 9 个文件、56 项功能测试通过，2 项手动计时默认跳过。修改的 3 个 Dart 文件定向 analyze、format、diff 检查通过；未做真机验证。

## 2026-10-19：排序偏好被迟到分页覆盖

补充排查复现了排序持久化竞态：在线歌单选择名称/歌手排序时等待下一页，期间改选默认、倒序、自定义或另一种字母排序，旧请求完成后仍保存先前选项；离页重进并重新选择也会被旧页面覆盖。分页现在独立继续，选择发生时立即保存偏好，迟到的加载不再写入排序方式（`9e821c9`）。

新增 `collection_sort_race_test.dart`，使用真实 Rust 插件及可控的分页许可延迟，覆盖上述 5 种操作并核验持久化重读、重新进入。5 项在修复前均于保存值断言失败，修复后通过。

验证：`D:/flutter/bin/flutter.bat test --no-pub --concurrency=1` 分组执行 `collection_sort_race_test.dart`、`collection_sort_test.dart`、`large_playlist_loading_test.dart`、`discovery_and_large_collection_test.dart`、`collection_track_filter_test.dart`、`workspace_collection_pages_test.dart`，合计 30 项通过，2 项手动计时默认跳过；两个修改的 Dart 文件定向 analyze、format、diff 检查通过。6000 首连续 20 帧滚动仍为 0 次缓存行重建。本次只调整异步加载与偏好保存的关系，未做设备验证。

## 2026-10-19：6000 首在线歌单进入与滚动

本次针对在线歌曲组成的导入、已保存歌单及收藏详情；继续使用同一 `CollectionPage` / `CollectionView`，不缩减曲目、画质、动效或可用操作。

- 定位到 `SliverLayoutBuilder` 随滚动约束变化重新创建歌曲 delegate；它实际不使用约束。改为 `KeyedSubtree` 保留同一个歌曲 sliver 与行实例，字母栏仍读取真实绘制区域。旧版 6000 首测试只覆盖首屏惰性构建，未检查已缓存行的逐帧重建。
- 通用插件调用在执行 FFI 的同一 worker 中解码响应 JSON，再校验原工作区许可。集合结果整理也在静态 worker 入口中执行，避免捕获页面或 bridge 的不可传输状态。
- 导入预览打开歌单时，按 256 首一批把原插件字段传给后台转换，限制 `Isolate.run` 在调用方复制输入的单次工作量；不截断完整列表，保留 number/string ID、原始字段及顺序。
- 超过 256 首的自定义排序恢复通过后台调用原 Rust 排序，只传歌曲身份并返回下标，复用原 `Track` 对象。缓存当前数据版本的排序结果，筛选、退出编辑不重新整理整张歌单；加载、刷新、排序变化和离页使过期结果失效。拖动仍同步提交 Rust 返回结果，并复用它，确保放手动画立即看到新顺序。
- SQLite 收藏/歌单读取只投影 `platform` / `track_json`，减少通道传输；查询、排序、完整快照及持久化格式保持不变。没有采用会延长总等待时间的分页读事务。

Windows 主机、Flutter 3.47.7 / Dart 3.13.5、测试 debug 模式：

| 对照场景 | 修改前 | 修改后 |
| --- | --- | --- |
| 6000 首，20 个连续滚动帧中已缓存行的重复构建 | 340 次 | 0 次 |
| 6000 首自定义顺序恢复：主 isolate 最大事件间隔，5 次中位数 | 同进程同步参考 28.938 ms | worker 2.327 ms |
| 6000 首导入转换：主 isolate 最大事件间隔，5 次中位数 | 同进程同步参考 6.768 ms | 分批 worker 4.572 ms |

事件间隔以 1 ms Timer 观测，包含线程调度和 GC，不能当作 Flutter frame timing；不设置墙钟耗时通过阈值。自定义恢复总耗时的同进程中位数为 28.962→23.452 ms；导入转换总耗时 6.796→26.787 ms，以额外异步调度换取更短的连续占用。插件/SQLite总加载延迟受样本与主机波动影响，不声明固定提速比例。

新增 `large_playlist_loading_test.dart` 覆盖 6000 首真实 SQLite 歌单/收藏、真实 Rust 插件返回、正式导入预览→详情→返回、默认/自定义顺序、原始 scalar ID 与私有字段、真实歌曲行复用、筛选拖动、迟到排序和离页；`native_alphabetic_order_test.dart` 以不可跨 isolate 的原始字段证明后台排序只传身份且保留原对象。`discovery_and_large_collection_test.dart` 将惰性场景扩到 6000 首并增加上述重复构建回归。

验证：20 个测试文件累计 134 个功能用例通过，两个手动计时默认跳过；包含收藏/导入/排序/搜索/字母导航、共享本地详情、横竖屏/大字体，以及 `app_page_transitions_test.dart`、`secondary_navigation_test.dart`、`adaptive_detail_workspace_transition_test.dart`。首次扩展运行暴露 4 项旧空态断言，单独以 `ac8eef6` 同步当前文案与按钮图标查找范围，相关 10 项复测通过。修改的 10 个 Dart 文件定向 analyze 无问题。

相关测试文件：`large_playlist_loading_test`、`discovery_and_large_collection_test`、`collection_sort_test`、`collection_track_filter_test`、`collection_alphabetic_scope_test`、`collection_header_layout_test`、`collection_orientation_regression_test`、`native_alphabetic_order_test`、`current_track_locator_test`、`local_collection_detail_test`、`local_collection_stability_test`、`music_input_test`、`playlist_isolate_test`、`playlist_import_storage_test`、`library_playlist_actions_test`、`workspace_collection_pages_test`、`workspace_discovery_pages_test`，以及上述三组导航测试。使用 `D:/flutter/bin/flutter.bat test --no-pub --concurrency=1` 分组运行。通用校验 skill 脚本未实现 Dart 扫描，不将其零发现作为 Dart 质量/安全证明；本次以 analyzer、功能回归及原许可/FFI内存释放/SQL参数化的代码检查为准。

计时复现：`D:/flutter/bin/flutter.bat test --no-pub --concurrency=1 --dart-define=BAKA_LARGE_PLAYLIST_BENCHMARK=true test/large_playlist_loading_test.dart`。

本轮未连接 Android 设备，未生成 APK，未做真机 Profile/Release 帧率、内存或实际网络歌单验证；主机手势回归不是 iOS/Android 设备证明。源码/主机优化已完成，6000 首真实插件歌单在设备上的进入、连续滚动、搜索及歌曲定位仍须复核。

## 功能
- 搜索采用插件 `supportedSearchType` 能力，映射 music / album / artist / musicSheet；不支持的分类禁用。
- 搜索历史保存在 search.history.v1。热搜只调用插件导出的 getHotSearch / getHotSearches / getHotSearchList / getHotSearchWords / hotSearch，支持字符串列表及 data/list/hots 等容器。无接口时显示空状态，不内置热词。
- 搜索结果显示每首歌曲实际声明的最高音质，徽标封顶 HR；未声明音质不显示徽标。
- 专辑、歌单及作者作品详情共用顶部封面、异步取色渐变和懒加载列表；支持分页、重试、过滤和排序。
- 插件管理区分普通插件与 LX，保留导入、更新、启停、变量、日志和删除。

## 性能处理
- 移除歌曲 Column 全量构建，使用 SliverList.builder。
- 收藏判断使用集合索引；批量加入歌单使用数据库事务。
- 大量曲目 JSON 转换和播放队列持久化编码移到 isolate。
- 封面字节缓存限制为 72 项 / 24 MiB；网络响应超时 20 秒。

## 验证
- flutter analyze：通过。
- Flutter 全量测试 105 项通过，包含搜索页 Material 容器回归测试。
- 750 / 3000 首 widget 测试：初次构建少于 25 行，滚动新增少于 40 行。
- ADB 127.0.0.1:5559：实际通过 URL 导入临时 fixture 插件，热搜由其接口返回，验证四类搜索、HR 徽标、750 首歌单 / 专辑 / 作者详情；连续 8 次滑动到第 48–55 首，界面继续响应。
- artifacts 下保存搜索、插件管理、750 首详情截图。fixture 仅用于调试，不打包为内置插件。
- 本次设备使用 debug 构建。gfxinfo 记录仅供排错，不等同 Flutter raster/UI 帧耗时，不据此宣称 release 帧率或全部第三方插件兼容。

