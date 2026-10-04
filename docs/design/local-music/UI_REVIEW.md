# 本地音乐产品体验审查

更新：2026-10-04。按 PRODUCT_DELIVERY_PLAN.md 工作包 2 执行；本轮是源码对照、首页修正与主机验证，不是完整设备验收。

## 证据范围

Baka 以当前源码和共享在线 AppShell 为样式基准。Halcyon 本地检出版本为 `372524e2`，本轮读取源码，未运行 Halcyon，因此下表的参考行为是源码观察，不是截图/动效实测。Baka 主机截图位于忽略目录 artifacts/local-ui-redesign/product-home；使用 Windows msyh.ttc 与 Flutter MaterialIcons 字体。部分标题/艺术家说明有缺字，字体效果不能算已验证，必须在 Android 发行字体上核对。

## 首轮对照与差异

| 用户流程 | 对照证据 | 当前发现与处置 | 验收状态 |
|---|---|---|---|
| 听听→选歌 | Halcyon `ui/home/DashboardHomeScreen.kt` 的 recent 分支：CompactRecentSongRow 点击调用 playSongUncategorized，按设置打开播放器；Baka 在线 `features/search/search_page.dart` 的歌曲行点击调用 _play | Baka 听听的每个预览歌曲点击原来都打开曲库。现改为点整行或独立播放按钮播放该首本地音乐；保持独立浏览曲库入口，不自动跳页 | 回调身份、离线失败/重试、等待期间撤销、布局与点击主机验证通过；实际出声/后台待设备验证 |
| 听听首屏层级 | 原版 AppShell 共享 WorkspacePageScaffold、导航与播放器；Halcyon 首页将 SectionTitle 与 CompactRecentSongRow 用于歌曲内容区 | 有音乐时仍显示大型占位封面和欢迎卡片，歌曲内容被推低。现保留首次空库引导，有曲库时取消装饰占位、降低标题与间距、缩小卡片；继续复用 BakaCard 和 MusicTrackRow | 主机明暗/390×844、844×390、200% 字体已渲染并检查；字体缺字及设备效果待验证 |
| 曲库→搜索/分类/来源 | Baka `local_music_view.dart` 包含分类入口、来源与导入、LocalSourceBrowser 和 LocalTrackList；在线 `library_page.dart` 使用共享 BakaCard，`search_page.dart` 提供歌曲直接播放 | 目前源码确认功能入口存在，尚未完成同一真实曲库下的全流程视觉比较；来源管理与日常找歌的内容优先级需要进一步检查 | 待完整流程渲染/操作验证，不能仅凭入口存在标完成 |
| 歌单→详情/播放/整理 | Baka `local_playlists_page.dart` 共享卡片、详情、整单替换确认；Halcyon `ui/playlist/PlaylistComponents.kt` 的整行点击规则已有历史落地记录 | 本轮未改歌单；需核对选歌、取消替换、空歌单、离线歌曲及读屏/大字体的整条路径 | 既有实现与回归不代替本轮整体体验验收，待验证 |
| 设置→曲库/外观/关于 | 本地 `local_settings_page.dart` 共享 BakaCard、AppearancePreferences、WorkspacePreferences 与 AboutPage；在线原版共享设置模块 | 沿用同一设计体系，仍需验证本地曲库/播放选项覆盖和用户理解；不新增实验性设置页 | 源码复用确认，整体产品覆盖待审查 |
| 选歌→播放器→收藏→重启 | 两侧沿用 PlayerService 与共享播放器；本地身份/队列由原生服务约束 | 本次首页播放沿用原有本地单曲 playQueue 行为，不新增队列排序或复制音乐，不把回调测试当作播放器出声或重启恢复证明 | 全链路与设备验证待完成 |

## 首页修正的行为约束

- 预览保留 trackId 与 assetId，不以标题或路径建立另一份歌曲身份。真实 URI、元数据、资产可用性及队列仍由既有 Rust/播放器链处理。
- 发起播放前读取来源状态；离线/撤销失败给出可重试提示，不能复制音乐作为回退。
- 捕获原页面播放意图和库读取代际；来源检查返回时若已切页、换来源/会话或卸载，不派发旧播放。忙碌期间禁用重复操作。
- 生产回调直接使用已打开的对应 LocalMusicSession，避免为点击重复打开另一个会话；不自动推入新播放器路由。
- 不把当前四个曲库预览称为“最近播放/最近添加”，因为它们不是历史或时间排序结果。Halcyon 的 recent 策略不以误标签方式照搬。

## 后续收尾清单

1. 使用同一真实音乐样本分别走本地与在线对应页面，补充曲库、搜索、分类详情、歌单、播放器和设置的整体渲染/操作证据；记录具体差异再修正。
2. 核对首页搜索入口目前仅切到曲库，是否需要把查找动作直接落到搜索控件；同时检查多来源发现与失联提示，避免将来源管理当作整个曲库体验。
3. Android 字体、壁纸、读屏、横屏及播放器实际出声/后台/重启验证；主机 fixture 无法证明这些完成。
4. 保持 P0 范围，不加入 Halcyon AI/远程入口或 P1 推荐/高级布局功能。
