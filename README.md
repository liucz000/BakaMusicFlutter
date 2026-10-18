> 插件体系更新：应用不再内置音源。请从 **设置 → 插件管理** 导入普通插件与 LX 音源。
> 插件持久化、LX 适配、12 档音质、构建方法与兼容边界见 [插件移植说明](docs/PLUGIN_PORT.md)。

“搜索歌词”支持只声明 `lyric` 的歌词专用插件，并继续兼容既有单曲歌词来源；歌词来源选择与普通搜索相互独立。详见 [插件顺序与搜索](docs/plugin-order-and-search.md)。

配套订阅插件、四份 Vkey 独立插件及 `汽水音乐/汽水3.2.9.js` 已接入搜索页热搜，更新或重新导入插件即可使用；各平台接口、回归命令与验证边界见 [热搜插件接入](docs/plugin-order-and-search.md#hot-search-plugins-2026-10-18)。

插件管理右上角的 **批量管理** 支持勾选插件、全选当前分类和跨分类选择；可批量更新或确认后批量删除。更新会跳过没有在线地址的本地插件并汇总成功、失败和跳过数量，失败项保留勾选便于重试。删除保留已收藏歌曲。

# baka_music

跨平台音乐播放器，界面使用 Flutter，歌词、插件宿主、代理与关键解析逻辑使用 Rust。

不降低视觉效果的性能排查、优化对照和验证边界见 [性能优化记录](docs/PERFORMANCE_OPTIMIZATION.md)。

开发使用 Flutter 3.47.7 / Dart 3.13.5 和固定 Rust 1.99.0；Android 播放链使用 Media3 1.11.1。完整依赖复核、已升级项与尚需大版本迁移的组件见 [依赖升级记录](docs/DEPENDENCY_UPGRADE.md)。

Windows Android 构建入口在编译 Rust 前检查实际 Flutter/Dart 版本；依次选择显式 `build-release.ps1 -FlutterSdk` 参数、`BAKA_FLUTTER_SDK`、`android/local.properties` 的 `flutter.sdk`、PATH。多个 SDK 并存时可设置 `$env:BAKA_FLUTTER_SDK='你的 Flutter SDK 根目录'`；批处理 `scripts/build-arm64-v8a.bat` 同样使用该环境变量，不再绕过项目 SDK 配置调用旧 PATH 版本。旧 SDK 会提前报错，不会降低项目 SDK 约束或改动其他项目的 Flutter 安装。

## 在线首页

在线首页以封面主视觉、精选歌单和此刻热榜组织内容。歌单分类可手动选择；每次冷启动后首次进入在线首页，会从当前插件的分类中随机选一个，有多个分类时避开上一次启动的随机分类。切换标签页、刷新、旋转屏幕、进入详情或在平台间往返，不会重新随机；停留在本地工作区时不预取在线分类。

首页最多预览 12 张歌单和 6 个榜单。「更多」进入完整歌单／榜单页：歌单支持按分类分页浏览，榜单保留插件提供的分组。点击封面进入原有共享详情页，不会自动播放或替换队列。没有分类能力的插件继续使用默认推荐；完整分类与榜单数量取决于插件实际返回的数据。

设计参考、实现边界和验证记录见 [在线首页设计](docs/design/ONLINE_HOME.md)。

## 点歌与播放队列

Android / iOS 可在「设置 → 播放」开启「播放页保持亮屏」（默认关闭）。停留在封面或歌词播放页时不自动息屏，暂停歌曲也可继续查看；离开播放页或切到后台后恢复正常息屏。本地与在线音乐共用此设置，开启会增加耗电。

播放页长歌名采用首尾衔接的单向循环滚动，首次短暂停留后平滑起步，两侧柔和渐隐；短歌名保持静止，开启系统「减少动态效果」时使用单行省略显示。

「设置 → 播放 → 播放页隐藏状态栏」默认关闭。开启后，播放页隐藏顶部时间、电量等信息，底部系统导航仍可使用；离开播放页后恢复。本地与在线音乐共用，和保持亮屏独立设置。两项播放页屏幕开关连续排列在播放卡片底部，接在其他播放开关之后，不穿插在音质等选择项之间。

音质偏好行显示 `Master` 等短名称，展开 Miuix 选择面板后显示完整音质名称；说明简化为「不可用时自动降级」。

在「设置 → 播放」中，音质偏好下方的「点击歌曲时」使用 Miuix 选择面板：

- **播放整个列表**（默认）：点击歌曲后，用所在列表替换播放队列。
- **仅加入并播放该歌曲**：保留已有队列，仅追加并播放点击的歌曲；歌曲已在队列时直接播放，不重复加入。

设置行外显「整个列表／仅此歌曲」，说明随选择显示「替换当前播放队列／保留队列，加入并播放」，选择面板保留完整选项名称。

设置会持久保存，对搜索、音乐库和歌单中的歌曲点击生效；「全部播放」和随机播放整个列表的按钮保持原有行为。

Android 普通安装默认先进入本地音乐。在「设置 → 关于 → BakaMusic」连续点击版本项 5 次并确认后，即可在「设置 → 工作区」自由切换本地与在线；确认后当前会话仍留在本地，后续默认在线启动，也可选择记住上次工作区。升级保留已保存的开启状态和启动偏好。Android 还提供本地/在线两份队列草稿，复用同一个队列面板。查看及整理保留的草稿不会切换当前播放；“播放这份队列”或点选草稿歌曲才明确采用，跨侧“下一首播放”提示实际加入的草稿。未解锁不显示在线草稿。普通 Android 默认入口已接入；完整升级/外部入口及真机发布验收尚未完成，详见 [工作区使用说明](docs/design/local-music/WORKSPACE_HELP.md) 和 [P0 进度](docs/design/local-music/P0_STATUS.md)。

本地歌单、我喜欢、专辑、艺术家和文件夹详情直接使用在线歌单详情页，提供同一个封面、工具栏、悬浮播放器和当前歌曲定位。歌曲列表和普通歌单沿用在线音乐库的共享行与卡片样式；收藏和加入歌单在歌曲更多菜单中。本地四页为「首页 / 音乐 / 音乐库 / 设置」：首页继续听、最近播放及专辑预览；音乐页找歌曲与分类；音乐库使用在线同一份我喜欢、历史、统计与歌单布局。音乐目录、重新扫描和来源切换集中在音乐页的更多菜单，设置不再重复提供「曲库与文件」入口。

音乐页与分类列表使用右侧 A–Z / # 定位，中文名称按拼音首字母整理。点按或拖动字母即可跳到对应内容；原有歌单、最近播放和在线搜索可主动选择「按名称 A–Z 排序」，播放队列的字母定位保留实际播放顺序。本地歌曲、专辑、艺术家、文件夹和歌单不再使用上一页／下一页按钮，刷新通过下拉完成。详细范围与限制见 [本地音乐设计](docs/design/local-music/DESIGN.md)。

本地封面提取后持久保存在应用数据中，刷新与字母跳转复用已读封面，不按曲库封面总容量自动淘汰；原音乐文件变化后重新提取。清除应用数据或卸载会删除保存的封面，图片内存缓存仍按需释放，不把整座曲库的封面常驻内存。

Android 本地目录导入在登记原文件后分步补全歌曲标签，完成后无需先播放即可按内嵌标题找歌；补全可暂停或取消，已入库内容保留，不复制音频。缺专辑艺术家时使用已有来源与目录记录整理专辑，升级保留歌曲、收藏和手动歌单。Android 普通构建已默认本地启动；完整迁移矩阵、真机及支持范围待验，见 [本地交付计划](docs/design/local-music/PRODUCT_DELIVERY_PLAN.md) 与 [Android 运行证据](docs/design/local-music/ANDROID_RUNTIME_REVIEW.md)。

Android 本地入口首次发现已有保存数据时，在首页显示中性保留提示；确认后记住，原数据和队列保持原存储，不自动开启在线。普通 Android 已默认本地入口，完整迁移验收继续按本地交付计划推进。

Android 单首音乐的 content URI“打开方式”已接入原版操作面板：加入曲库保留当前队列，立即播放明确采用本地队列；Rust 索引并直接读取原文件，不复制音乐。模拟器已验证原件加入和共享播放器装载。真实文件提供者的重新授权、权限重启、多提供者及默认迁移仍待验，暂不声明完整发布支持；见 [Android 运行证据](docs/design/local-music/ANDROID_RUNTIME_REVIEW.md)。

## 图标与壁纸

在「设置 → 外观 → 图标与壁纸」分别更换桌面图标、启动图案和壁纸。每项都可单独选择图片或恢复默认，也可让桌面图标与启动图案使用同一张图片，之后仍可分别更换。

Android 选好图片后，点“添加或更新桌面图标”并确认系统提示；iOS 点“导出桌面图标”，再通过“快捷指令”添加到主屏幕。原应用图标与最先出现的系统启动画面保持原样。详细步骤见 [图标与启动图案](docs/APPEARANCE_CUSTOMIZATION.md)。

壁纸支持 JPG、PNG 或 WebP 图片，可预览并调整模糊程度、背景淡化和显示方式，也可随时关闭或移除。

壁纸统一用于首页、搜索、音乐库和设置；播放/歌词、详情页、弹窗保持原有背景与可读性。图片由 Rust 处理并保存为应用内副本，移动原图后仍可使用，设置在重启后保留。范围、存储与验证说明见 [主题壁纸](docs/THEME_WALLPAPER.md)。

## Android 正式版构建

正式版已启用 R8 代码优化/混淆、资源裁剪、Dart AOT 混淆、图标树摇、Rust LTO、
ABI 拆包、独立调试符号与 SHA-256 清单。推荐通过统一脚本构建：

```powershell
Copy-Item android/key.properties.example android/key.properties
# 填写 android/key.properties 后：
pwsh ./scripts/build-release.ps1
```

完整的签名、CI 环境变量、产物目录和符号归档说明见
[Android 正式版构建指南](docs/ANDROID_RELEASE_BUILD.md)。

## iOS 开发计划

iOS 端以免费 Apple 账户自签安装为首发路线，完整的功能差距、架构、
安装续签、后台播放/下载、备份迁移与分阶段验收见
[iOS 工作计划](docs/IOS_WORK_PLAN.md)。实际进度、验证结果与下一步见
[iOS 开发状态](docs/IOS_STATUS.md)，随每次 iOS 开发同步更新。

Rust XCFramework、本地 pod 和 Release ABI 检查的命令见
[iOS 构建说明](docs/IOS_BUILD.md)。构建接线已实现，Apple 编译/模拟器/真机仍待验证，暂无 IPA。

本地无 Mac 时，可使用仓库的 **Actions → iOS unsigned IPA → Run workflow**
在 GitHub macOS runner 构建测试包。工作流和封装脚本已接线，首次远程运行待验证；
成功后下载 artifact 内的 IPA，由用户在自己的电脑上签名，见 [自签与测试指引](docs/IOS_SELF_SIGNING.md)。

## 开发入门

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
