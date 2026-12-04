# 行为保持的性能优化计划

## 审查结论与范围
- 审查 Rust 本地目录/播放快照与 Flutter 列表热点；优先消除可证实的临时 JSON 分配。
- 只替换五条播放快照及分类排序的长度计算，复用既有 encoded_size；保持所有字节/行数预算、错误、顺序、跳过与事务语义。
- Flutter 潜在重扫及歌词帧扫描收益/风险尚不足以支持修改，保留现状。

## 文件归属
- 实施代理：rust/crates/baka-local-library/src/{albums,artists,favorites,folders,playlists,catalog_sort}.rs 与现有 alphabetic_ownership_tests.rs/catalog_sort_tests.rs。
- 主代理：任务记录、规格检查、本地审查、验证与提交；不修改实施代理文件。

## 实施与验收
1. 冻结旧长度计数路径，新增与原实现输出及错误的对照与分配计量。
2. 仅替换 to_vec(...).len() 为 encoded_size，维持原短路与预算条件。
3. 验证大小边界、Unicode/转义、播放顺序及不可用项跳过；比较 warmed requested allocation bytes。
4. cargo test -p baka-local-library、Rust 格式检查，审查最终 diff。
5. 归档与原子提交；不提交原先暂存任务，不推送。

计量限定为主机 CPU/请求分配；不声称设备帧率、RSS、功耗或听感收益。外部 Claude 按机器级指令禁用。
