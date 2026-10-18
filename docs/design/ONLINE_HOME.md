# 在线首页与分类发现

日期：2026-10-18。范围：同一 BakaMusic 应用的在线工作区，不修改本地入口、在线解锁、启动工作区偏好或播放队列策略。

## 设计

- 面向日常听歌与发现新音乐：以真实歌单封面为视觉重心，延续现有 Miuix 配色、壁纸、圆角、播放器与详情导航，不添加虚构的私人 FM、每日推荐或播放量。
- 纵向内容为「发现 → 当次分类的首张歌单主视觉 → 精选歌单 → 此刻热榜」。主视觉仅打开歌单，不自动播放。没有内容时展示插件能力与重试入口，不制造数据。
- 歌单横滑最多预览 12 张；榜单最多预览 6 项，栏目右侧「更多」进入完整页，不把几十个榜单全部堆在首页。
- 分类条显示当前分类与置顶分类；「全部分类」打开可滚动的分组选择面板，包含默认推荐。切换分类只加载歌单，不重复请求榜单。
- 完整歌单页使用惰性自适应网格，提供明确的「加载更多」及结束状态；失败保留已经加载的数据并重试相同页码。重复页按原始 ID 去重，空页或全重复页终止追加。
- 完整榜单页保留插件分组，可选择全部或单组；不把榜单位置编号解释为其中歌曲的排名。榜单详情继续携带 `_discoveryTopList`，走原有 `getTopListDetail`。
- 横屏短窗口省略主视觉，保留横滑封面与纵向浏览。旋转保持原卡片相对滚动位置。大字体使用精简主视觉，避免窄屏营销文案占据整屏。
- 次级页面使用 `AdaptivePageRoute`，继续使用共享 `CollectionPage` 与浮动播放器。没有新的全局工作区切换入口。

## 参考项目与证据边界

以下仅为本地源码阅读；未声称启动、截图或真机验证这些参考应用。版本为阅读时的 Git HEAD，工作区可能包含其维护者尚未提交的修改。

| 项目 | HEAD | 源码路径与借鉴点 |
| --- | --- | --- |
| RawS-Music | `7ebec7a` | `core/ui/src/main/kotlin/com/rawsmusic/core/ui/scene/pages/HomePage.kt`：封面优先的首页视觉与纵向留白，不移植其本地播放业务 |
| CyreneMusic | `8a5633f` | `lib/pages/home_page/hero_section.dart`、`bento_playlist_grid.dart`、`mobile_playlist_grid.dart`：主次封面层级、宽窄布局与歌单网格，不伪装具有其账户推荐能力 |
| MusicFree | `4e07936` | `src/pages/recommendSheets/components/body/sheetBody.tsx`：当前／置顶分类与分组面板；`src/pages/topList/components/topListBody.tsx`：保留平台榜单浏览职责 |
| BakaMusic 桌面端 | `78ead51` | `src/renderer/pages/main-page/views/recommend-sheets-view/components/Body/index.tsx`：合并置顶／分组分类、会话内保持选择、随机时避开上一个分类 |

## 实现边界

- Rust `baka-ffi/src/discovery.rs` 负责分类规范化、原始字符串／数值 ID 保留、候选去重与随机选择；通过现有 JSON ABI 的 `__discoveryTags` 调用，无新增导出符号或 JS 应用逻辑。
- Flutter `PluginDiscovery` 是插件协议适配层；分类会话按当前 `RustBridge` 和稳定插件 ID 缓存，与页面生命周期分离。手动分类只影响当次会话；`home.randomTag.v1.<plugin-id>` 仅保存最近一次启动随机结果，用于下次避重，不覆盖 `home.platform.v1`。
- 无分类接口时直接使用默认推荐；空分类列表由 Rust 返回默认分类。只有一个分类时允许再次选中它。分类刷新失败保留重试入口，不偷偷换到其他分类。
- UI 请求捕获 `WorkspacePageRequests`，跨异步等待校验工作区与请求代次；平台／分类切换后丢弃旧结果。本地工作区不发起新的在线请求；恢复在线后才重新加载。
- 推荐标签只使用插件给出的名称；应用文案补齐简体、繁体与英文。封面继续使用共享 `TrackArtwork` 缓存与来源解析。

## 验证

本提交的验证记录如下。Widget 测试是宿主机夹具验证，不等于真实插件网络或 Android/iOS 真机体验；未宣称运行上述参考应用。尚待真机验证：真实封面网络加载、系统返回手势、浮动播放器与壁纸的实际合成效果。

- 原生：`cargo test -p baka-ffi discovery::tests --lib`（从 `rust/` 执行，使用项目固定 Rust 1.99.0）；2 项分类规则测试通过，宿主机 `cargo build -p baka-ffi` 通过，测试使用重新构建的 DLL。
- Flutter 使用 `D:\flutter`；`flutter analyze lib/features/home lib/services/plugin_discovery.dart lib/l10n test/home_discovery_redesign_test.dart test/home_landscape_test.dart test/workspace_discovery_pages_test.dart` 通过。
- `flutter test test/home_discovery_redesign_test.dart test/home_platform_test.dart test/home_landscape_test.dart test/home_discovery_dock_test.dart test/workspace_discovery_pages_test.dart test/localization_test.dart --reporter expanded`：42 项通过，包含分组分类、启动避重／会话缓存、手动分类、分页／刷新失败后重试同页、过期分类响应、大字体、明暗主题、次级页自己的壁纸作用域及三语言目录覆盖。横屏夹具改为有界等待异步加载完成，不再假设固定 60ms 足够。
- `flutter test test/home_platform_test.dart test/home_landscape_test.dart test/home_discovery_dock_test.dart test/workspace_discovery_pages_test.dart test/workspace_page_requests_test.dart test/app_page_transitions_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded`：40 项通过。共享导航与工作区测试覆盖保留底图、嵌套返回、预测返回、iOS 取消／完成手势等已有回归条件；不等于设备证据。
- `flutter test test/secondary_navigation_test.dart --timeout 90s --reporter expanded`：独立运行 1 项通过。首次混合运行在该文件 teardown 阶段未退出，已停止并独立复跑；未改动该测试，也未把中断批次算为通过。
- 最终共享导航复跑：`flutter test test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --concurrency=1 --timeout 90s --reporter expanded`：24 项通过。
- 可选布局预览：`flutter test test/home_discovery_redesign_test.dart --dart-define=HOME_PREVIEWS=true` 输出到忽略目录 `artifacts/home-redesign/`；使用夹具数据，不作为真实平台截图。
