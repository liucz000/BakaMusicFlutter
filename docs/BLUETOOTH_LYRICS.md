# 蓝牙歌词

**设置 → 播放 → 蓝牙歌词** 默认开启并记住选择；已有手动关闭的设置保持关闭。
连接支持媒体信息刷新的车机后，在车机的蓝牙音乐页面查看歌词。

- 始终显示当前完整原文行；应用内或桌面歌词开启逐字显示不影响车机。
- 句间空档保留上一句，到下一句开始时直接切换；尾奏保留最后一句，播放结束后恢复歌名。
- 无歌词、加载失败、前奏、停止和切歌时显示歌曲名；关闭立即恢复歌名。
- 支持拖动进度和歌曲歌词偏移。暂停保持当前位置，后台继续随播放更新。
- 该选项也更新手机锁屏/媒体通知标题；开启后即使未连接车机也生效。
- 不改变歌曲、歌手、专辑、封面、播放队列或音频输出。无需悬浮窗权限。
- 车机可能缓存歌名、截断长句或延迟刷新；本功能不等同 Android Auto/CarPlay 应用。

## 实现与验证边界

沿用 Rust `getLyric` 解析、`baka_lyric_offset_position` 和
`baka_lyric_timeline`，Flutter 只转发选中行文本到现有 audio_service 的 MediaItem
标题。每 200 ms 取播放快照，仅文本变化时发布；不使用逐字进度，不扫描蓝牙设备，
不新增媒体会话。源加载成功后才关联媒体身份；换曲/关闭使在途歌词请求失效。
标题使用 Rust 时间轴保留的行锚点，不以该行是否仍在演唱区间作为清空条件；
拖动进度或改变偏移时按新位置重新选句，而非保留一个与当前位置无关的旧文本。

Android AVRCP 标题映射依据：[AOSP AddressedMediaPlayer](https://android.googlesource.com/platform/packages/apps/Bluetooth/+/refs/tags/android-security-8.1.0_r82/src/com/android/bluetooth/avrcp/AddressedMediaPlayer.java)。
媒体字段定义：[Android MediaMetadata](https://developer.android.com/reference/android/media/MediaMetadata)。
复用仓库 audio_service Android/Darwin 接线；Android/iOS 真实车机与后台行为待验证。

主机专项：

```sh
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 test/playback_settings_test.dart test/bluetooth_lyric_preference_test.dart test/bluetooth_lyrics_test.dart test/native_lyric_math_test.dart test/media_notification_test.dart test/playback_loading_test.dart test/lyric_offset_test.dart test/localization_test.dart
```

设备验收清单（尚未执行）：记录手机 OS/应用版本、车机型号/固件，不记录设备标识；
检查开关持久化、逐字开关独立、连接前后/重连、长句和中文、无歌词、快速切歌、
句间/尾奏保留、暂停/继续、前后拖动至空档、偏移、锁屏后台播放及切歌、关闭恢复歌名。iOS 另需 Apple
构建与 Now Playing 验证；主机测试不代替设备证据。
