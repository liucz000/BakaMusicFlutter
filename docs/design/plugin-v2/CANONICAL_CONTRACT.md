# V2-only 插件身份与解析器契约

2026-11-28：V2 是统一创作与执行契约，旧 Baka/MusicFree 执行器停用。现有 LX 脚本（含混淆脚本）必须继续原样导入运行，由兼容包装适配到 V2 宿主，无需作者改写。

**实施状态：原生宿主与 Flutter 注册表使用 V2 契约，同时保留现有 LX 脚本导入、原样执行、更新和恢复。** Rust、Dart 与发布检查器共享身份、清单及绑定测试数据。具体实现、测试证据和仍待设备验证的功能分别见 SPEC.md 与 UPGRADE_RECOVERY.md。

## 身份只有一个来源

| 字段 | 意义 | 约束 |
|---|---|---|
| `manifest.id` | 插件包的唯一稳定身份 | 小写 ASCII 反域名，至少两段，最多 128 字节；每段以字母开头，其余为字母、数字或 `-` |
| `manifest.name` | 显示名称 | 非空，最多 128 个 Unicode 标量；不参与路由 |
| `manifest.author` | 原作者与维护者署名 | 必填、非空，最多 256 个 Unicode 标量；重写不能丢弃原署名 |
| `sourceId` | provider 与 resolver 约定的协议命名空间 | 小写字母开头，最多 64 字节，字母数字段之间可用单个 `.` 或 `-` 分隔 |
| `EntityRef.providerId` | 歌曲、歌单或其他实体所属插件包 | 必须是精确包 ID，不接受显示名或网址 |
| `EntityRef.kind` | 实体类别 | `music/album/artist/sheet/lyric/chart` |
| `EntityRef.id` | 来源原始业务 ID | 非空字符串或安全范围整数；不做统一字符串转换 |
| `srcUrl` 等安装定位信息 | 获取插件更新的地址 | 不生成包 ID，不决定实体归属 |

新主插件仓库为 `D:/Github/Music/baka-plugins`。其包 ID 在重写时明确固定；不能从文件名、安装地址、API key、随机值或显示名生成。相同包 ID 更换下载地址、改名或升级后仍是同一个包；不同包即使支持同一来源，也不能合并收藏或替换歌曲归属。

`sourceId` 是插件之间约定的数据协议，不是客户端中的平台别名表。例如来源参数 `tx`、酷我 ekey 字段或 Apple 回调字段，由插件自己转换。协议发生不兼容变化时使用新的 `sourceId`，不能悄悄重定义已有协议。

JSON 中数字 `7`、`7.0`、`7e0` 规范化为相同整数；字符串 `"7"` 是另一个 ID。数值范围为 `±9007199254740991`，拒绝小数和越界值，避免 QuickJS、Rust、Dart 之间失真。原始字符串可以很长；稳定包 ID 不代表下载任务 ID 已经满足长度约束。

实体引用只包含身份：

```json
{"providerId":"org.example.catalog","kind":"music","id":"song-123"}
```

标题、封面、歌曲总数、解析器和请求地址都不进入身份。分页请求应保存开始请求时的实体引用与插件上下文，不能因为界面补充了 `songCount` 等展示字段而改变下一页游标的作用域。

## 两种插件包

provider 负责搜索、实体信息、歌单、榜单、歌词、评论、导入、分享、识曲和账号等能力；只声明已实现的能力。每个包声明一个 `sourceId`。

```js
manifest: {
  apiVersion: 2, kind: 'provider',
  id: 'org.example.catalog', sourceId: 'example.v1',
  name: 'Example Music', author: 'Original author / maintainer', version: '2.0.0',
  capabilities: ['search', 'collections.members', 'lyrics.get',
    'media.prepare', 'media.resolve']
}
```

resolver 负责获取媒体地址及其必要回调，声明支持的协议 `sources`，必须实现 `media.resolve`，可选 `media.video` 和 `media.license`。禁止声明搜索、歌词、歌单、账号等 provider 能力。普通 V2 包没有 `globalThis.lx`、旧事件或旧初始化；原样 LX 导入的兼容包装在专属作用域提供 LX API，详见 [LX 导入与恢复](UPGRADE_RECOVERY.md)。

```js
manifest: {
  apiVersion: 2, kind: 'resolver',
  id: 'org.example.resolver', sources: ['example.v1'],
  name: 'Example resolver', author: 'Resolver author', version: '1.0.0',
  capabilities: ['media.resolve']
}
```

两类包均使用 `// @baka-provider 2` 文件标记、同步 `module.exports = {manifest, handlers}` 导出、分组命名 handler、通用原生 SDK 和独立更新机制。标记负责选择加载方式，经过求值的清单才是身份校验依据。

必须完整保留 `description/homepage/license/hints/userVariables`、搜索类型、音质、视频清晰度、主键及出处信息。原生和 Dart 清单是经过校验的不可变快照，不能在校验后通过修改嵌套数组或对象改变已确认身份。`platform/providerId/legacyPlatforms` 不得作为清单别名。

## 显式绑定与取流

绑定记录只有两个精确包 ID：

```json
{"providerId":"org.example.catalog","resolverId":"org.example.resolver"}
```

