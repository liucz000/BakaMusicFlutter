# MV 下载与移动端控件

## 交互

- 对齐 BakaMusic PC：标题下显示 `作者 · 实际画质`，底栏右侧为 `1x / 下载 / 画质 / 全屏`。
- 手机倍速使用数字按钮和档位面板，不常驻滑条；竖屏底部面板、横屏右侧面板。
- 下载单独选择画质，不改变正在播放的档位。按钮显示排队、进度、完成或失败；再次打开可取消、重试、导出或下载其他画质。
- 下载沿用现有任务列表和持久化账本，歌曲音频与 MV、不同 MV 档位具有独立任务 ID。

## 实现与插件兼容

Flutter 负责控件、队列及系统文件导出；Rust 负责画质发现、网络传输、分段解析、AES-128 解密和 fragmented MP4 无损合并。
使用现有 `baka_call` JSON 桥接，不增加 C ABI 导出。运行新功能需重新构建并打包 Rust 库。

`scripts/check_mv_plugin_contracts.cjs` 直接执行外部目录的七个插件入口（网易、QQ、酷狗、酷我、咪咕、哔哩哔哩、汽水），
以模拟 HTTP 检查返回结构并产生匿名 fixture；客户端统一适配，无需修改这些插件文件。
画质按真实 key 保留，区分普通/高帧率、HDR、杜比和增强档；仅返回当前档的插件按声明能力有限探测，忽略回退到同档的别名。

| 来源类型 | 当前下载路径 |
| --- | --- |
| 单文件 MP4、FLV、WebM、TS | 流式传输、请求头和备用地址、基础容器校验 |
| 有结束标记的 HLS | 相对 URL、master 选择、字节范围、TS/fMP4、identity AES-128 |
| Bilibili 分离 `.m4s` | 经原插件取得伴随音频，Rust 合并 fragmented MP4，保留编码数据 |

临时文件成功后才发布，文件名冲突自动加序号，保留已有文件。失败或取消清理当前临时文件；重试重新解析源并从头传输。
下载档位发生回退时报告失败，不按错误档位名称保存。大型 Android 导出通过工作线程流式复制，不把整个视频塞入平台消息。

## 边界与验证

- 尚未覆盖：直播 HLS、DRM、MPD 清单、带独立音轨组/不连续片段/变化初始化段的 HLS，以及非 fragmented MP4 分离音视频合并。
  这些情况返回具体错误，不将清单文本伪装为视频文件。
- Bilibili 分离流合并属于下载路径；播放器的分离音视频同步不在本次新增能力内。
- 离开 MV 页不取消任务；进程存活和系统允许运行是持续传输的前提。iOS MV 尚未接入音频已有的 URLSession 系统后台传输。
  账本恢复不等同于进程终止期间继续下载；正常失败/取消清理不等同于进程强杀后的临时文件回收。
- 七插件测试是模拟接口契约与本机 HTTP 集成证据，不是七平台实时可用性或真机播放证明。
- Windows：Rust MV 13 项测试、Flutter MV/下载相关 76 项测试通过；分析零问题；Android Kotlin 编译通过；iOS FFI 24 个生产符号检查通过。
  真实生成的 AVC/AAC fixture 合并结果经主机 ffprobe 确认双轨，ffmpeg 完整解码通过；ffmpeg 仅用于测试，不是应用依赖。
- 390×844、844×390、320×640 widget 渲染检查通过（非真机证据）。导航扩展检查 22 项通过、1 项失败：
  `secondary_navigation_test.dart:114` 查找设置页“插件管理”入口为空，诊断为入口定位阶段，尚未进入该路由。
  本次未修改设置页/导航过渡实现。另有已有本地化检查失败：“后台下载失败”缺失词条。本次新增词条已覆盖。

复现：

```powershell
node scripts/check_mv_plugin_contracts.cjs D:/Github/Music/baka-plugins/plugins test/fixtures/mv/plugin_sources.json
cargo test --manifest-path rust/Cargo.toml -p baka-ffi video_ --lib
flutter test --no-pub test/mv_download_test.dart test/mv_player_surface_test.dart test/mv_options_test.dart test/mv_playback_controller_test.dart test/mv_media_session_test.dart test/mv_ffi_test.dart test/download_service_test.dart test/download_integrity_test.dart test/quality_download_ffi_test.dart test/ios_background_download_test.dart test/playback_loading_test.dart
flutter analyze --no-pub
python scripts/ios_ffi.py check
```
