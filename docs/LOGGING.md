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
