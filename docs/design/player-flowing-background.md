# 播放页动态流光背景

## 设计与范围

- 对象：BakaMusic 本地与在线音乐的共享全屏播放页；不改全局壁纸、导航或设置分组。
- 方向：从当前封面提取柔和色域，以两层反向旋转、波形扭曲、缓慢漂移和动态混合形成流光；边缘轻压暗，避免抢占歌词和封面的视觉层级。
- 接入既有 FlowingBackground，默认启用，无新增设置入口或独立设计系统。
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

实现与主机验证分开记录；Android/iOS 真机性能、耗电和完整播放页视觉体验仍待验证，不将主机像素测试当作设备证明。

2026-10-10 主机检查（Windows，Flutter 3.47.2 / Dart 3.13.2）：

- flutter test --no-pub test/flowing_background_test.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart test/player_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart --reporter expanded：43 项通过。
- 覆盖 shader 编译、横竖屏不透明输出、不同时间像素变化、固定时间稳定、真实封面预处理接入、后台保留换歌图层、旧图层完整绘制、减少动态效果即时切换、纹理生命周期和暂停恢复。
- 同时运行共享播放页横竖屏与三组导航回归；未改导航实现。
- flutter analyze --no-pub lib/player/flowing_background.dart lib/player/flowing_artwork_surface.dart test/flowing_background_loading_test.dart test/flowing_artwork_surface_test.dart：无问题；最终改动后单独重跑 flowing_artwork_surface_test，3 项通过；git diff --check 通过。
- 安全边界：固定打包 shader；复用现有封面获取和工作区授权策略，不增加网络入口、文件导入或动态代码执行。
