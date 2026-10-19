# 播放页动态流光背景

## 设计与范围

- 对象：BakaMusic 本地与在线音乐的共享全屏播放页；不改全局壁纸、导航或设置分组。
- 方向：从当前封面提取柔和色域，以两层反向旋转、波形扭曲、缓慢漂移和动态混合形成流光；边缘轻压暗，避免抢占歌词和封面的视觉层级。
- 接入既有 FlowingBackground，默认动态流光；通过共享设置主入口和播放页快捷入口切换，不引入独立设计系统。
- Flutter/GLSL 仅负责 GPU 视觉绘制与界面动画时钟，不引入 JS、WebView 或 Rust 原生歌词纹理渲染器。

## 桌面端依据

参考仓库：D:/Github/Music/BakaMusic，HEAD 72864ab599c3af03751923c39648a185f10a22fa（源代码工作区读取，2026-10-10）。

- src/amll-core/bg-render/mesh-renderer/mesh.frag.glsl：移植默认非手动模式的 flowUv、双层纹理采样、warp/slide、混合与边缘压暗参数；Flutter 使用屏幕坐标代替 WebGL gl_FragCoord。
- src/renderer/components/MusicDetail/widgets/ClassicAmlLDetail/index.tsx：参考默认速度 1、减少动态效果、不可见时暂停的行为。
- src/amll-core/bg-render/mesh-renderer/index.ts：桌面还有封面对比度/饱和度处理、模糊、网格及后处理。本次保留移动端既有预处理、缓存和轻微整体漂移，不声称整条桌面管线或画面一比一复刻；未新增音频能量驱动。
- 这里只验证源代码参考关系，未运行或视觉验收桌面参考应用。

## 行为与资源边界

- 持续时间以活动播放秒数累计，不按短周期归零；暂停、系统减少动态效果、TickerMode 禁用和应用进入后台时冻结，恢复从原相位继续。
- 每帧只更新 GPU uniforms，纹理复用已有预处理结果；shader 异步加载，失败时保留原有封面背景，无封面时保留全幅渐变。
- 换歌沿用 600 ms 淡入淡出；减少动态效果时取消该过渡。各过渡图层独立持有 image clone 和 shader，按组件生命周期释放，避免后台暂停过渡时定时释放仍被绘制的图片。
- 绘制不截获手势，不修改歌词、封面横向翻页或浮动播放器。

## 验证

### 按帧预计算（2026-10-19）

`FlowingArtworkPainter` 每次绘制计算两层旋转的 cos/sin 与漂移的 sin/cos，再通过 6 个新增 float uniforms 传入。相位保留原单精度输入与舍入；像素着色器继续执行原有空间扭曲、纹理采样、混合、暗角及物理像素抖动。输出保持全屏分辨率，未增加中间纹理、读回或渲染降级选项。

冻结原 Shader 的主机对照覆盖完整预处理输入、横竖屏、不同密度及最长 24 小时相位，并限制局部与平均 RGB 像素误差。CPU／后端三角函数近似存在微小差异，因此不是严格逐字节等价。独立 Android Profile 探针已编译，但安装被设备拒绝，尚无本次改动的真机 GPU／完整播放页视觉证明。数据、复现命令和验证范围见 [性能优化记录](../PERFORMANCE_OPTIMIZATION.md#2026-10-19流光背景按帧预计算旋转与漂移)。

### 背景选择与双入口（2026-10-10）

- 主入口：本地/在线共用的设置外观卡片 → 播放页外观，与图标与壁纸并列；使用 AdaptivePageRoute、共享壁纸和设置卡片。
- 快捷入口：点击全屏播放页顶部标题，打开播放页设置；保留原有字号、对齐、翻译和罗马音控制，在其上方复用同一个背景选择组件。不混入歌曲选项，不增加顶部按钮。
- 两种背景：封面柔光保留原预处理封面和轻微整体漂移；动态流光额外使用桌面参考 shader。切换只通知背景子树，不触发播放、暂停、跳转、换歌或队列修改。
- PlayerAppearanceSettings 全局保存 player.background.v1；两工作区共用，启动时统一恢复。未保存或未知值默认动态流光，读取不重写旧数据；写入串行、成功后发布新值，失败保留原选择并允许重试。
- 两张静态示意预览用于辨识背景类型，不是实时封面预览；设置页不额外运行持续 GPU 动画。窄屏/大字号改为纵向排列，文案覆盖简中、繁中和英文。
- 播放页外观作为后续经典/沉浸封面样式的归属入口，但本次不展示未实现的样式或占位选择。背景偏好与歌词偏好分离；后续样式切换应保留原背景选择。
- 当前状态：双入口及偏好实现完成，主机回归通过；沉浸封面样式未实现，真机验收仍待完成。

本次双入口主机验证（Windows，Flutter 3.47.2 / Dart 3.13.2）：

- flutter test --no-pub test/player_appearance_settings_test.dart test/player_appearance_page_test.dart test/player_landscape_test.dart test/flowing_background_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/appearance_test.dart test/lyric_display_settings_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded：73 项通过。
- 覆盖全局偏好恢复/串行写入、失败重试、共享设置卡片入口、三种语言窄屏大字号、本地/在线真实播放页快捷入口、系统返回关闭弹窗及播放状态/队列不变；三组导航回归通过。
- flutter analyze --no-pub 检查本次 12 个实现/测试文件：无问题；git diff --check 通过。
- 单独运行共享设置入口和两工作区快捷入口，3 项通过；加载 Windows 微软雅黑和 Material Icons 导出并检查设置页及本地/在线播放页主机截图，未见文字截断或布局溢出。播放页截图使用测试占位封面，不证明真实封面流光效果或弹窗的设备视觉体验；截图保留在临时目录，不纳入仓库。
- test/localization_test.dart 的完整目录覆盖检查仍有既有失败：collection_page.dart 的“最近听过的歌曲”在 HEAD 的英文目录中已缺失，与本次新增 8 条翻译无关，未扩大本次修改范围。

实现与主机验证分开记录；Android/iOS 真机性能、耗电和完整播放页视觉体验仍待验证，不将主机像素测试当作设备证明。

2026-10-10 主机检查（Windows，Flutter 3.47.2 / Dart 3.13.2）：

- flutter test --no-pub test/flowing_background_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded：43 项通过。
- 覆盖 shader 编译、横竖屏不透明输出、不同时间像素变化、固定时间稳定、真实封面预处理接入、后台保留换歌图层、旧图层完整绘制、减少动态效果即时切换、纹理生命周期和暂停恢复。
- 同时运行共享播放页横竖屏与三组导航回归；未改导航实现。
- flutter analyze --no-pub lib/player/flowing_background.dart lib/player/flowing_artwork_surface.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart：无问题；最终改动后单独重跑 flowing_artwork_surface_test，3 项通过；git diff --check 通过。
- 安全边界：固定打包 shader；复用现有封面获取和工作区授权策略，不增加网络入口、文件导入或动态代码执行。