每次使用时验证包存在且启用、种类正确、注册表没有重复 ID、解析器支持 provider 的 `sourceId`，且 provider 声明 `media.prepare`。provider 不能绑定到另一个 provider；相同显示名或来源名不能替代精确 ID。允许不同 provider 使用不同 resolver，取消全局 LX 单选。

绑定后的调用顺序：

1. 对原 provider 调用 `media.prepare({entity, quality}, sdk)`，取得它生成的 JSON 协议上下文。
2. 对选中的 resolver 调用 `media.resolve({providerId, sourceId, entity, quality, context}, sdk)`。
3. 按原 provider 的实体引用播放、记录历史和执行收藏操作。resolver 只贡献媒体结果，不覆盖原作者、平台展示、歌曲 ID 或导入归属。

未绑定时调用 provider 自己的 `media.resolve`。选中的 resolver 失败时报告本次失败，不遍历其他 provider、不猜测平台、不偷偷换源。修改、禁用或移除插件时，需要让绑定状态和媒体缓存随注册表事务一同失效，不能把新注册表与旧绑定组合发布。

`media.prepare` 中的协议转换、加密包拆解、歌词处理和 ekey 算法依旧由插件提供。客户端只提供 HTTP、字节编码、压缩、哈希、通用密码算法、存储等原语，以及共享的歌词文档解析与渲染流程。不能以重构为由将来源业务规则固定到客户端。

## API 与分页

现有能力分组继续适用，完整请求、结果和通用 SDK 见 [实现规格的能力表](SPEC.md#4-complete-capability-map)及 [types.d.ts](authoring/types.d.ts)。新增 `media.prepare` 是 provider 到 resolver 的协议准备步骤，不是新的客户端平台适配表。

最终只保留命名能力和请求对象；删除 `getMediaSource/getArtistWorks/getMusicSheetInfo` 等位置参数入口以及页码到游标转换层。页面直接传递不透明 `cursor`，从 `null` 开始，返回 `{items,nextCursor,total?}`。普通浏览只加载有限一页；明确的完整导入必须遍历并校验游标、总数和版本，成功后原子提交，不能把局部结果当完整歌单保存。

保留已有 MV、Apple 授权回调、识曲、热搜、每日推荐、账号、评论和链接能力；切换身份体系不代表这些功能可以省略。能力定义、真实插件实现、客户端入口和设备验证必须分别记录，不能用模板 handler 证明产品已完成。

## 安装、更新和数据切换

候选包必须在隔离环境校验种类、清单、能力和包 ID，随后原子替换注册表、元数据和状态。更新地址返回不同 ID 时拒绝覆盖原包；失败保留旧包和旧状态。惰性快照必须包括新的契约/ABI 版本，不能让旧快照绕过新校验。

旧收藏、歌单、历史、播放队列、同步源、备份及缓存通过版本化转换进入新身份空间。只使用明确且唯一的映射；转换未成功不得标记完成。未知或歧义记录保持可恢复、显示为来源不可用，不能删除或在播放时按名字猜测。数据库键必须区分字符串/数值 ID 与实体种类；已经丢失的历史记录不能通过编造 ID 恢复。

用户数据转换属于存储恢复，不是旧 Baka/MusicFree 执行器。移除旧 V1/MusicFree 运行时、npm/DOM 兼容层、旧调用适配器和别名路由；LX 原样导入与执行兼容必须保留，包括混淆脚本的显式 LX 选择。保留原文、身份、设置、停用状态、更新及绑定。共享 HTTP、工作区权限、取消、超时、存储隔离和原生歌词处理仍须保留并验证。

下载 P0 已按[统一设计](DOWNLOADS.md)开始实施：独立任务 ID、字符串 generation、Rust 持久接纳与调度已接入。[实施状态](DOWNLOAD_IMPLEMENTATION.md)逐项记录恢复和发布验收，尚未关闭整个 P0。

## 可执行规范与验证

- Rust：`baka_core::plugin_contract`，对清单、实体引用和绑定进行构造及反序列化校验。
- Dart：[plugin_contract.dart](../../../lib/plugins/plugin_contract.dart)，不可变元数据、实体身份和绑定校验。
- 发布工具：[contract.cjs](authoring/contract.cjs) 与 `check.cjs`，检查清单、handler 和页面结果。
- [共同数据](authoring/contract-vectors.json)覆盖合法/非法清单及实体引用；各语言另测绑定、不可变元数据和失败路径。
- [提供者模板](authoring/minimal-provider.js)、[解析器模板](authoring/minimal-resolver.js)与 Node 联合测试演示准备上下文和显式取流，不连接真实音乐服务。

当前原生运行时与 Flutter 注册表使用 V2 合约。公开主插件位于独立 `baka-plugins/plugins` 仓库，V2 家族使用 `cc.baka.*`；服务端内部插件位于 `LyraMesh/assets/plugins`，使用独立的 `lyra.mesh.*` 家族，不能用其中一方覆盖另一方。此前混合两类实现的 `49cf879` 迁移已撤回，不再作为当前公开仓库的完成依据。来源和验证边界见 [来源清单](authoring/SOURCE_INVENTORY.md)。本目录的 authoring 仅保存类型、检查器、共享合约向量和合成示例，不是第三套生产插件仓库。本机合约、宿主测试及历史构建记录不等于线上部署、真实音源可用或设备播放已验证；识曲、账号交互等产品接入的待办仍见实现规格。
