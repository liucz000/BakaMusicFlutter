# 实时玻璃底栏与发现首页

参考 `D:/Github/Android/miuix` 当前提交 `91301e89`。交互来源为示例工程的 `LiquidGlassNavigationBar.kt` 和 `DampedDragAnimation.kt`；Apache-2.0 许可证见 `third_party/compose-miuix-LICENSE.txt`。

## 当前实现

- 双胶囊64dp等高，32dp圆角，8dp间隔，16dp外边距，最大宽度520dp。导航四入口：首页、搜索、音乐库、设置。
- 背景使用 Flutter 合成器 BackdropFilter 实时模糊，辅以低强度 Miuix Bloom 高光。已删除导致文字扭曲、滚动滞后的快照透镜与全屏 toImage 路径。当前视觉不是 Compose 原版的完整光学透镜。
- 胶囊按压从56dp弹性放大到78dp，指针跟随、松手吸附，取消回原位。拖动位置直接跟手，松手吸附 spring(阻尼比1,刚度1000)，横/纵缩放 spring(0.6/0.7,250)，与原版交互参数一致。支持RTL、语义点击、键盘，减少动态效果时跳过缩放。
- RetainedTabView 对包含独立顶栏的完整页面做460ms水平过渡，连续切页从当前位移接续，不叠加半透明文字。保留各页状态，隐藏页暂停Ticker；减少动态效果时直接切换。
- 首页调用插件 getRecommendSheetTags/getRecommendSheetsByTag、getTopLists/getTopListDetail，支持独立加载、错误重试、超时和插件切换的过期响应保护。
- 歌单搜索兼容 sheet/musicSheet 能力声明与调用参数。榜单使用专属详情入口，歌单使用getMusicSheetInfo。

## 验证

`test/dock_motion_test.dart`：按压放大、拖动预览与松手提交、取消回位、切页中间帧与连续切页、输入状态保持、仅背景变化时玻璃像素实时变化。

- 播放器底部歌词按钮改为独立 `LyricsToggleButton`，直接写入 `_lyricsOverride` 并触发 PageView 动画；封面页点击可进入歌词页，滑动仍同步按钮状态。
