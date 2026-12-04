# 清理与验证

Critical: 无。Warning: 首次相关调试编译及Flutter测试需重建已删除缓存，可能稍慢。

## 删除范围
仅删除3个已解析验证的项目目录：
- rust/target/debug/incremental：14238227302 logical bytes / 32121 files。
- rust/target/aarch64-linux-android/debug/incremental：2967519883 logical bytes / 4845 files。
- build/test_cache：2876590448 logical bytes / 32 files。

删除前逐一确认绝对路径位于工作区、目标及后代无reparse point、无Git跟踪文件、均被ignore，且没有cargo/rustc/dart/flutter活动进程。使用同一PowerShell脚本中的Remove-Item -LiteralPath，不跨shell拼接删除命令。没有删除SDK、注册表/包依赖、编译依赖输出、现有APK/原生库、源码或签名配置；保留历史诊断证据。Gradle后台守护进程未操作。

## 空间测量
D盘实际可用：484990976 -> 20337647616 bytes，即0.452 -> 18.941 GiB，净释放19852656640 bytes（18.489 GiB）。实际释放与文件逻辑长度区别记录，未用逻辑总量代替实际空间。

## 清理后验证
- 3个目标目录已移除。
- 8个关键文件SHA256不变：根目录及debug/release主机库、ARM64 release共享库、本地Android SDK配置、Dart包配置、Pub/Cargo锁文件。
- 根目录已有baka_ffi.dll可由Windows加载。
- cargo metadata --format-version 1 --no-deps --offline --locked：通过，13个workspace members。
- Git status与删除前一致，原已暂存fix-local-catalog-headers归档保持原样。
- 未做重新构建/测试以免立刻重新生成已清缓存；上述验证不冒充完整APK构建或设备证据。

执行脚本、before/after/validation JSON位于ignored artifacts/logs/clean-obsolete-project-caches/。没有源码或公开用法变更，README和spec无需更新。未调用外部Claude，未推送。
