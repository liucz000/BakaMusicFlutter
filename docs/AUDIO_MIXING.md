# 与其他应用同时播放

## 使用

在 Android / iOS 的 **设置 → 播放** 卡片最下方开启：

- 标题：**与其他应用同时播放**
- 说明：**播放音乐或 MV 时，保留其他应用的声音**
- 默认关闭；开启后自动保存，重新打开应用后保留选择。关闭后恢复原有播放方式，不会主动播放已暂停内容。
- 英文：**Play alongside other apps**；简体、繁体、英文文案同步维护。

设置对当前歌曲即时应用，MV 在进入播放器时应用，并在备用地址和清晰度切换时保持。设置入口不在 MV 页面中；桌面/Web 暂不展示此开关。开启并不保证其他应用主动恢复此前已经暂停的声音。

## 实现与边界

- 歌曲统一经 `MixingAudioPlayer.play()` 激活会话，包含系统播放操作及播放器内部的中断恢复路径。等待会话期间的暂停/停止/释放会取消在途播放，避免延迟出声。
- Android 开启后释放当前 audio_session 焦点，不再请求排他焦点；关闭时仅在歌曲正在播放时重新申请。iOS 保持 playback 类别与后台音频能力，通过 mixWithOthers 混音，并继续激活会话。
- MV 使用 video_player 的 mixWithOthers 选项；不与歌曲并播，也不改动 MV 后台播放策略。歌曲和 MV 的原有拔耳机/中断处理仍在。
- 系统电话、闹钟、独占音频及其他应用行为仍可能影响播放；系统电话中断不等同于普通应用混音，需独立设备验证。
- 锁定依赖源码核查：just_audio 0.10.6、audio_session 0.1.25、video_player 2.14.0。参考 [audio_session 文档](https://pub.dev/packages/audio_session) 与 [Android 音频焦点说明](https://developer.android.com/media/optimize/audio-focus)；不把降低其他应用音量的 duck 当作同时播放实现。

## 主机验证

```powershell
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 test/audio_mixing_settings_test.dart test/audio_mixing_preference_test.dart test/mv_playback_controller_test.dart test/mv_options_test.dart test/mv_player_surface_test.dart test/playback_loading_test.dart test/playback_restore_test.dart test/player_queue_test.dart test/playback_state_persistence_test.dart test/localization_test.dart
```

71 项通过。覆盖默认值/恢复、开关顺序、会话失败回滚、焦点拒绝、暂停状态、激活期间取消、MV 清晰度和备用地址、歌曲队列及三语设置的布局与语义。主机模拟会话不代表实际音频混音验证。

## 待真机验证

Android / iOS 各验证两种顺序：其他应用先播放，再播放本应用歌曲/MV；本应用先播放，再播放其他应用。分别覆盖开关关闭/开启、当前歌曲切换设置、重启恢复、锁屏、蓝牙耳机、拔耳机、电话/闹钟中断与返回。记录系统和工具版本，不记录账号或设备标识。
