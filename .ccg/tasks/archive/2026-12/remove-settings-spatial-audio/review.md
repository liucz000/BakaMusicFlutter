本地审查：无 Critical / Warning。两个设置页不再引用专用组件，lib/test 无残留 HpxPreferences 引用；播放页 AudioEffectsPanel 的空间音效控件和 HpxSettings 服务保持不变。用户要求禁用外部 Claude，未执行外部审查。

验证：
- flutter test test/playback_settings_test.dart test/audio_effects_sheet_test.dart test/hpx_settings_test.dart test/player_bottom_actions_test.dart --reporter compact：33 项通过。
- flutter test test/background_playback_preferences_test.dart test/local_workspace_shell_test.dart --reporter compact：33 项通过。
- flutter analyze lib/features/settings/settings_page.dart lib/features/local_music/local_settings_page.dart：无 error/warning；3 条现存 info（两处 material.dart 弃用、一处既有异步 BuildContext 用法），命令退出码 1。
- git diff --check：通过。

没有需要新增到通用规范的经验；没有变更用户文档所描述的功能能力。
