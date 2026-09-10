# BakaMusic 插件体系移植

## 当前运行链

- 首次启动为空插件库，不再读取或打包 `reference/harvested/lx-plugins`。
- 已删除 FFI 内的七平台白名单、固定源站及 `requestMusicUrl` 远程接口注入。
- 设置 → 插件管理：JS 文件、地址、订阅 `{plugins:[{url}]}`、代码粘贴导入；显式选择普通/LX 或自动检测。
- JS 源码、来源、用户变量、启用状态保存在本地 `plugins.sources.v1`；重启无需重新下载。
- 更新/启停/删除用完整 enabled registry 原子换入；加载失败保留旧 registry。
- 普通插件按 `module.exports.platform` 路由，搜索结果和备份保留原版平台名称以及 number/string 原始 ID。
- 搜索候选来自实际声明 `search` 的已启用普通插件，LX 不伪装搜索平台。支持普通插件 `getMusicInfo` 补全。
- 普通插件环境：`env.getUserVariables()`、`env.userVariables`、`os/appVersion/lang`、`__musicfree_require`；UI 展示声明的配置字段及宿主日志。
- 显式选择一个 LX 音源。未声明的平台继续使用普通插件，不暗中选择其他 LX 脚本。
- LX `inited/request/updateAlert` 事件、source/action/quality 校验、callback HTTP、Buffer、MD5/AES/raw RSA/随机数、zlib inflate/deflate 已接入 QuickJS。
- 播放地址的请求头保留到播放器/下载器。

## 上游代码与音质

`rust/crates/baka-plugin-host/src/lx_adapter.js` 来自原版
`src/shared/plugin-manager/lx-adapter.ts` 的 TypeScript 去类型转换，保留头部解析、
QQ/Migu 字段、Kugou 分音质 hash、`types/_types/meta.qualitys/meta._qualitys` 映射。

重新同步：

```powershell
node scripts/port-lx-adapter.cjs ../BakaMusic
```

音质键及显示文字以原版 `src/common/constant.ts` 为基础，并补齐酷我插件及
`download-extension.ts` 已使用的 `96k`。由低到高：

`96k / 128k / 192k / 320k / flac / flac24bit / hires / vinyl / dolby / atmos / atmos_plus / master`

设置、播放器音质菜单、降级阶梯与下载器使用同一套键；播放与下载共享偏好解析器。
播放器音质按钮显示解析成功的档位，切换重新解析并保留当前位置及暂停状态。

## 验证与构建

```powershell
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib
cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib
cargo build --manifest-path rust/Cargo.toml -p baka-ffi
Copy-Item rust/target/debug/baka_ffi.dll baka_ffi.dll -Force
flutter test
flutter analyze
./scripts/build-plugin-android.ps1
flutter build apk --debug
```

测试包含：空启动、任意文件名插件导入、同平台冲突/失败回滚、启停/删除、持久化恢复、
配置变量、日志、订阅相对 URL、数值 ID、LX 初始化、QQ 曲目信息、Kugou hash、
AES/随机数/zlib、全部音质顺序、320/900 宽度插件页布局。

## 兼容边界

这是 Flutter/Rust 的实际运行移植，不是把 Electron/Node VM 嵌入 Android。
现有 QuickJS 普通插件模块 shim 仍有边界：完整 Node URL、webdav、cookie 管理、
`musicfree/storage` 和完整 cheerio/dayjs/axios 扩展 API 尚未达到原版全覆盖。
LX HTTP 的取消句柄停止回调交付，底层请求在超时或完成时释放；multipart formData 尚未接入。
订阅当前支持批量导入及逐插件更新，未实现上游完整订阅管理/定时刷新和更新提示弹窗。
用户变量随本地插件记录保存，不是系统密钥库；备份 v3 按来源地址恢复插件，不携带本地 JS 和变量。

测试使用可复现的本地协议样例；第三方脚本及远程服务逐一实测、真机音频切换听测仍需继续。

GPL 源码移植许可见 `docs/licenses/BakaMusic-GPL-3.0.txt`。
