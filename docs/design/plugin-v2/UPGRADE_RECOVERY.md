# 插件升级后的资料恢复与来源替换

2026-11-27。设计依据为用户选择的“停用原插件 → 选择已安装的新音乐插件 → 确认迁移资料 → 删除旧插件本体”流程。

## 仓库归属

本应用不维护根目录 `plugins` 仓库。规范位于本目录；历史 authoring 工具、SDK 类型、合约测试向量和合成示例归档在 [authoring](authoring/README.md)。共享向量仍供 Rust、Dart 和 Node 测试使用。公开主插件属于 `D:/Github/Music/baka-plugins/plugins`；服务端内部插件属于 `D:/Github/Music/LyraMesh/assets/plugins`。两类插件不能按同名或相同协议相互覆盖。

## 用户流程与数据边界

1. 停用插件保留可识别的原名称与资料入口，展示完整详情及空状态。
2. 用户选择原停用插件，再选择已启用、已安装的音乐 provider。禁止从名称、平台或公共/内部家族关系推断目标。
3. 确认后迁移收藏、歌单、历史、统计、偏好与队列中的来源所有权。只有已证明原始 ID 类型及值相同的条目才能合并碰撞；保留备份。多个含糊的旧所有者标签必须阻止迁移并保留资料。
4. 迁移成功后才能删除所选旧插件本体。资料迁移不发起播放，不改变当前监听会话。

应用导入与启动恢复均不自动迁移 provider 资料所有权；用户明确选择的继任者是唯一目标。确认时固定原所有者与目标包 ID，不得因后续选择变化、同名插件或公共/内部家族关系改变目标。版本化的历史迁移工具仍保留测试，但不在普通导入/恢复路径自动执行。插件更新或新安装不能隐式删除旧资料。

## 当前实施与验证边界

来源替换选择器、迁移确认及 LX 名称、详情、空状态的实施由本次应用变更记录。现有 LX 自动转换成使用当前 SDK 的 V2 resolver 包装源码，原始脚本正文保持不变。已启用来源在实际一次性 V2 宿主中完成初始化后才能交付替换源码；语法错误、初始化抛错及空来源声明均阻止替换并保留原记录。停用来源仅编译语法、不执行正文或网络，并保留停用状态及尚未初始化验证的记录。

原生播放队列已实现 `migrateProviderIdentities` 显式命令：只改提供者字段，保留原始业务 ID 类型、精确顺序、随机播放顺序、当前位置和两类工作区草稿；歌词/封面覆盖一并迁移，不触发播放。实际改动的草稿置为待持久化并替换 checkpoint，避免旧写入确认覆盖新状态。原生队列相关测试 47 项通过、3 项手工基准忽略；新增迁移测试 3 项通过。下载关联由同任务下载模块独立实现与验证，包括已持久化下载任务及保留的历史隔离记录；只对用户明确选择的所有者更新来源关联，不改变任务 ID、字节进度或本地文件。记录见任务审查。界面成功提示不能替代这些持久化边界的证据。主机测试不等于真机、远程服务或在线部署证据。

归档迁移验证：Node 合约 5 项及示例 smoke 通过；Rust plugin_contract 6 项通过；Flutter plugin_contract 10 项通过；文档链接解析通过；全部 8 个可执行/声明/向量文件内容保持不变。未运行外部 Claude 审查。


## LX 的 V1 与 V2 边界

LX 的取流正文与 musicUrl 请求逻辑无需重写。生成的 resolver 在该插件独占的 QuickJS 上下文安装 `lx.on/send/request/utils`、global/window/self 别名、只读设置和受控计时器，让间接 eval、Function 与 constructor 全局查找继续工作。普通 V2 包不运行此兼容初始化，不获得 LX、Buffer 或浏览器全局；不恢复 MusicFree/旧 require 执行器。

转换入口为 `__pluginConvertLegacyLx`。包装使用稳定安装身份派生的包 ID，保留原作者、名称、正文及原版本记录；后续旧格式来源更新保留已经生成的包 ID。provider 的 `media.prepare` 继续提供 source/musicInfo 上下文，resolver 只返回媒体，不改变收藏/歌单实体所有权。启用来源根据实际 inited 声明生成精确协议列表，QQ 的 tx 对应 qq.v1；原 LX 五来源范围为 QQ、网易云、酷狗、酷我、咪咕。

原生转换回归 5 项通过，另有 1 项需显式指定本机文件的探针。覆盖真实 lean V2 宿主执行未改写正文、回调 HTTP/二进制响应、Base64/MD5/AES/随机字节/zlib 压缩解压，拒绝语法/初始化错误、停用来源不执行、局部全局隔离、工作区撤销立即关闭初始化宿主且重新进入后不发出旧延迟请求；两份用户现有 LX 文件均经实际宿主成功初始化五来源。该结果只证明源码转换与初始化，不证明远程取流、歌曲内容或真机播放。自动转换失败时保留旧文件和停用状态，不用虚假成功替代错误。

通用 SDK 尚无单请求 abort 或插件配置/更新提示 UI 回调；回调取消会阻止迟到回调，底层传输由 V2 调用/工作区取消关闭。后台间隔任务遵循当前 V2 调用生命周期，不能声称与旧宿主持续后台任务等价。这些边界保存在内部 conversion 元数据，实际使用相关路径的来源仍需有针对性的回归。

## 2026-11-28 final host validation

- `cargo test -p baka-ffi --lib`: 431 passed, 17 explicitly ignored.
- LX unchanged-source conversion, initialization failure, disabled safety, HTTP callback/binary crypto/compression, stable updates and workspace-revoked initialization are covered in the actual V2 host. Per-request callback cancellation does not provide an immediate independent socket abort; transport still follows host call/workspace cancellation. No remote-source availability or device listening claim is made.
- Focused Flutter plugin/UI/localization suite: 37 passed. Identity/library/download suite: 15 passed. Playback persistence/restore/workspace queue regression is recorded in the task review.
- Full `flutter analyze --no-pub --no-fatal-infos`: passed, informational lints remain; no errors/warnings.
- Built the current host DLL using `cargo rustc -p baka-ffi --lib --crate-type cdylib -- -C link-arg=/DEBUG:NONE` for integration tests. No APK, Apple build or device verification was performed.
- Confirmed targets remain pinned across partial durable writes; stores are recoverable and retryable, not one global transaction. Related live downloads must stop first. Public and internal families retain separate installed IDs and user-selected ownership.

## 2026-11-28 LX compatibility clarification

Existing original and obfuscated LX documents remain directly importable. Explicit LX selection bypasses format detection; marked V2 remains strict V2. The compatibility initializer uses only its package context, captures native timers before publishing wrappers and retains immutable SDK settings for delayed initialization and indirect global lookup. Initialization tests do not establish live remote media availability or device playback.
