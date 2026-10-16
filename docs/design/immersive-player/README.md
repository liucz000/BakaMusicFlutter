# 沉浸式封面播放页方案预览

双击 `index.html`，无需构建或联网。四案对比与单案预览支持窄屏布局。

- 01 浮层顶栏：保留现有顶部入口。
- 02 海报封面：歌曲菜单下沉，推荐方案。
- 03 杂志交叠：信息与封面下缘交叠。
- 04 双态沉浸：按钮切换安静状态，点击封面恢复。

可试用设置、字号、对齐、背景配色、收藏、播放状态、进度和歌词视图。其他按钮仅提供交互示意；不连接播放服务，不实现真实歌词同步或自动取色。上传图片只在当前浏览器内预览。没有改变 Flutter 生产代码。

封面：Unsplash 海岸摄影，来源 `https://images.unsplash.com/photo-1518837695005-2083093ee35b`，本地文件 `cover.jpg`。歌曲、歌手与歌词为虚构示例。

## Flutter 实现决策

- 采用方案二的全宽海报封面和下缘融合，不增加独立设置图标。
- 经典封面仍点击顶部“正在播放”打开设置，弹层位置不变。
- 沉浸式封面点击歌名打开设置，提供提示与无障碍按钮语义；不依赖隐藏的长按手势。
- 封面样式与背景偏好分开保存，升级默认保留经典封面。在线和本地工作区共用同一偏好及播放器。
- “封面样式”位于歌词设置卡片内，也可在设置的播放页外观卡片选择。
- 竖屏封面延伸至状态栏背后，收起按钮遵守安全区；横屏保留左右分栏，封面铺入左侧区域。
- 封面页歌词预览使用现有 Rust 时间线的主唱分组位置；完整歌词分页与滚动状态保留。小屏和大字体优先保证核心播放操作，允许滚动歌曲信息。
- 迷你歌词使用共享的上移淡入淡出切句；正文与副行预留稳定空间，短屏将播放控制固定在下方。实现与验证见 [迷你歌词设计](../MINI_LYRICS.md)。
- 方形封面不拉伸，顶部对齐，下缘融合现有背景；使用共享图片缓存与本地图片授权规则。缺图沿用原有占位。

验证范围：偏好独立持久化、保存失败重试、多语言大字体、经典/沉浸入口、在线/本地切换、横竖屏和分页由主机测试覆盖。主机截图不是设备证据；真机视觉、手势与状态栏验收仍待完成。

### 2026-10-10 主机验证

- 相关回归命令：`flutter test --no-pub test/player_cover_preferences_test.dart test/player_appearance_settings_test.dart test/player_appearance_page_test.dart test/lyric_display_settings_test.dart test/ui_layout_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --timeout 60s`，135 项通过。
- 修改的播放器、设置组件与相关测试运行 `flutter analyze --no-pub`，无问题。
- 使用本地海岸图片与系统字体额外运行 `cover switches keep classic header and immersive song settings: false`，检查主机生成的沉浸式封面截图。确认全宽图片、下缘渐变、顶部收起与歌名/收藏/菜单位置；截图未纳入仓库，不作为设备验收。
- HTML 推荐方案同步为点击歌名打开设置；保留其他方案作为设计对照。
