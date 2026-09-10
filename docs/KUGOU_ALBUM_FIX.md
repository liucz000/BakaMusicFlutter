# 酷狗专辑搜索修复

原因：酷狗 searchAlbum 使用 cheerio.load(albumname).text()，宿主仅实现 Collection.text，缺少加载后 API 的文档级 text，导致 QuickJS 抛出 not a function。

修复：补充加载后 API 的 text，复用 mini-DOM 文本提取及实体解码，不修改用户插件。

验证：相同设备插件在真实 FFI 中以 Jay / album 搜索，修复前复现错误，修复后返回真实专辑列表。增加离线 FFI 回归，覆盖高亮标签、HTML 实体、纯文本、空文本、中文及集合文本。

全量 Flutter 测试 122 项通过。重编 arm64-v8a / x86_64 原生库并构建 APK，已覆盖安装至 127.0.0.1:5559，保留应用数据。
