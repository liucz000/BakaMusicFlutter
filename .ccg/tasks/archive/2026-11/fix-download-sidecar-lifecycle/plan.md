1. Rust 文件清理器：在 audio_download/cleanup.rs 根据任务身份、确定性临时路径和原有凭据证明清理；保留外来、损坏、符号链接及不明归属文件。文件系统清理由独立实现代理负责，父代理不同时编辑其文件。
2. Rust 账本：新增 dl2_artifact_cleanup 持久队列表；在已接受传输检查点的同一事务排队，提交后才执行清理。恢复补记历史已交接任务；失败保留队列并在恢复/终结命令重试。任务移除的排队与删除行同事务，写入者仍在运行时禁止丢弃临时数据。
3. Flutter：明确 deletePartial 时在写入者退出后调用账本 discardPartials 命令；业务逻辑和所有权校验留在 Rust。原有平台 staging 兼容保留。
4. 回归测试：文件归属/无覆盖/错误重试；检查点提交失败仍保留恢复凭据；陈旧事件无清理；重启补偿；删除及 draining；格式修正/标签改变/转码场景。测试代理拥有独立 Rust 集成测试文件及 Dart 账本测试文件。
5. 本地审查与验证：Rust 对应测试和全库测试、匹配的主机原生库、相关 Flutter 下载测试和静态分析；按 verify-change 检查差异，更新下载设计文档与 spec，归档任务。


Git recovery: the user restored valid HEAD at ee0419caf8be51e1addac8f910a3923b30177bc5. Continue with a scoped atomic feature commit; concurrent unrelated changes must remain excluded. The initial baseline tree is retained in task.json for audit.
