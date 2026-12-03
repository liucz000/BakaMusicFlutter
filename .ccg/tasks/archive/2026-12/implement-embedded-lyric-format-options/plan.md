# 实施计划

1. Rust worker：拥有 native export 策略、FFI 接口与相关 Rust 测试；格式值 elrc/complexTtml/ttml，缺省 elrc；复杂性依据所选修复模型，输出统一限额和可读验证。
2. Flutter worker：拥有 EmbeddedLyricOptions、设置页及对应两个单元/页面测试；兼容旧 JSON，三个互斥项和最终方案文案，保留内容/顺序/时间开关，长文案与缩放检查。
3. 主代理：下载/本地写入接线与其集成测试，检查调用者初始化顺序、保存快照，更新现有 README 与 spec 当前描述。
4. 集成运行 native/Flutter 相关检查，独立本地 review 并修复；构建 ARM64 APK，条件允许在已连真机复测样本导出与安装。
5. 审阅最终差异，原子提交实现；完成任务归档提交。不得提交凭据、诊断或构建产物。
