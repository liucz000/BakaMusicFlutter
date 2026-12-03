# 结果

实施三个策略：默认 ELRC、所选复杂歌词 TTML、全部 TTML。原文/翻译精简沿用内容勾选，无重复模式。Rust 判定与输出；Flutter 设置/文案/翻译；下载保存任务快照，本地主动写入读取同一已提交偏好。外置 LRC 不变，既有文件不批量改写。

# 审查

独立本地审查发现 SharedPreferences 乐观缓存可能将未提交设置用于本地写入，已通过串行保存及保存/回滚期间的已提交快照修复。补充阻塞成功、拒绝和异常保存期间的读取测试。复审无剩余 Critical/Warning。外部 Claude 按用户覆盖指令未调用。

# 验证

- Rust plugin-host lib：97 passed、3 manual timing ignored；含 19 exporter tests。FFI embedded_lyrics：6 passed。
- Flutter 写入/下载快照/本地原件回读/取消重试：20 passed。
- Flutter options/settings/page/navigation regression：56 passed，含三个指定导航测试文件和设置页 320x480、2x 字体、三种语言。
- 定向 analyze --no-fatal-infos：无 error/warning；17 条既有 info（既有样式提示及 Material 导入弃用）。新增 lint 已消除。
- 全局 localization catalog 覆盖测试仍在现有 scroll_navigation.dart 的“展开”缺译处失败。已核对提交前 HEAD 同样缺少该键；新设置文案双语字典、生成字典一致性和页面测试通过。未修改无关导航文案。
- verify-change 与 verify-quality 脚本通过 CommonJS 兼容调用运行；无阻塞，质量报告有现有大文件提示。脚本不扫描 Dart，Dart 由实际 analyze/test 覆盖。
- Android ARM64-only release APK 构建并覆盖安装成功，数据保留。APK native .text 与真机测试库一致。
- 真机实际样本默认/ELRC 输出 ELRC（13809 chars），complexTtml/ttml 输出 TTML（59814 chars）；普通歌词自动策略保持 ELRC。
- 自动 TTML 写入 FLAC/MP3/M4A 测试音频，初次及重开共 6 次回读均保留 77 行、562 个逐字音译关联及原始声部/时钟字段（浮点派生 duration 容差 1e-12）。这是原样本数据在音频夹具上的原生回读，不代表原歌曲听感或其他播放器兼容性验证。
- 真机设置页检查默认选择、布局、自动模式保存、重新进入仍选中，最终恢复 ELRC；未改写用户歌曲。

诊断、截图、样本和构建产物留在忽略目录，未纳入提交。ELRC 的结构简化属于明确展示的格式限制，不宣称可恢复 TTML 声部关系。
