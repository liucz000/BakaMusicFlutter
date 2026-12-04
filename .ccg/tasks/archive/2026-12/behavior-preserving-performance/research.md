# 审查结论

## 落地
本地播放快照 albums/artists/favorites/folders/playlists 与 catalog_sort 在仅需编码长度时调用 to_vec，临时保留整个 JSON 编码。现有 lib.rs encoded_size 通过同一 serde_json 序列化器写入计数器，不提前截断，既有测试覆盖 Unicode、转义、JSON 错误及大小边界。保持所有比较、序列化对象和事务不变。

## 暂缓
- Flutter local_track_list.dart 的 _selectionArtwork 在未索引路径按行扫描 _rows。需要先证明大列表重建开销并覆盖冻结选择快照、查询和元数据刷新，避免引入失效错误。
- Flutter local_record_shelf.dart didUpdateWidget 为新旧 records 生成身份数组。列表为小型横向展示，优先级低于此次有明确分配浪费的原生路径。
- Rust lyric_follow 当前行选择可合并扫描，但现有边界缓存已降低调用频率，时间与重复时钟语义需进一步验证。

上述候选不作为缺陷或已证实设备瓶颈；本次不扩大改动范围。静态审查不是全项目性能/安全认证。
