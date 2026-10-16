# 定时停止

入口：播放页月亮按钮，以及本地/在线设置的播放卡片。面向用户的主说明为
“安心听歌、听书入睡，到时自动停止播放并退出应用。”（Android）。

- 预设 15 / 30 / 45 / 60 / 90 分钟，自定义 1–180 分钟；支持查看剩余时间、重新计时和取消。
- 一次性全局倒计时，暂停、切歌和切换工作区不重置；不跨进程重启恢复，也不自动开始播放。
- Rust 持有时长和截止状态，Flutter 负责共享入口和每秒检查；回到前台立即补查。
  单调时钟防止调慢系统时间延长计时，墙钟补足系统挂起时间。主动调快系统时间可能提前停止。
- 到时拦截新音乐播放请求，取消未完成的选曲，暂停 MV，停止音频/媒体服务并保存音乐队列与进度。
  Android 隐藏桌面歌词但保留歌词偏好，再使用 finishAndRemoveTask 关闭界面及最近任务，不强杀进程。
  其他平台仅停止播放，不主动退出；iOS 不以崩溃式 exit 实现退出。
- 不申请闹钟权限，也不另建播放引擎。锁屏播放依赖现有 audio_service 前台服务及其唤醒锁。
  系统强制终止进程时不承诺继续计时；暂停后的系统挂起会在恢复执行时补查（此时本就无声音）。

## 验证门槛

主机测试覆盖 Rust 时间边界、替换/取消、Flutter 单次触发/并发保护、异常、预设与自定义输入，
以及实际 PlayerService 的停止、持久化、退出调用顺序。真机仍需分别验证前台、锁屏、切换工作区、
歌曲加载中、MV、通知栏及桌面歌词关闭，和重开后的队列/进度；主机测试不作为设备证明。

## 本次验证（2026-10-17）

- 使用共享 `D:\flutter`（Flutter 3.47.7 / Dart 3.13.5）与 Rust 1.99.0。
- 新增 13 项 Flutter 测试通过：`flutter test test/sleep_timer_test.dart test/sleep_timer_preference_test.dart test/sleep_timer_playback_test.dart`。
- 合并播放加载/恢复、工作区绑定、MV、桌面歌词、设置、国际化、播放器横屏及三个规定导航测试，共 119 项通过；定向 `flutter analyze` 无问题。
- `cargo test -p baka-ffi sleep_timer --locked`（在 `rust/` 下）2 项通过；Windows debug 原生库构建通过。
- `scripts/build-plugin-android.ps1` 双 ABI release 原生库构建通过；`android/gradlew.bat :app:compileDebugKotlin --console=plain`（在 `android/` 下）通过。
- `python scripts/ios_ffi.py check` 42 个生产 ABI 通过；`python -m unittest discover -s scripts -p test_ios_build.py -q` 34 项通过，仅为主机脚本/清单验证。
- 安全边界复核：FFI 只接受有界整数，无指针输入/堆分配；不引入权限、外部调用或进程强杀。现有自动安全脚本不覆盖 Dart/Rust，且本机 CommonJS/ESM 环境不兼容，未作为本次通过项。
- 全工作区 `cargo fmt --check` 仍报告未改动的 `playback.rs` 既有格式差异；本次仅校验修改的 Rust 文件，未顺带改写该文件。
- 未安装应用，未取得真机锁屏/后台、实际退出或 Apple 运行证据；不得将上述通过项替代设备验收。
