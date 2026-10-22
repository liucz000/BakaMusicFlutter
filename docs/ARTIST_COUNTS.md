# 作者页数量显示（2026-10-22）

作者单曲和专辑分别读取 `artistItem.songCount`、`artistItem.albumCount`，兼容当前类型分页响应的顶层 `total` / `totalCount`，保留已有原始 ID 和平台字段。两个总数与已加载列表独立，专辑列表返回的作者单曲统计也可补齐单曲总数。作者的含糊 `worksNum` 不再猜测为单曲数。

缺少统计时显示“已加载”，部分作品列表停止分页后也不声称已加载全部。网易云热门歌曲和 JOOX 作者列表仍可能是预览，总数正确不代表列表已经全量获取。咪咕经搜索筛选得到的专辑没有精确统计时保持未知。播放队列行为没有扩大。

需要配合 baka-plugins 新协议版本使用；七个分发插件与额外八个独立版本的具体变化、curl 字段与样本记录见相邻 baka-plugins 仓库的 `docs/ARTIST_TOTALS_20261022.md`。

验证：共享 SDK `D:\flutter`；修改的服务、页面、测试通过 `flutter analyze --no-pub`。执行作者、工作区详情、详情头部、横竖屏、发现/大列表和排序六个测试文件，共 37 项通过；包括通过真实 Rust 插件宿主传递元数据和真实 CollectionPage 切换/继续加载。插件仓库 `npm test` 77 项通过。没有进行设备验证或线上发布。

测试命令：

```powershell
D:\flutter\bin\flutter.bat test --no-pub test/artist_albums_test.dart test/workspace_collection_pages_test.dart test/collection_header_layout_test.dart test/collection_orientation_regression_test.dart test/discovery_and_large_collection_test.dart test/collection_sort_test.dart
```
