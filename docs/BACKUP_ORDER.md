# WebDAV / 本地备份顺序修复（2026-09-13）

## 对齐依据

- 桌面端 `src/renderer/core/music-sheet/repository.ts` 的
  `restoreSheetDetails` / `writeImportedSheet`：合并恢复将歌单按输入数组顺序
  追加，曲目以数组下标保存 position；自定义排序 `None` 保留该排列。
- Flutter 的 WebDAV 与本地文件入口共用 `LibraryService.importBackup` /
  `exportBackup`。传输层没有反转数组。

## 本次修复

- 原逻辑逐个创建歌单、按创建时间倒序展示，整批恢复的歌单因此反序。
  改用数据库已有 sort 字段：恢复按来源顺序追加，手动创建仍置顶。
- 数据库 v3 → v4 为已有歌单分配稳定排名，保留升级前的展示方向。
  不猜测并翻转历史数据；旧版本已恢复的排列不会自动修正。
- 自定义拖拽顺序原先只存在页面偏好中。导出现在使用同一偏好键，复用
  `NativeCollectionOrder` 的 Rust 计算结果，覆盖普通歌单和收藏。
  已删除曲目不导出，新增曲目按既有 Rust 规则补入，平台身份保持独立。
- 导出显式写入 `sortType: None`，防止历史桌面排序元数据覆盖已导出的数组。
  未选择自定义排序时仍导出底层顺序；标题、作者、倒序视图不作为备份排列。

## 验证

- Windows 主机运行：
  `flutter test --no-pub test/playlist_order_test.dart test/playlist_order_migration_test.dart test/playlist_import_storage_test.dart test/collection_sort_test.dart`
  — 12 项通过。
- 对本次 7 个 Dart 文件运行 `flutter analyze --no-pub` — 无问题。
- 覆盖数据库升级、恢复批次追加、自定义曲目二次往返、收藏、跨平台身份、
  重复曲目、失效自定义项及现有拖拽/筛选页面回归。
- 尚待用户实际 WebDAV 备份和设备端恢复验证。此处记录为主机验证，
  不代表真机验证或与桌面端所有恢复模式完全一致。

## 使用提醒

已被旧逻辑导入为反序的歌单可先导出留档，再删除对应副本并从原始备份恢复。
当前恢复仍是合并模式，直接重复导入普通歌单会新增副本；收藏仍沿用去重合并。
