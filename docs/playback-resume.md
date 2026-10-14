# 播放进度与启动续播

- 播放时每 2 秒保存一次队列和进度；暂停、拖动进度、停止和应用切到后台时也保存。
- 重启后恢复当前歌曲、队列、循环/随机模式及已保存进度；默认保持暂停，点击播放从保存位置续播。
- 设置 → 播放 → **软件启动时自动播放歌曲**：默认关闭；开启后，下次启动自动从保存位置续播。切换开关不会立即开始播放。
- 空队列、缺失或损坏的播放存档不会触发启动播放。音源解析在后台进行，播放失败保留当前歌曲并显示已有播放错误。
- 启动自动播放开关同时适用于本地与在线歌曲。Android 工作区入口先恢复当前播放队列，工作区初始化完成后才执行已开启的自动播放，且仅执行一次；本地歌曲直接解析原文件，在线歌曲还需在线工作区及插件初始化成功。本地启动或在线初始化失败回退本地时不发起在线播放。解锁在线或普通工作区切换不会触发自动播放，也不会自动采用另一侧的队列草稿；关闭开关时两侧均保持暂停。本地音源失联或授权不可用时保留队列并显示播放错误，不复制文件或替换为在线音源。
- 强制结束进程或断电时，以最后成功写入的快照为准，可能丢失最近约 2 秒进度；磁盘写入失败时可能更久。

Rust 继续负责队列与音源解析策略；Flutter 对接平台播放器、生命周期、偏好存储和设置 UI。

回归检查：

```sh
flutter test test/playback_state_persistence_test.dart test/playback_restore_test.dart test/playback_loading_test.dart test/player_queue_test.dart
flutter test test/workspace_queue_startup_test.dart test/workspace_queue_startup_disabled_test.dart test/workspace_queue_startup_local_test.dart test/workspace_startup_fallback_test.dart
flutter test test/workspace_local_queue_startup_test.dart test/workspace_local_queue_startup_disabled_test.dart test/workspace_local_queue_startup_unavailable_test.dart test/local_playback_test.dart
```

设备验收：播放到中段后退出并重启，分别检查开关关闭/开启时的暂停恢复/自动续播，以及通知栏暂停、后台播放和切歌后的恢复位置。

2026-10-14 主机验证：29 项 Rust 队列/工作区测试、36 项 Flutter 播放恢复及工作区回归通过，定向静态分析无问题。真实 Rust 本地目录索引及原文件解析、受控音频播放器覆盖本地启动自动播放和来源重新绑定失败；不是 Android 真机出声或冷启动验收证据。
