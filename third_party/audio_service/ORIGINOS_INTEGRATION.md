# BakaMusic · 原子随身听适配指南

> **适用范围**：Android 原子随身听、原子岛音乐控制及相关系统媒体入口。
>
> **记录日期**：2026-11-02。实现基线为 `7ea077d`，包含此前的收藏修复与通知栏顺序恢复。
>
> **证据原则**：区分源代码实现、APK 静态分析、主机测试和用户真机反馈；四者不能互相替代。

本文汇总 BakaMusic 原子随身听适配的架构、协议、实现位置、问题定位、版本对比与验收方法。它是项目维护文档，不是 vivo 官方 SDK 文档。私有协议来自用户提供的系统 APK 与汽水音乐参考 APK，关键判断已回到 DEX 指令核对。

---

## 目录

1. [当前状态与边界](#status)
2. [整体架构与设计原则](#architecture)
3. [协议速查表](#protocol)
4. [服务发现与应用准入](#discovery)
5. [收藏适配](#favorite)
6. [播放模式适配](#modes)
7. [播放列表与点歌](#queue)
8. [歌词适配](#lyrics)
9. [普通通知栏与原子岛的位置关系](#notification)
10. [17.0.9.1 与 17.0.9.5 的对比](#versions)
11. [诊断与排障](#diagnostics)
12. [验证、构建与交付](#validation)
13. [维护清单与变更索引](#maintenance)

<a id="status"></a>

## 1. 当前状态与边界

### 1.1 功能状态

| 功能 | 当前实现 | 已有证据 | 仍需关注 |
| --- | --- | --- | --- |
| 服务发现 | 在现有导出媒体服务上声明 vivo 发现 action | Manifest 合并结果、最终 APK 校验、系统 DEX | 系统进程可能保留升级前的扫描结果 |
| 收藏／取消收藏 | 标准心形评分、双评分字段、能力位声明 | 主机回归；用户确认重启后原子岛收藏恢复 | 未单独记录每种曲源、每个入口的真机结果 |
| 播放模式 | 列表、单曲、随机三种目标状态 | Android、Dart、Rust 回归 | 三种模式逐项真机验收 |
| 当前播放列表 | 完整队列、OEM 分页、列表点歌 | 分页、旧协议转换、点歌映射回归 | 长队列、多页与快速切歌的真机表现 |
| 原子随身听歌词 | Rust 导出的原文逐行 LRC | 在线歌词边界、本地歌词、生命周期回归 | 具体曲源与设备上的同步表现 |
| 普通通知栏顺序 | 桌面歌词在前，收藏在最后 | 顺序与心形语义回归 | OEM 自身布局可能采用固定位置 |

用户随后反馈 **17.0.9.1 适配良好**。该反馈是整体体验确认，不等于上表所有细分场景均已逐项留证。

### 1.2 已知边界

- 原子随身听歌词目前输出原文逐行文本，不输出逐字标签、翻译和罗马音。
- 原始歌词中由 Rust 解析器处理的 offset 已体现在时间轴中；应用内另行设置的用户歌词偏移，尚未导出到此 OEM 歌词视图。
- 当前接入的是播放队列，不是“本地音乐库”或“收藏歌单”的完整浏览接口；不声明尚未实现的列表能力。
- 超过 64,000 个 UTF-16 code unit 的歌词会清空输出，避免向 Binder 发送过大的文本；不会截断后发送残缺 LRC。
- MV 占用会话时，不向它套用音乐收藏、音乐队列选择与音乐歌词写入。
- 17.0.9.5 的收藏异常目前只有用户反馈，尚未建立可复现的运行时原因，详见[版本对比](#versions)。

<a id="architecture"></a>

## 2. 整体架构与设计原则

```mermaid
flowchart TB
    R["Rust 播放核心<br/>队列、循环、随机、歌词解析与导出"]
    D["Dart PlayerService / BakaAudioHandler<br/>转发操作、发布权威状态快照"]
    A["Android AudioService<br/>Media3 MediaLibrarySession + SessionPlayer"]
    L["Media3 legacy 兼容层<br/>MediaBrowser / MediaController / 平台媒体会话"]
    O["原子随身听 com.vivo.musicwidgetmix<br/>服务发现、能力读取、控制分发"]
    S["原子岛 / 锁屏 / 其他系统展示入口"]
    R -->|状态与歌词| D
    D -->|队列、元数据、播放状态| A
    A --> L
    L --> O
    O --> S
    S -->|用户操作| O
    O -->|评分、播放模式、浏览与点歌| L
    L --> A
    A -->|已有回调| D
    D -->|设置目标状态或播放索引| R
```

### 2.1 职责分配

| 层 | 负责 | 不应重复实现 |
| --- | --- | --- |
| Rust | 播放队列、随机顺序、循环状态；歌词解密、解析、修复、时间与文本序列化 | 不在 Java/Dart 新建另一套队列算法或歌词解析器 |
| Dart | 将系统操作转给现有业务入口；发布队列和歌词；处理异步来源一致性 | 不在 OEM 适配里复制曲源解析与收藏存储逻辑 |
| Java / Media3 | 系统协议、类型转换、能力声明、命令校验、媒体浏览 | 不持有独立的业务队列权威状态 |
| 原子随身听 | 选择控制器、读取能力、组织自己的界面 | 应用不能依赖通知栏按钮位置来控制它的布局 |

### 2.2 核心实现文件

以下路径均相对仓库根目录；点击可直接查看源码。

| 文件 | 作用 |
| --- | --- |
| [AndroidManifest.xml](../../android/app/src/main/AndroidManifest.xml) | 声明同一个导出的媒体服务及 vivo 发现 action |
| [OriginOsMediaAdapter.java](android/src/main/java/com/ryanheise/audioservice/OriginOsMediaAdapter.java) | 私有协议常量、能力位、模式映射、系统控制器身份校验 |
| [AudioService.java](android/src/main/java/com/ryanheise/audioservice/AudioService.java) | 评分元数据、队列发布、歌词会话 extras、通知与命令声明 |
| [Media3SessionCallback.java](android/src/main/java/com/ryanheise/audioservice/Media3SessionCallback.java) | 连接、评分、播放模式、浏览分页、点歌解析与歌词补发 |
| [SessionPlayer.java](android/src/main/java/com/ryanheise/audioservice/SessionPlayer.java) | 将现有队列和状态映射为 Media3 Player 视图 |
| [player_service.dart](../../lib/services/player_service.dart) | 系统媒体 ID、队列快照、模式与点歌回调、歌词元数据 |
| [bluetooth_lyric_service.dart](../../lib/services/bluetooth_lyric_service.dart) | 复用既有歌词加载链路，独立发布 OEM 全文歌词 |
| [bridge.dart](../../lib/rust/bridge.dart) | 接收 Rust 的 `systemLrc` 字段 |
| [playback_queue.rs](../../rust/crates/baka-ffi/src/playback_queue.rs) | 原子的 `originMode` 目标状态命令 |
| [export.rs](../../rust/crates/baka-plugin-host/src/lyric_native/export.rs) | 从修复后的原生模型输出逐行 LRC |
| [lyrics.rs](../../rust/crates/baka-ffi/src/local_library/lyrics.rs) | 本地歌词结果中提供相同的 `systemLrc` 契约 |

<a id="protocol"></a>

## 3. 协议速查表

### 3.1 发现、浏览与控制

| 项目 | 精确值 | 使用方式 |
| --- | --- | --- |
| 系统应用包名 | `com.vivo.musicwidgetmix` | 控制器识别及包可见性查询 |
| 服务发现 action | `com.vivo.musicwidgetmix.support.service` | 声明在现有导出媒体服务上 |
| 浏览根 ID | `VIVO_MUSIC_MIX_ROOT` | 对应系统浏览请求 |
| 当前列表 ID | `vivomusicmix_current_list` | 订阅、分页读取播放队列 |
| 能力字段 | `vivomusicmix.media.metadata.support_event` | 元数据中的 `long` |
| 模式字段 | `vivomusicmix.media.metadata.LOOP_MODE` | 发布为元数据 `long`；命令参数为 `int` |
| 模式命令 | `vivomusicmix.media.action.PLAY_MODE` | 通过 `sendCustomAction` 发起 |
| 页码字段 | `vivomusicmix_key_media_page` | 从 0 开始请求；返回条目中携带下一页页码 |
| 后续页标记 | `vivomusicmix_key_has_more` | 返回条目 extras 中的 `boolean` |

### 3.2 当前能力位

| 数值 | 十六进制 | 当前用途／证据范围 |
| ---: | ---: | --- |
| `1` | `0x001` | 当前音乐能力组合的一部分；不单独作为收藏或歌词的判断依据 |
| `2` | `0x002` | 基础能力；系统 `w6.n.O()` 用它判断时间信息支持，并额外检查时长 |
| `4` | `0x004` | 沿用参考应用的基础能力组合 |
| `8` | `0x008` | 歌词支持；系统歌词辅助类读取该位 |
| `16` | `0x010` | Seek 支持；系统 `w6.n.N()` 读取该位，并额外检查时长 |
| `64` | `0x040` | 收藏支持；收藏按钮启用的直接判断条件 |
| `128` | `0x080` | 播放模式能力 |
| `256` | `0x100` | 当前播放列表能力 |

当前音乐元数据声明：

```text
479 = 1 | 2 | 4 | 8 | 16 | 64 | 128 | 256
```

早期收藏阶段使用 `70 = 2 | 4 | 64`。日志中的 `70` 和 `479` 可以辅助区分适配阶段，但不能代替 APK 身份确认，也不能证明系统最终读取了同一个值。

没有心形评分的元数据目前只保留基础值 `6`。不要为了“先把按钮显示出来”直接复制参考应用的全部能力位；每个声明都应有对应实现和验收场景。

### 3.3 歌词会话 extras

| 键 | 类型 | 值／含义 |
| --- | --- | --- |
| `vivomusicmix.meida.extra.key.action` | `String` | `vivomusicmix.extra.lrc_change` |
| `vivomusicmix.extra.key.meidia_id` | `String` | 与当前会话媒体 ID 对应 |
| `vivomusicmix.extra.key.lyric` | `String` | 原文逐行 LRC；空字符串表示清空 |

> **不要修正键名拼写。** `meida`、`meidia_id` 是样本中实际使用的协议字符串，改成英语正确拼写会失去兼容性。

<a id="discovery"></a>

## 4. 服务发现与应用准入

### 4.1 为什么只补元数据不够

17.0.9.1 的原子随身听通过以下路径选择应用控制器：

```text
MainApplication.s0()
  └─ queryIntentServices("com.vivo.musicwidgetmix.support.service")
      └─ 将匹配服务的应用包名加入 v0
          └─ controller.d3.a(...)
              ├─ 在 v0 中：CooperateController（b0）
              └─ 其他未知应用：通用 MediaSessionController（z2）
```

通用控制器按 Seek 支持发布能力 `7` 或 `23`，两者都不包含收藏位 `64`；它继承的收藏处理是空实现。应用即使已发布心形评分和 `support_event=70`，也不代表该通用分支会使用这些能力。

### 4.2 Baka 的声明方式

在同一个导出的 `AudioService` 上，保留标准浏览／会话入口，并添加独立的 vivo 发现 filter：

```xml
<intent-filter>
    <action android:name="android.media.browse.MediaBrowserService" />
    <action android:name="androidx.media3.session.MediaSessionService" />
</intent-filter>
<intent-filter>
    <action android:name="com.vivo.musicwidgetmix.support.service" />
</intent-filter>
```

没有额外创建一个业务媒体服务，也没有建立第二个播放会话。`b0.n0()` 通过同一个 action 查找导出的组件，随后使用 MediaBrowser 连接。

### 4.3 白名单应怎样理解

系统样本中存在多种名单，它们不是一个统一开关：

| 名单 | 来源与用途 |
| --- | --- |
| `music_app_white_list` | 配置 JSON，用于构造合作、常驻、锁屏等分类 |
| `framework_support_list` | 内置资源数组，包含汽水等应用 |
| `lock_cooperation_list` | 内置锁屏合作数组 |
| `custom_insert_music_white_list` | 来自发现 action 的应用扫描结果 |
| `music_black_list` | 内置排除项 |

已检查的自发现方法 `MainApplication.s0()` 不校验注册 token 或厂商签名。当前没有证据表明 Baka 必须申请额外的收藏白名单；也不能把该方法没有校验，扩大为“所有 vivo 平台入口永远没有准入要求”。

### 4.4 升级后的刷新

用户实际确认：安装发现 action 修复后，重启手机，收藏恢复正常。这个结果支持服务扫描状态需要刷新的判断。

因此升级验收应包含重启后重新播放。不要仅凭安装完成后一张仍为灰色的旧卡片，立即认定新协议失败；同时也不要把“用户说重启过”当成已经取得系统内部扫描结果。

<a id="favorite"></a>

## 5. 收藏适配

### 5.1 完整链路

```text
原子岛收藏入口
  → 原子随身听读取当前能力，检查 bit 64
  → CooperateController.L(boolean)
  → TransportControls.setRating(HeartRating)
  → Media3SessionCallback.onSetRating(...)
  → BakaAudioHandler.setRating(...)
  → 既有收藏业务入口
  → 发布新的心形评分，系统更新显示
```

### 5.2 必须同时保留的内容

| 内容 | 原因 |
| --- | --- |
| 收藏能力位 `64` | 告诉系统当前歌曲支持该操作 |
| `android.media.metadata.RATING` | 原子随身听 `b0.l0/p0` 从这里读取收藏状态 |
| `android.media.metadata.USER_RATING` | 保持标准用户评分语义与 Media3 转换 |
| 已评分的心形目标值 | 明确表达“设为已收藏”或“设为未收藏” |
| 标准评分回调 | 接住 OEM 发来的评分操作 |
| stale media ID 校验 | 防止旧歌曲请求写到当前歌曲 |

普通通知栏自定义 `toggleFavorite` 仍保留。标准心形评分传的是目标状态，不能收到一次 `true` 就盲目执行一次反转，否则重复请求会把状态改回去。

### 5.3 容易误判的地方

- `vivomusicmix.media.action.FAVORITE` 在参考应用中出现在错误反馈路径，不能据此认定系统使用它发起收藏。
- 普通通知栏收藏成功，只能证明该入口到收藏业务的链路可用。
- “应用发布了 `479`”“系统控制器连接成功”“原子岛按钮能够点击”是三个不同观察点。

<a id="modes"></a>

## 6. 播放模式适配

### 6.1 目标状态映射

| OEM `LOOP_MODE` | 系统语义 | Rust 目标循环 | Rust 随机开关 |
| ---: | --- | --- | --- |
| `1` | 列表循环 | `all` | `false` |
| `2` | 单曲循环 | `one` | `false` |
| `3` | 随机播放 | `all` | `true` |

请求示例：

```text
action = vivomusicmix.media.action.PLAY_MODE
extras["vivomusicmix.media.metadata.LOOP_MODE"] = 3  // int
```

### 6.2 为什么使用一个 Rust 命令

`originMode` 在 Rust 中统一设置循环和随机状态，而不是在 Java 中连续发出两个容易交错的切换命令。

- 请求校验在状态修改前完成，只接受 `1/2/3`。
- 重复发送同一个模式不会重新洗牌。
- 不改变当前选中的歌曲，不因切换模式自动换歌。
- 应用内操作后的权威快照重新发布到 Media3 元数据，使系统图标跟随。

OEM 只有三种模式，应用内的“关闭循环”无法独立表示。当前发布时将非单曲、非随机状态映射为 `1`；用户主动选择 OEM 的 `1` 则会把业务状态设为列表循环。不能据此声称四种应用状态与 OEM 三种图标完全一一对应。

<a id="queue"></a>

## 7. 播放列表与点歌

### 7.1 数据源与标识

列表来自 Rust 已发布的播放队列快照，Dart 将其映射到 audio_service 的 `queue`，并同步当前索引。

系统媒体 ID 使用平台和歌曲身份生成：

```text
baka:<URL 编码后的 platform>:<URL 编码后的 track id>
```

它不是歌曲播放地址。曲源 URL 变化不应改变系统列表中的歌曲身份；列表点歌也不应绕过既有曲源解析与本地原文件策略。

### 7.2 分页约定

| 项目 | 当前行为 |
| --- | --- |
| OEM 列表 ID | `vivomusicmix_current_list` |
| OEM 请求页码 | `vivomusicmix_key_media_page`，从 `0` 开始 |
| OEM 每页大小 | 50 首 |
| 返回次序 | 完整队列顺序，从页首索引读取，不只返回当前歌曲之后的内容 |
| `has_more` | 是否还有下一页 |
| 返回页码 | 当前请求页码加 1 |
| 条目属性 | `isPlayable=true`、`isBrowsable=false` |

例如 51 首歌曲：

```text
请求第 0 页 → 50 首 → has_more=true  → media_page=1
请求第 1 页 →  1 首 → has_more=false → media_page=2
```

系统从返回列表最后一项的 description extras 读取分页信息，因此仅在顶层返回分页信息不够。回归测试调用 Media3 实际的 legacy browser 转换，验证字段在转换后仍存在。

标准 Android 页码和 OEM 页码不是同一个契约。适配层识别 OEM 字段；普通分页路径另外设定返回数量上限。

### 7.3 点击歌曲

```text
OEM 选中条目
  → playFromMediaId
  → Media3 解析已安装队列中的媒体 ID
  → SessionPlayer 将该 ID 映射回 queue item ID
  → skipToQueueItem / BakaAudioHandler
  → PlayerService.playAt(index)
  → Rust 选择与原有播放流程
```

未知 ID、过期 ID 和 MV 会话不应替换音乐队列。系统界面读到的队列只是业务队列的投影，不是另一份可自由写入的权威列表。

蓝牙歌词可能临时占用当前歌曲的标题字段。OEM 列表展示使用队列中的原始歌曲标题和歌手，避免播放列表被逐句歌词替代。

<a id="lyrics"></a>

## 8. 歌词适配

### 8.1 使用全文 LRC，而不是不断修改通知标题

原子随身听通过会话 extras 获取整份歌词，再按播放进度显示。蓝牙歌词的“用当前歌词替换标题”是另一项功能，不能替代此协议。

```text
既有在线／本地歌词请求
  → Rust 解密、解析、Baka 修复与时间处理
  → systemLrc：原文逐行 LRC
  → Dart 确认请求代次与当前来源一致
  → MediaItem.extras["_bakaOriginLyric"]
  → Android MediaSession.setSessionExtras(...)
  → 原子随身听 onExtrasChanged
```

`_bakaOriginLyric` 是 Baka 内部桥接字段；对外发布使用第 3.3 节的 vivo 协议键。

### 8.2 时间戳格式

系统样本的解析器将小于等于 `99` 的小数整数乘以 `10`。这意味着三位小数 `.013` 可能被当作 130 毫秒，而不是 13 毫秒。

Rust 因此固定输出百分之一秒：

```lrc
[00:01.01]第一行歌词
[00:05.28]第二行歌词
[01:00.00]第三行歌词
```

先舍入，再拆分分钟、秒和小数，避免 `59.999` 产生非法进位。逐字格式在原生模型中保留，但此系统输出不携带 `<...>` 逐字标签。

### 8.3 生命周期规则

| 场景 | 行为 |
| --- | --- |
| 切到另一首歌 | 清空旧歌词，再接受新结果 |
| 上一次请求晚到 | 代次或来源不匹配时丢弃 |
| 无歌词／加载失败 | 保持空歌词，不能显示上一首内容 |
| 更新封面或其他元数据 | 保留当前歌词字段 |
| 关闭蓝牙标题歌词 | Android OEM 全文歌词继续工作 |
| MV 占用媒体会话 | 不将音乐歌词写入 MV 元数据 |
| 原子随身听晚连接 | 连接后延迟约 1 秒，补发当前会话 extras |
| 超过文本大小限制 | 发送空歌词，不发送截断文本 |

晚连接补发是有界的兼容措施：样本控制器监听 extras 变化，但连接初始化路径没有主动读取初始歌词 extras。它不等于对所有未来版本的无限重试保证。

### 8.4 冷启动首曲标题与蓝牙歌词（2026-11-05）

17.0.9.5 的 `controller.b0.p0` 在连接时优先读取 `android.media.metadata.TITLE`。`IslandMusicWidget$g.g` 对自定义接入应用的同一 media ID 提前返回（`custom insert music and same id return`），不会用后续标题更新修正岛上的首行。

因此，若首曲歌词已经载入、标题已经替换成当前歌词，原子随身听随后才连接，就可能把歌词缓存成歌名；切歌时通常先收到真实歌名，所以后续歌曲正常。日志中的首曲加载与 OEM 连接顺序支持这一时序判断，但日志没有记录实际标题值，不能单独作为真机根因证明。没有证据表明恢复队列保存了错误歌名。

修复分为两条独立路径：

- Dart 在初始曲目、歌曲资料更新和标题歌词更新时保留 `_bakaOriginalTitle`。只有通过包名、系统应用身份及 UID 校验的原子随身听连接，才在初始化窗口启用原生会话真实标题；在接受连接前重建当前 metadata，覆盖晚连接的首曲读取。窗口结束后按 8.7 节恢复标题歌词，MV 不参与。
- Android 的蓝牙歌词开关只控制标题歌词发布，不再重置全文歌词加载器。已载入全文及正在完成的请求仍能提供 OEM 第二行；歌词源变化与切歌仍按原有代次校验清理。其他平台保留原来的按需加载行为。

**共享会话边界**：这不是按控制器分别发送不同标题。最初修复在原子随身听接入后，整个服务生命周期都提供真实歌名，导致同机蓝牙车机失去标题歌词；此永久固定策略已由 8.7 节的短暂初始化快照替代。未接入该系统组件的小米等设备继续使用标题歌词，不要求连接蓝牙设备。不能把“已开启开关”当作“正在连接蓝牙”的证据。

主机回归覆盖晚连接前后的标题、Media3 到系统兼容 metadata 的实际转换、同曲逐句更新、切歌、MV 隔离，以及开关切换和关闭期间全文请求完成。OriginOS 真机仍需验证冷启动首曲、切歌和开关切换，主机回归不等于设备验证。

### 8.5 首曲全文歌词的晚连接补发（2026-11-05）

标题初始化修复后，首曲仍可能没有第二行歌词。用户新日志中，首曲歌词请求先成功，随后才出现 OEM 浏览器连接。仅有 `Lyrics resolved` 不能证明全文已经送达系统端。

检查 Media3 1.11.1 源码发现：`MediaSessionServiceLegacyStub.onGetRoot` 调用连接回调并登记旧版浏览器，但没有调用 `onPostConnect`；只有后续旧版传输命令创建控制器等路径才会调用它。原先把延迟补发放在 `onPostConnect`，无法覆盖“只连接浏览器、尚未发出传输命令”的首曲场景。17.0.9.5 的 `b0$a.a` 注册回调后读取曲目信息，却不读取初始歌词 extras；`b0$b.c` 的 DEX 仍通过 `onExtrasChanged` 接收全文。静态路径与日志时序一致，真机原因仍需复测闭环。

现在从通过系统包身份校验的连接入口安排一次约 1 秒后的补发，不依赖 `onPostConnect`。重复连接合并为一个待执行任务；任务执行时读取**当时最新的**会话 extras，不捕获旧曲歌词；服务已销毁或重建时跳过。标题采用 8.7 节的初始化快照，全文补发不依赖逐句标题变化。

英文诊断保持 `platform/BakaMediaSession` 原有格式：

```text
OriginOS lyric replay scheduled; delayMs=1000
OriginOS lyric replay; chars=1234; titleSnapshot=false
metadata capabilities; originSupport=479; originLyricChars=1234
```

字符数仅表示准备发布的全文长度，不记录歌词正文，也不代表接收端确认。主机测试观察 Media3 经 legacy 兼容层对 Android `MediaSession.setExtras` 的实际调用，覆盖不调用 `onPostConnect` 的晚连接、重复连接合并和切歌后使用最新歌词。Robolectric 的系统控制器不会真实分发远端回调，不能把该主机测试写成 OEM 真机送达证明。

### 8.6 本地歌曲的全文歌词转接（2026-11-05）

Rust 本地歌词解析已经返回 `systemLrc`，但 `LocalMediaResolver.resolveLyrics` 重新组装 `LyricText` 时曾漏传此字段。结果是应用内 `parsedLines` 正常，系统全文却为空，影响所有本地歌词而非仅首曲。现在本地适配器同时传递原文、解析行和 Rust 生成的系统 LRC；不在 Dart 重解析或拼接歌词。

回归使用真实本地库、侧挂 LRC 和 Rust FFI，经 `RustBridge.getLyric` 与实际本地适配器检查 `systemLrc`，避免仅模拟返回已填好字段的 `LyricText` 而漏过这层错误。开启或关闭蓝牙标题歌词均不改变独立全文协议。应用内无歌词的歌曲不会因此获得额外歌词。

### 8.7 原子岛初始歌名与蓝牙车机标题歌词（2026-11-05）

Android 共享会话的 `TITLE` 同时供原子随身听和蓝牙 AVRCP 使用，不能把永久固定歌名当作只影响原子岛的处理。现在仅在已验证的 OEM 连接初始化窗口启用真实标题快照；约 1 秒后的补发任务先结束快照，从保留的当前 metadata 恢复实时标题，再发送当前全文歌词。蓝牙开关关闭时，保留的标题本来就是真实歌名，不会强行发布歌词。切歌、资料更新和 MV 继续使用原有来源与所有权校验。

这利用了样本中原子岛对同一 media ID 不重复替换首行的行为：初次读取真实歌名，后续逐句标题用于车机，第二行继续按全文 LRC 更新。重复连接会重新提供有界初始化窗口并合并待补发任务，不会永久关闭车机标题歌词，也不要求为普通锁屏歌词连接蓝牙设备。

约 1 秒窗口是与已有晚连接补发一致的时序保护，不是系统提供的“已读初始歌名”确认。慢启动下的原子岛首曲、连接车机后的逐句歌词以及本地歌词必须分别真机复测；主机测试只证明初始化期间真实标题、窗口结束后当前歌词确实恢复到系统兼容 `TITLE`，且全文 LRC 仍保留。

<a id="notification"></a>

## 9. 普通通知栏与原子岛的位置关系

普通通知栏保持 Baka 原有顺序：

```text
桌面歌词 → 上一首 → 播放／暂停 → 下一首 → 收藏
```

紧凑模式索引为 `[1, 2, 3]`。Media3 自定义按钮偏好同样保持歌词先、收藏后；收藏仍使用已收藏／未收藏的语义心形图标。

曾经为排查原子岛而把收藏调整到自定义按钮偏好首位，随后用户指出普通通知栏位置变得别扭，已在 `01e0551` 恢复。原子岛收藏入口的位置由系统布局决定，无需再为它重排普通通知栏。

另一个独立问题是普通通知栏暂停：Media3 的冷启动媒体按钮 receiver 在 API 26+ 会过滤部分非播放事件。当前活跃服务路径直接分发有效初始按键事件；服务缺席时保留 Media3 的启动限制。该修复不能与收藏准入问题混为一谈。

<a id="versions"></a>

## 10. 17.0.9.1 与 17.0.9.5 的对比

### 10.1 样本身份

| 样本 | 包名／版本 | MD5 |
| --- | --- | --- |
| 原子随身听 | `com.vivo.musicwidgetmix`，17.0.9.1 / 17091 | `6abf4d71318f7366318f427bfa956c0a` |
| 原子随身听 | `com.vivo.musicwidgetmix`，17.0.9.5 / 17095 | `648e345c8b9f7bb49fe8cecfeca004ef` |
| 系统界面组件 | `com.vivo.systemuiplugin`，17.0.7.52 / 170070052 | `33ccf6edd8a5a80d6cd7d12ad5f7ecfa` |
| 汽水音乐 | `com.luna.music`，21.3.0 / 100213030 | `36e153073c58927b7008134b1ccff19c` |
| 汽水音乐 | `com.luna.music`，21.4.0 / 100214030 | `2b4ed73742fdcf0bd6fefe10221259da` |

两个原子随身听样本均为 minSdk 36 / targetSdk 37。签名校验通过，签名证书 SHA-256 相同：

```text
bcc35d4d3606f154f0402ab7634e8490c0b244c2675c3c6238986987024f0c02
```

### 10.2 静态对比结果

| 检查项 | 17.0.9.5 相对 17.0.9.1 |
| --- | --- |
| Manifest | 解码后仅版本号变化；未发现发现入口或权限要求变化 |
| `MainApplication.s0` 自发现 | DEX 指令及解析后的引用一致 |
| `controller.d3` 分支选择 | 一致 |
| `controller.b0` 合作控制器 | 反编译视图除出处头部外一致；方法指令指纹未变 |
| 控制器、服务、`w6` 媒体管理器 | 未发现方法增加、删除或指令指纹变化 |
| 收藏启用 | 仍是系统能力值包含 `64` |
| 收藏分发 | 仍是 `setRating(HeartRating)` |
| `MusicIconsHelper`、`FeatureSupportUtils` | 方法指令指纹未变 |
| 三份内置数组 | `framework_support_list`、`lock_cooperation_list`、`music_black_list` 内容一致 |
| 已检查发现／收藏路径中的新 token 校验 | 未发现 |
| 主要新增变化 | 桌面组件玻璃效果、模糊、设置监听、外观资源及相关辅助方法 |

对比先使用 ddc 定位类与引用，再以 Androguard 解析多 DEX，对方法指令、寄存器信息及解析后的成员／字符串引用生成指纹；关键发现和收藏方法另用 ddc 原始指令核对。未以 DEX 文件哈希不同直接推断协议不同。

`MusicControlPanelView` 的变化集中在调用重命名后的外观辅助方法；`isFavoriteEnable`、`setFavorite` 和收藏点击处理未出现对应变更。

### 10.3 可以得出与不能得出的结论

**可以得出**：提供的 17.0.9.5 APK 没有显示出收藏协议更换或上述发现路径新增白名单校验的证据。不能据此制造一个所谓“17.0.9.5 专用收藏命令”。

**尚不能得出**：17.0.9.5 已在目标手机验证正常，或用户反馈一定有误。系统运行时配置、服务扫描／连接状态、其他系统组件、实际安装的 Baka 构建和当前会话状态都不由单个 APK 的静态分析证明。

最新反馈只测试了收藏；播放模式、列表、歌词在 17.0.9.5 上的结果未知。用户报告已重启，但未获得同一构建、同一歌曲、同一设备状态的对照记录。因此该异常目前应标记为 **待运行时证据定位**。

系统界面组件样本中的 `VivoMusicWidgetManager` 是空类，部分监听器方法在 DEX 本身就是 throw-null 方法体，不能用它还原完整 UI 行为。关键协议结论来自可读的原子随身听样本。

<a id="diagnostics"></a>

## 11. 诊断与排障

### 11.1 日志规范

沿用应用现有格式，新增诊断内容使用英文：

```text
<timestamp> [INFO] platform/BakaMediaSession (session <session-id>)
metadata capabilities; originSupport=479
```

原生诊断通过内部保留动作 `_bakaMediaDiagnostic` 进入现有 AppLog；它不向系统控制器声明，也不触发播放或收藏业务。桥接不可用时使用 logcat 回退，避免重复记录。

不要在这些命令诊断中加入歌曲 URL、认证 header、本地音乐路径或歌词全文。

### 11.2 关键观察点

| 日志／事件 | 能证明什么 | 不能证明什么 |
| --- | --- | --- |
| `controller accepted: com.vivo.musicwidgetmix` | 该连接请求获准 | 系统选中了合作控制器并读到了完整能力 |
| `browser root=VIVO_MUSIC_MIX_ROOT` | 发生了相应浏览根请求 | 所有后续浏览和评分命令都成功 |
| `metadata capabilities; originSupport=479` | Baka 当前发布视图中的能力 | OEM 内部最终用于按钮启用的能力值 |
| `rating received; ...` | 评分到达 Media3 回调 | 收藏存储已完成 |
| `System rating command received` | 评分到达 Dart | 请求一定来自原子岛而非其他系统入口 |
| `OriginOS mode target=...` | 合法模式目标进入适配器 | Rust 状态及 OEM 图标已完成往返同步 |
| `OriginOS queue page=...; count=...` | 处理了列表分页请求 | 返回结果已经显示在设备界面 |

### 11.3 按现象排查

| 现象 | 优先检查 |
| --- | --- |
| 收藏灰色，完全没有评分回调 | 发现 action、系统扫描刷新、浏览连接、系统能力读取路径 |
| 收藏可点，但请求后状态不变 | 评分类型、媒体 ID 是否过期、业务写入结果和元数据回发 |
| 通知栏收藏正常，原子岛无效 | OEM 入口链路；不要先改收藏数据库 |
| 模式按钮可见但不能切换 | `PLAY_MODE` 是否声明、参数是否为合法整数、Rust 目标命令及状态发布 |
| 模式切换后图标不更新 | `LOOP_MODE` 元数据是否随 repeat/shuffle 变化重新发布 |
| 列表为空 | 队列是否发布、是否误处于 MV、OEM 页码字段是否传入 |
| 第 1 页之后无法继续 | 最后一项 description extras 是否保留 `has_more` 与下一页页码 |
| 点列表后播放错误歌曲 | 媒体 ID、队列索引、快照变更及 stale ID 处理 |
| 显示“暂未提供歌词” | bit 8、全文歌词 extras、当前媒体 ID、晚连接时的补发 |
| 显示上一首歌词 | 清空时机、异步请求代次、当前来源匹配 |
| 个别时间点歌词明显偏移 | LRC 小数位格式、源 offset、用户手动偏移尚未导出的边界 |
| 升级后才异常 | 先确认两个 APK 的身份和实际安装结果，再比较协议；不要仅凭版本号猜测 |

### 11.4 不依赖 ADB 的对照记录

1. 记录 Baka 构建来源、原子随身听版本、系统版本及是否重启。
2. 使用同一首歌曲，分别测试应用内收藏、普通通知栏收藏、原子岛收藏。
3. 明确记录“灰色不可点”“可点但无反馈”“状态短暂变化后恢复”中的哪一种。
4. 复现前后紧接着导出应用日志，保留连接、元数据与操作阶段；日志片段太短时，缺失回调不能直接视为回调从未发生。
5. 更换系统版本做对照时保持 Baka APK 与歌曲不变，逐次记录，不同时修改多个变量。

应用导出的日志无法直接读取 OEM 内部所有状态。若证据仍不足，应明确记录未知项，而不是反复更换能力位或新增未经验证的命令别名。

<a id="validation"></a>

## 12. 验证、构建与交付

### 12.1 已有主机验证

| 范围 | 记录结果 |
| --- | --- |
| Android 媒体服务／接收器／诊断／协议 | 30 项通过 |
| Dart 媒体桥接、歌词、MV、播放加载 | 32 项通过 |
| Rust 播放队列 | 19 项通过 |
| Rust 歌词边界集成 | 5 项通过，1 项忽略 |
| Rust 百分之一秒序列化 | 定向测试通过 |
| Rust 本地 sidecar 歌词 | 定向测试通过 |
| 定向 Dart 分析 | 无问题 |
| Release 构建与签名 | 通过 |
| APK 内原生库 | 两个 ABI 与本次 stripped 构建输出匹配 |

曾有一次范围过大的 Rust 测试命令并行链接多个无关测试程序，导致主机内存不足；随后拆分为相关 lib／integration 目标执行通过。不要把那次资源错误误记为已修复的产品缺陷，也不要声称执行过完整工作区测试。

### 12.2 常用验证命令

在仓库根目录使用 PowerShell；Flutter 使用共享 SDK `D:\flutter`。

```powershell
# Android 主机测试
.\android\gradlew.bat -p android :audio_service:testDebugUnitTest --console=plain

# Flutter 定向回归
& 'D:\flutter\bin\flutter.bat' test --no-pub `
  test/origin_media_handler_test.dart `
  test/media_notification_rating_test.dart `
  test/mv_media_session_test.dart `
  test/bluetooth_lyric_startup_test.dart `
  test/bluetooth_lyrics_test.dart `
  test/playback_loading_test.dart

# Dart 定向分析
& 'D:\flutter\bin\flutter.bat' analyze --no-pub `
  lib/services/player_service.dart `
  lib/services/bluetooth_lyric_service.dart `
  lib/rust/bridge.dart `
  test/origin_media_handler_test.dart
```

Rust 定向检查在 `rust` 目录执行：

```powershell
cargo +1.99.0 test -p baka-ffi playback_queue::tests --quiet
cargo +1.99.0 test -j 1 -p baka-plugin-host --test amll_lyric --quiet
cargo +1.99.0 test -p baka-plugin-host --lib system_lrc_uses --quiet
cargo +1.99.0 test -p baka-ffi local_library::lyrics::tests::mixed_case_extensions --quiet
```

### 12.3 构建注意事项

`systemLrc` 来自原生 Rust。只更新 Dart 和 Java 而继续使用旧 `.so`，可能得到“按钮已支持歌词，实际歌词字段仍为空”的混合构建。

开发验证时，先编译两个 ABI，再构建 APK：

```powershell
& .\scripts\build-plugin-android.ps1
& 'D:\flutter\bin\flutter.bat' build apk --release --no-pub
```

正式交付还应遵循项目现有 Release 构建、签名和缓存校验流程；工具链、NDK 与路径可通过现有脚本参数调整。不要手工伪造原生缓存清单以跳过来源校验。

验收构建物时至少检查：

- 最终 APK 的 Manifest 中存在发现 action，且位于同一个导出的媒体服务。
- APK 签名有效，待测试设备安装的确实是本次构建。
- `arm64-v8a`、`x86_64` 原生库与本次构建来源对应。
- 不能仅凭文件名或 APK 大小判断两次构建是否相同；使用 SHA-256。

### 12.4 真机验收矩阵

| 场景 | 验收点 |
| --- | --- |
| 覆盖安装并重启 | 原子随身听重新发现服务；收藏不再灰色 |
| 收藏／取消收藏 | 应用、通知栏、原子岛状态最终一致 |
| 三种模式循环操作 | 系统按钮与应用状态同步；不意外换歌 |
| 队列超过 50 首 | 可以翻页，末页停止继续加载 |
| 选择前页／后页歌曲 | 播放目标正确，原队列不被替换 |
| 本地与在线歌词 | 均使用既有曲源链路；未提供歌词时不残留上一首 |
| Seek／暂停／恢复 | 歌词随真实进度变化，不靠新建计时播放器同步 |
| 快速连续切歌 | 旧歌词、旧封面、旧收藏状态不覆盖新歌曲 |
| 蓝牙歌词开／关 | OEM 全文歌词独立可用，列表仍显示真实歌曲名 |
| MV 进入／退出 | MV 不误操作音乐收藏与队列，返回音乐后状态恢复 |
| 普通通知栏 | 桌面歌词仍在前，收藏仍在最后 |

<a id="maintenance"></a>

## 13. 维护清单与变更索引

### 13.1 修改前后必须保留的约束

- 保持一个业务队列、一套收藏业务和一个 Android 媒体会话；OEM 层只做协议适配。
- 私有键名、大小写、数值类型与拼写均按已验证协议保留。
- 能力位与真实实现一起交付，不为显示按钮提前声明尚未支持的功能。
- 保留心形语义图标，但不再改变通知栏的自定义按钮顺序。
- 系统控制器额外放行必须校验精确包名、包名／UID 关系和系统安装属性，不能允许用户安装的同名应用冒充。
- 处理切歌、MV、旧请求、空结果、晚连接与分页边界，不只验证成功路径。
- 原生歌词模型仍由 Rust 负责，不能为了某个 OEM 新增 Dart／Java 解析器。
- 对新系统版本先核对样本身份、引用与 DEX，再按实际差异修改；静态查询无结果不等于逻辑不存在。
- 不把参考 APK、完整反编译源码、设备日志、密钥和构建输出提交到仓库。

### 13.2 关键提交

| 提交 | 内容 |
| --- | --- |
| `854045e` | 标准心形评分收藏入口 |
| `8fd0abc` | Android 系统媒体会话迁移到 Media3 |
| `25c3a9c` | 标准 repeat／shuffle 目标状态进入 Rust |
| `b1db513` | 心形语义按钮与早期诊断；收藏优先顺序随后撤回 |
| `016ac74` | 活跃通知广播分发与诊断持久化 |
| `ea63bef` | 收藏能力、双评分与 OEM 浏览协议 |
| `cbfa212` | 汽水 21.4.0 对比记录 |
| `4fd6bf9` | 补充服务发现 action |
| `3a4a7eb` | 记录用户重启后的收藏恢复结果 |
| `01e0551` | 恢复桌面歌词在前、收藏在后的通知顺序 |
| `7ea077d` | 播放模式、队列、点歌与全文歌词适配 |

更细的历史记录见 [BAKA_PATCHES.md](BAKA_PATCHES.md)。后续每次新增版本证据，应同时记录样本身份、改动依据、主机验证和真机验证状态；不能仅把“实现完成”改写成“设备验证完成”。
