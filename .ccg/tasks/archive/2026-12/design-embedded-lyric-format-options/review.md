# 本地审查

已完成价值清晰度、价值时机、价值感知和价值发现四维分析。三个格式策略与内容勾选独立，拒绝重复的精简模式；明确格式简化不等于修复声部回读，TTML 仍要求接收播放器支持。没有修改运行时代码、设备安装、既有偏好或歌曲文件。

代码依据：现有设置页、EmbeddedLyricOptions、下载后处理、本地歌曲写入服务、Rust lyric_native/export.rs。原文/翻译 ELRC 可以输出，但没有被表述为可恢复完整复杂结构。

验证命令：`cargo test -p baka-plugin-host lyric_native::export::tests --lib`，在 rust 目录执行，15 passed、0 failed。该结果验证已有导出能力，不构成新策略实现或跨播放器兼容证据。

外部 Claude 调用按用户覆盖指令跳过。设计文档未包含私有端点、凭据和设备标识。
