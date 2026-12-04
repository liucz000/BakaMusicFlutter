目标：修复 Android EAC3 音轨未被选择时仍显示播放进度、没有声音且无输出详情的问题。
范围：Android just_audio 音轨事件与格式错误上报；沿用现有 Rust EAC3 PCM 回退、源租约和过期请求保护。
保留：支持的系统解码路径、已选择的其他音轨、空轨道发现事件、网络错误处理。
验证：真实 onTracksChanged 回调回归、Flutter 回退测试、Rust EAC3 PCM 测试；构建 arm64 测试包并尽可能验证设备输出。
外部 Claude 按用户覆盖指令禁用。
