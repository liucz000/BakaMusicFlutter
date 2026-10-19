# 应用日志与诊断

2026-10-19：本地和在线「设置 → 关于 → 日志」共用一个页面和 Rust 日志库，
不需要启用在线工作区。保留既有设置卡片、壁纸和 AdaptivePageRoute 导航。

## 已实现

- 每秒刷新，可暂停；搜索消息、标签和堆栈，按级别/类型筛选。
- 运行日志、异常记录视图；时间、详情、单条复制、200 条分页。
- 导出全部保留日志或全部匹配结果，不局限当前页；包含版本、系统、启动会话
  和时间戳。Android/iOS 复用系统文档保存入口；桌面保存到 Documents 并显示
  位置。取消和失败有独立反馈。
- 清空前确认；异常视图清空所有异常，运行视图清空全部。
- Rust SQLite 持久化：最近 3,000 条、8 MiB 保守载荷预算，任一达到则轮转；
  最近 10 条异常独立归档，普通日志轮转不会挤掉它们。
- 启动阶段完成/失败、Flutter framework/主 isolate 未处理异常、debugPrint、
  生命周期、播放器加载/错误、本地扫描状态/统计、下载状态/错误、Rust FFI
  错误、Rust panic、插件控制台、MusicFree/LX HTTP 状态与响应头耗时。
- Android 尝试采集本进程 logcat；不可用/断开会记录提示，不读取其他进程。
  结构化应用日志不依赖此采集器。
- 写入前去除 URL、常见凭据与私有路径；请求诊断不记录头、正文或 URL。
  没有自动上传。自由文本仍可能含个人信息，导出前须检查。
- Dart 等待队列有界；错误立即提交，普通记录 250 ms 批量提交。写入失败或
  队列溢出不阻断音乐功能，页面显示未保留数量/持久化异常。Rust 原生生产者
  也通过有界队列交给独立写入线程，不等待磁盘，读取/导出通过 FIFO 屏障
  等待先前已接收的记录。

## Halcyon 参考证据

### 2026-10-19 日志页视觉重做

按下述 Halcyon 1.3.0 源码中的 `LogScreen.kt`、`LogScreenComponents.kt`
和 `DiagnosticsCommon.kt` 重新整理 UI：顶栏导出/清空，独立的筛选分组与
搜索框，级别徽标、分类、短时间、两行消息和次要标签组成的日志卡片。
使用实际共享 `BakaCard`、Miuix 选择行、壁纸与页面框架，不另建日志主题。
根据用户反馈，顶部保留两个独立圆角选项，选中与未选中使用同色、同宽
描边，选中项保留原来的浅底与加粗文字。顶栏导出与清空使用相同 40 dp
点击框、22 dp 图标并居中对齐，清空图标使用主题错误色。

记录改为惰性构建；每页仍为 200 条，搜索、分页、刷新与导出的范围继续
由 Rust 日志库负责。详情使用共享自适应底部面板，将时间、级别、分类、
标签、会话与消息/详情分组展示，保留完整复制。导出菜单保留筛选结果和
全部记录两个范围；隐私提示收进导出菜单。清空继续二次确认。

日志 UI 回归覆盖浅/深色、横/竖屏、小屏 1.6 倍字体、视图切换、搜索、
暂停、详情返回/复制与确认清空；真实 `BakaApp`/`WorkspaceShell` 导航回归
覆盖详情面板和清空弹层的连续返回。另运行三个导航过渡守卫和多语言校验。
Android 实机已检查重做后的列表与共享壁纸；Halcyon 仍仅为源码参考，
没有运行参考应用，不能将这些检查当作对 Halcyon 的实机复刻证明。

本次 Windows / `D:/flutter` 验证：`log_page_test`、`localization_test`、
`secondary_navigation_test`、`app_page_transitions_test` 与
`adaptive_detail_workspace_transition_test` 合计 46 项通过；修改的三个 Dart
页面/测试文件静态分析与 `git diff --check` 通过。英文与繁体 JSON 和生成
目录同步校验通过；同时重新生成了 JSON 中已有但旧目录漏掉的翻译项。
边框和顶栏按钮调整后，日志页/真实导航 9 项回归再次通过；额外检查两个
顶栏按钮的渲染尺寸和中心高度一致。最终 arm64 release 包已保留数据覆盖
安装到 Android 17 / API 37 实机，截图确认两项描边一致、按钮对齐及红色
清空图标。构建产物和截图仅保存在忽略目录。

参考 D:/Github/Music/Halcyon，源码 HEAD：
38e6d8e1cc8cf0f71bfc74ea14cb2aeb590602ed。

- app/src/main/java/com/ella/music/ui/settings/LogScreen.kt
- app/src/main/java/com/ella/music/ui/settings/LogScreenComponents.kt
- app/src/main/java/com/ella/music/data/AppLogStore.kt
- app/src/main/java/com/ella/music/data/AppLogcatCollector.kt
- app/src/main/java/com/ella/music/data/BoundedAppLogBuffer.kt

已检查源码中的实时刷新、筛选、详情复制、导出和独立崩溃记录方式。
本次未运行 Halcyon，这不是参考应用的视觉/设备验证。本项目使用跨平台
Rust 持久化和现有文件保存能力，不是移植 Kotlin 的整个日志实现。

## 验证与边界

本次提交主机验证（Windows，Flutter 使用 D:/flutter）：

- Flutter 相关回归 52 项通过：app_log、log_page、startup_tasks、local_music_session、
  local_import_controller、download_service、playback_loading，以及三组导航回归。
  最终异步写入队列与页面调整后，再跑 app_log / log_page / secondary_navigation
  共 8 项通过，使用重新构建的真实 Windows FFI。
- Rust 共 18 项相关用例通过：baka-logging 5 项、插件控制台 1 项、MusicFree HTTP
  4 项、LX HTTP 5 项、歌词请求 3 项。覆盖脱敏、Unicode、条数/字节预算、
  持久化重开、筛选分页、独立异常归档和清空、非阻塞生产者/FIFO 屏障。
- cargo build -p baka-ffi、cargo clippy -p baka-logging --all-targets -- -D warnings
  通过；变更 Dart 文件 analyze 无问题，diff --check 通过。
- python scripts/ios_ffi.py check 通过，43 个 production ABI 符号清单一致。
- HTTP 本地回环初次被当前终端代理干扰，设置 NO_PROXY=127.0.0.1,localhost
  后通过。技能模块扫描通过，未识别内嵌 Rust 单测目录的警告已人工核对；
  安全扫描器不支持 Rust/Dart（扫描数为 0），因此没有把它当作安全覆盖证明。
  人工检查确认 SQL 参数化、输入/保留/队列有界、无自动上传及复用文件导出边界。


Android logcat、真机重启保留、原生异常落盘与文件选择器仍需设备验证。
iOS 需重建包含新 ABI 的 XCFramework，在 Apple 主机检查静态链接和 Files
导出。主机单测不是设备证据。未实现 OS tombstone/ANR 收集、所有线程/子
isolate 异常拦截或全流量抓包。SIGSEGV、OOM、强杀和后台冻结可能来不及提交
最后一批 Dart 日志；Rust panic 钩子也只能尽力保存。
