# BakaMusic 插件体系移植

## 非脚本导入响应（2026-10-19）

普通插件与 LX 音源导入要求 JavaScript 源码。Rust 在类型探测前拒绝纯 JSON 对象/数组及网页，并提示获取直接返回 JS 的音源链接；将订阅列表或接口错误响应切换为另一种插件类型不能使其生效。错误提示不回显响应内容中的地址或 Key。此检查不验证插件自身所需的 API Key 是否有效，也不自动展开订阅列表。

## 当前运行链

- 首次启动为空插件库，不再读取或打包 `reference/harvested/lx-plugins`。
- 已删除 FFI 内的七平台白名单、固定源站及 `requestMusicUrl` 远程接口注入。
- 设置 → 插件管理：JS 文件、地址、订阅 `{plugins:[{url}]}`、代码粘贴导入；显式选择普通/LX 或自动检测。
- JS 源码、来源、用户变量、启用状态保存在本地 `plugins.sources.v1`；重启无需重新下载。
- Flutter 向 Rust 传入完整安装记录和导入/开关意图；Rust 验证并统一启用状态后，仅将 enabled registry 原子换入。加载或保存失败保留原状态。
- 普通插件按 `module.exports.platform` 路由，搜索结果和备份保留原版平台名称以及 number/string 原始 ID。
- 搜索候选来自实际声明 `search` 的已启用普通插件，LX 不伪装搜索平台。支持普通插件 `getMusicInfo` 补全。
- 普通插件环境：`env.getUserVariables()`、`env.userVariables`、`os/appVersion/lang`、`__musicfree_require`；UI 展示声明的配置字段及宿主日志。
- 新导入的 LX 音源默认关闭；开启即用于播放解析，同一时间只开启一个，开启另一个时原音源自动关闭。
- 关闭或删除当前 LX 后回到普通插件；未声明的平台也继续使用普通插件。普通插件的开关互不排斥，搜索、详情和歌词职责保持不变。
- LX `inited/request/updateAlert` 事件、source/action/quality 校验、callback HTTP、Buffer、MD5/AES/raw RSA/随机数、zlib inflate/deflate 已接入 QuickJS。
- 播放地址的请求头保留到播放器/下载器。

## LX 开关与状态恢复（2026-09-12）

- 插件卡片只保留开关，移除“使用/使用中”操作；顶部“播放解析”为状态展示，不再单独重置播放源。
- 自动识别和显式 LX 导入都先验证脚本、保存名称/版本/说明和快照，再以关闭状态入库。导入其他 LX 不影响正在使用的音源。
- 更新保留原开关状态与排序；关闭的插件更新后仍关闭。LX 开关保存期间按整组处理，预览也始终最多开启一个。
- Rust `plugin_activation` 处理默认关闭、排他启用和旧状态归一化；Dart 仅保存返回的完整注册表，播放源由已启用目录推导，避免开关与独立选择字段不一致。
- 旧 `plugins.selectedLx` 存在时仅保留该音源原本有效的开启状态；指向关闭或缺失记录时全部关闭。没有旧选择字段而存在多个开启记录时按安装顺序保留第一个。保存成功后移除旧字段。
- 冷启动和手动恢复执行同一规则；失败的导入/更新/切换保留原音源，写入失败时同步恢复偏好缓存，所有 LX 关闭后重启仍使用普通插件。

本次回归覆盖 Rust 激活规则与真实宿主原子加载、Flutter 真实 FFI 的导入/切换/更新/回滚/恢复和播放路由，以及 320/900 像素宽度的开关交互。设备播放听测仍待验证。

主机验证：
- `cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib`：89 通过，1 个既有在线测试跳过。
- `flutter test --no-pub --concurrency=2`：工作区全量 654 项通过。
- `flutter analyze --no-pub`（插件页面、桥接与相关测试路径）：通过；修改的 Dart 文件格式检查和新增 Rust 模块格式检查通过。
- `$env:CARGO_BUILD_JOBS='1'; ./scripts/build-plugin-android.ps1`：Android arm64-v8a / x86_64 原生库编译通过，已更新本地 `jniLibs`，未提交二进制产物。
- 全量检查初次默认并行遇到内存不足，后续使用低并发与工作区临时目录重跑；日志保存在忽略目录 `artifacts/lx-plugin-activation/`，不随源码提交。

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
LX HTTP 已独立接入 Rust 传输：保留非 2xx 响应、原始字节、状态说明，支持表单与 multipart formData；取消会释放传输并交付一次错误回调。PC 对齐进度与剩余差异见 `docs/LX_DESKTOP_PARITY.md`。
订阅当前支持批量导入及逐插件更新，未实现上游完整订阅管理/定时刷新和更新提示弹窗。
用户变量随本地插件记录保存，不是系统密钥库；备份 v3 按来源地址恢复插件，不携带本地 JS 和变量。

测试使用可复现的本地协议样例；第三方脚本及远程服务逐一实测、真机音频切换听测仍需继续。

GPL 源码移植许可见 `docs/licenses/BakaMusic-GPL-3.0.txt`。
