# 歌曲更多：桌面端行为移植（2026-09-09）

参考：`../BakaMusic/src/common/music-identity.ts` 与 `MusicList/index.tsx`。

## 已接入
- 搜索、歌单、播放页等共用 `showTrackActions` 入口展示 ID、作者、专辑及分享。
- Rust `music_identity.rs` 负责字段优先级、空值处理、数字 ID 字符串化、ID/MID 去重展示、多作者拆分、复制 JSON 和跳转实体。
- ID 单击/长按复制；作者/专辑单击进入现有 `CollectionPage`，长按复制桌面格式的完整 ID JSON（包含平台和名称，不只是一个裸 ID）。多作者单击展开选择，子项单击进入页面、长按复制该作者；父项长按复制完整作者列表。
- 本地歌曲、缺少作者/专辑 ID 时沿用桌面复制名称行为；无 album 时隐藏专辑行。
- Rust 分享优先调用插件 `getMusicDetailPageUrl`，异常/空值/非字符串时使用桌面平台链接规则。保留插件参数原始 ID 类型和私有字段。
- Android 通过 ACTION_SEND 调起系统分享面板；启动失败则复制分享文本。取消已经打开的分享面板不会额外复制。本地歌曲隐藏分享。
- Flutter 仅负责菜单渲染、手势、页面路由、剪贴板和平台分享调用，无新增 JS 运行逻辑。

## 验证
- `node scripts/gen-music-identity-parity.cjs`：从真实桌面 TypeScript 生成 138 组信息用例与 444 组分享用例，Rust 对比包括复制 JSON 字符串。
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib`：20 项通过，包括上述 582 组差分数据及插件分享成功/异常/非字符串/未安装测试。
- Flutter 测试：菜单单击/长按/右键兼容、复制结果、多作者选择和路由参数、缺少目标回退、系统分享及剪贴板失败分支。
- Android arm64/x86_64 Rust 动态库已重建；ARM64 Debug APK 构建通过。

## 验证边界
- 尚未在实体手机逐一验证第三方分享接收应用、真实平台作者/专辑接口及插件网络返回；页面数据仍取决于插件的 getArtistWorks/getAlbumInfo 实现。
- 本记录仅覆盖歌曲更多菜单功能，不表示整个应用原生迁移或其他桌面功能已达到完整对等。

## 导入歌曲的插件名称（2026-10-19）

导入歌曲使用内部插件注册 ID 关联播放来源，原菜单误把这个 ID 用作平台名称。
现在 Flutter 从已安装插件目录提供 `platformName`（含停用插件的缓存元数据），
Rust 使用该名称生成 ID 标题及歌曲、作者、专辑的复制 JSON。例如：

```json
{"platform":"网易云音乐","name":"我不难过","id":"287398"}
```

显示名称覆盖曲目中可能残留的同名字段，不解析注册 ID 中的订阅地址来猜测名称。
导航实体继续携带内部注册 ID，原始曲目、数值 ID、导入来源和已保存歌单均不改写，
已有歌单更新客户端后即可显示正确名称，无需重新导入。缺少目录名称的旧数据沿用原平台字段。

验证：Windows / Flutter `D:/flutter` / Rust 1.99.0，Rust `music_identity` 4 项通过
（含桌面 138 组身份与 444 组分享差分用例）；新构建 FFI DLL 下
`track_identity_menu_test`、`track_identity_navigation_test`、`landscape_song_details_test`、
`localization_test` 共 28 项通过。覆盖真实插件导入、启用/停用后恢复目录、复制名称、
原始曲目不变及跳转内部 ID；相关 Dart 静态分析通过。
本次未安装 Android 构建，真机验证待包含本提交的新客户端。
