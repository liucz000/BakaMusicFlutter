# 搜索与大歌单 UI 联调（2026-09-08）

## 功能
- 搜索采用插件 `supportedSearchType` 能力，映射 music / album / artist / musicSheet；不支持的分类禁用。
- 搜索历史保存在 search.history.v1。热搜只调用插件导出的 getHotSearch / getHotSearches / getHotSearchList / getHotSearchWords / hotSearch，支持字符串列表及 data/list/hots 等容器。无接口时显示空状态，不内置热词。
- 搜索结果显示每首歌曲实际声明的最高音质，徽标封顶 HR；未声明音质不显示徽标。
- 专辑、歌单及作者作品详情共用顶部封面、异步取色渐变和懒加载列表；支持分页、重试、过滤和排序。
- 插件管理区分普通插件与 LX，保留导入、更新、启停、变量、日志和删除。

## 性能处理
- 移除歌曲 Column 全量构建，使用 SliverList.builder。
- 收藏判断使用集合索引；批量加入歌单使用数据库事务。
- 大量曲目 JSON 转换和播放队列持久化编码移到 isolate。
- 封面字节缓存限制为 72 项 / 24 MiB；网络响应超时 20 秒。

## 验证
- flutter analyze：通过。
- Flutter 全量测试 105 项通过，包含搜索页 Material 容器回归测试。
- 750 / 3000 首 widget 测试：初次构建少于 25 行，滚动新增少于 40 行。
- ADB 127.0.0.1:5559：实际通过 URL 导入临时 fixture 插件，热搜由其接口返回，验证四类搜索、HR 徽标、750 首歌单 / 专辑 / 作者详情；连续 8 次滑动到第 48–55 首，界面继续响应。
- artifacts 下保存搜索、插件管理、750 首详情截图。fixture 仅用于调试，不打包为内置插件。
- 本次设备使用 debug 构建。gfxinfo 记录仅供排错，不等同 Flutter raster/UI 帧耗时，不据此宣称 release 帧率或全部第三方插件兼容。

