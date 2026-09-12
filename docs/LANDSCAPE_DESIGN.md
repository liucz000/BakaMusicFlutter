# 全方位横屏与自适应布局方案

日期：2026-09-12。状态：**推荐方案已采用；导航/搜索、播放器、共享浮层、歌单详情、首页、次级页面及 MV 适配已实现；Flutter 507 项、Rust 165 项通过（2 项既有忽略），Android ARM64 debug 包构建成功；设备验收与后续大屏功能仍待办**。

入口：[交互预览](design/landscape/index.html) · [视觉依据](design/landscape/DESIGN_CONTEXT.md) · [iOS 实时状态](IOS_STATUS.md)。

## 1. 结论：换侧栏，但不是把底栏转过来

推荐 **B：紧凑侧栏** 作为手机横屏默认布局；在真正宽裕的平板/桌面窗口使用 **C：展开侧栏**。竖屏手机保留现有玻璃底栏。判断依据是**可用窗口宽高、键盘、安全区和内容最小尺寸**，而非简单的 `orientation == landscape`。

交付包含设计规范、源码审计、交互预览、实施顺序及验收矩阵。用户已选择推荐方案：`78c9c44` 落地 Flutter 自适应壳层和搜索主滚动结构；`531e491` 补齐低高度播放器和旋转保留；后续浮层及页面实施证据见第 12 节。预览是独立离线 HTML，不接入 App/WebView，不新增生产 JS 业务逻辑；Rust 业务合同保持不变。

| 方向 | 导航 / 播放控制 | 优点 | 代价与决策 |
| --- | --- | --- | --- |
| A 保留底栏 | 紧凑顶栏 + 底部导航 + mini player | 熟悉、改动小 | 仍持续占用两层垂直空间；仅作比较及竖屏模式，不作为手机横屏默认 |
| **B 紧凑侧栏** | 起始侧 80 dp 导航；内容区底部单层 56 dp 播放条 | 释放一层底栏高度；四个入口持续可见；播放不被藏入菜单 | 正文损失 80 dp 宽度；短高键盘场景切换输入专注模式；**手机横屏推荐** |
| C 展开侧栏 | 起始侧 240 dp 图标文字导航；底部播放条；按条件开双栏内容 | 更适合平板/桌面，长列表和详情可并排 | 占宽较多；仅 `W >= 1200 && H >= 600` 默认启用，不在普通手机横屏强塞桌面工作台 |

起始侧通常是左侧，未来 RTL 随方向镜像。**侧栏只负责导航，不把完整播放器竖着塞进去**；队列、音量、进度也不堆成第二条工具侧栏。一级入口仍是首页、搜索、音乐库、设置，下载/插件保持现有信息架构。

## 2. 源码审计：当前问题从哪里来

以下是实施前的审计，基于 2026-09-12 工作区（含当时进行中的多语言修改），定位以文件和符号为准，避免行号随翻译迁移漂移。已落地变更见第 12 节。本轮工具环境未提供 fast-context，使用 `rg` 和源码读取。

| 位置 / 已确认事实 | 横屏影响 | 处理 |
| --- | --- | --- |
| `lib/ui/shell/app_shell.dart`，`_page()` 仅在键盘弹出时选择 `MiuixSmallTopAppBar`；其余窗口保留大标题和副标题 | 矮屏首屏大量面积让给标题；等用户先滚动再折叠不是充分解决方案 | 根据高度与页面角色选择顶栏；搜索输入直接成为紧凑顶栏，不再叠一排“搜索”标题 |
| 同文件 `bottomBar` 固定堆叠 `MiniPlayerBar`、8 dp 间距、64 dp `GlassNavigationBar`，再加外边距/底部安全区；仅键盘出现时隐藏 | 双胶囊不是为矮屏设计；即使未播放，也显示空 mini player | 横屏侧栏；单层紧凑播放条；无当前歌曲且无恢复上下文时隐藏空播放条 |
| `lib/features/search/search_page.dart`，`build()` 是 `Padding -> Column`；输入、种类 tabs、平台 tabs、结果统计均在 `Expanded` 外 | 这些区域占满高度后，只有历史/结果区可滚，顶部控件自身不随列表滚走；极低高度有挤压/溢出风险 | 一条纵向主滚动链；筛选/统计成为 sliver 内容，紧凑时只固定输入 |
| `lib/features/search/search_tabs.dart`，种类是均分 `Row`；平台是横向滚动；按钮最小高度 30/32 dp 且 shrinkWrap | 长英文/大字不稳；减小控件来“适配”会恶化点按 | 横屏平台选择器收敛为菜单；种类一行横向滚动；实际命中区至少 48 dp |
| `SearchPage._discoveryBody()` 和结果 `ListView.builder` 是不同滚动体；结果有 `AutoScrollController`、分页和 `CurrentTrackLocator` | 重排时容易断掉当前歌曲定位/分页，或者切换历史后丢失位置 | 保留稳定 controller、结果索引与分页条件；区分发现/结果滚动锚点 |
| `lib/player/now_playing_layout.dart` 仅 `maxWidth >= 760` 才双栏；低高度已有滚动回退 | 667×375 等窗口仍可能是竖向长播放器；宽屏边距 40+48 间隔成本高 | 依据左右面板最小宽度组合，不只看 760；详见第 7 节 |
| `lib/features/collections/collection_page.dart` 的 hero 高度至少 300 dp，并按文字增加 | 横屏大部分首屏可能只有头图，即使可滚也不利于选歌 | 横排封面/信息，非固定大 hero；必要的完整信息放可滚动内容 |
| 首页推荐封面 164 dp，横向列表高 `174 + textScaler.scale(56)`；音乐库/设置大体保持单列 | 矮屏内容密度低；超宽窗口中的路径/段落过长 | 页面专属列宽与网格；缩减装饰留白而非缩小文字 |
| 设置 `ListView.padding.copyWith(left: 16, right: 16)`；多个页面分别处理内边距；`CurrentTrackLocator` 额外读取底部安全区 | 新增侧栏后可能覆盖系统左右安全区，或重复避让底边 | 明确安全区和覆盖层的唯一所有者，禁止页面覆盖掉已计算的 inset |
| `baka_menu.dart`、`batch_download_sheet.dart`、`track_quality_picker.dart` 等按整窗 `.65/.7/.8` 限高 | 整窗比例不等于键盘后的可用高度；固定头尾加内容会挤压 | 统一可用区域计算，浮层体滚动、操作可达 |
| Android 声明 `adjustResize`/旋转 configChanges；iOS plist 已声明左右横屏；MV 临时请求横屏并在退出时恢复 | 系统允许旋转不等于页面适配已完成 | 保留自由旋转；MV 恢复方向策略单独验收，不靠锁竖屏遮盖问题 |
| 现有搜索测试使用 320/900×800、零 shell padding；播放器测试有 900×600/320×320；键盘测试是 390×844 | 缺少完整 shell 下的手机横屏、搜索结果、IME 和旋转交叉覆盖 | 新增第 11 节的完整路径测试；现有测试继续保留 |

**证据边界：**以上布局事实来自源码；“占满/溢出/安全区覆盖”是据此识别的风险，不是本轮 Android/iOS 真机复现记录。用户报告的“上下拉不动”需要在完整 shell 回归中分别核验尺寸、命中区域、滚动通知和手势竞争，避免仅凭一种猜测宣称根因已全部解决。

## 3. 统一窗口策略

### 3.1 指标的所有权

- `W/H`：应用根部在**应用键盘避让之前**获得的、有界窗口尺寸，减去左右/上下 `viewPadding`。使用逻辑 dp，不用物理像素或设备型号。
- `V`：内容本轮实际可用高度。底部占用是 `max(viewPadding.bottom, viewInsets.bottom)`，不是两者相加。等价于 `H - max(0, keyboardBottom - safeBottom)`，结果夹到非负数。
- `Cw/Ch`：页面最终收到的局部 `LayoutBuilder` 尺寸，已经扣除侧栏/播放条。内容分栏、封面大小和浮层使用它，不再读取整个屏幕宽度。
- 明确只有 shell 缩小普通页面一次；弹窗 host 保持全窗，由浮层独立计算避让。对已经被祖先缩小的约束不再减一次键盘高度。
- 折叠屏先按 `displayFeatures` 划出连续区域；铰链两侧分别布局，不让导航/进度条/输入框横跨遮挡区。不是只从总宽度减去一个数字。

### 3.2 默认判定（从上到下）

| 条件 | 导航 | 顶栏 / 内容 |
| --- | --- | --- |
| 全屏播放器 / MV | 不显示全局导航或 mini player | 独立播放器布局；返回后恢复原壳层状态 |
| 键盘出现，且 `H < 480` 或 `V < 280` | 暂时隐藏导航和播放条 | **输入专注模式**：仅输入/返回/筛选入口一行；其余纵向可滚；隐藏不销毁状态 |
| `W >= 1200 && H >= 600` | 240 dp 展开侧栏 | 紧凑工具栏；满足内容最小宽度时双栏 |
| `W >= 600`，或 `W >= 520 && H < 480` | 80 dp 紧凑侧栏 | 矮屏紧凑顶栏；内容不强制双栏 |
| `W < 520 && H < 480` | 顶栏导航菜单 | 极窄/极矮窗口省去常驻底栏，四入口放可滚动菜单 |
| 其余 | 现有玻璃底栏 | 充裕竖屏可保留大标题；播放条按播放上下文展示 |

键盘不改变基础宽度级别，只临时改变展示策略；收起键盘恢复之前的模式。平板竖屏 768 dp 也可用 rail，手机横屏 568×320 也有紧凑模式。

断点是首轮设计值，需用真实字体和设备验证；不要对正文施加统一缩放以“通过”断点。`TextScaler` 用来测量文字/操作实际高度，1.6×/2.0×时通过折行、隐藏装饰、滚动、菜单保持可达。窗口调整时使用同一组件树，避免在断点附近重建页面、重新请求数据。

## 4. 壳层、顶栏和播放条

### 4.1 手机横屏的空间预算

例：844×390，**示意**左右安全区各 44、底部 21，则 `W=756, H=369`。

```text
┌────────┬────────────────────────────────────────┐
│        │ 搜索输入框（本页顶栏）            筛选 │ 56
│ 首页   ├────────────────────────────────────────┤
│ 搜索 ● │ 类型 / 当前平台（可随内容滚出）        │ 48
│ 音乐库 │                                        │
│ 设置   │ 历史 / 结果：连续可滚动                 │ 209*
│        │                                        │
│        ├────────────────────────────────────────┤
│ 80 dp  │ 封面  曲名 · 作者       播放  下一首 队列│ 56
└────────┴────────────────────────────────────────┘
          * 369 - 56 - 48 - 56 = 209；不含可变内间距
```

预算是设计计算而非当前 App 实测。新布局不再出现“大标题 + 独立搜索框 + 两排筛选 + 统计 + 两层底栏”全部常驻的情况。筛选滚出后再释放一行；无播放上下文再释放播放条。

### 4.2 顶栏规范

- 一级页面（首页、搜索、音乐库、设置）在安全窗口宽大于高时移除整条顶栏及其占高，正文仅保留系统安全区和页面间距；键盘压缩不参与横屏判定。竖屏（含平板）顶栏及二级页面返回栏保持原样，搜索继续使用自己的输入/筛选行。
- 横屏菜单回退时，非搜索页将 48 dp 导航按钮放在正文起始侧的独立窄槽，不新增顶栏、不覆盖正文；搜索继续将导航入口内联到输入行。侧栏正常展示时不增加菜单槽。
- 需要保留顶栏的场景，紧凑栏基准 56 dp（Miuix small bar 原生约 50/52 dp，实施时以实际测量接线）；大字允许增高。只保留标题/返回、最多两个高频动作，其余进“更多”。
- 顶栏背景可以铺满，内部内容与页面对齐；搜索框最大宽度 720 dp，普通工具区最大 1200 dp。宽屏不要把文本输入拉成长达整窗的横线。
- 一级搜索用输入框取代标题，不出现两排“搜索”；二级“选择封面/选择歌词”保留明确返回与用途。
- 普通阅读/设置内容最大宽 960 dp，评论 760 dp；首页网格最大 1440 dp。以实际局部可用宽度取 min，不为追求上限强行撑开。
- 矮屏不依赖滚动吸附大标题；竖屏的折叠行为继续绑定各自唯一主滚动体。

### 4.3 侧栏和播放条

- 紧凑侧栏 80 dp；四入口以图标+短标签呈现，单项至少 48 dp 命中区。低高度取消 logo/额外留白；导航区自己可滚，大字不挤成截断按钮。
- 四入口在可用导航高度内上下对齐、等距铺开，首尾保留 24 dp 内边距；宽窗扣除展开/收起控件的占高。只设内容最小高度，不强制压缩或拉伸按钮；短高/大字超出时保留自然高度并纵向滚动。
- 自定义壁纸下侧栏通栏透明，不再叠加整块矩形底板；紧凑模式仅当前入口使用局部超椭圆选中底色，宽窗保留 Miuix 的选中形状。选中表面遵循壁纸的 45% 不透明度与高对比度实心策略，普通主题保留原表面底色。
- 使用依赖现有 `MiuixNavigationRail`/item；实装前核对固定 SHA 的 `scrollController`、item padding 和安全区参数。需要玻璃质感时复用局部 surface，不写一套与现有组件脱节的导航手势。
- 横屏播放条内容区全宽、内部限宽 960 dp，基准 56 dp；保留封面、曲名、播放/暂停、队列，空间足够增加下一首。长曲名省略但语义标签完整。
- 不播放且没有当前/可恢复歌曲时不放“让音乐开始”占位条；暂停的已有歌曲保留操作。
- 横屏不做悬浮半透明播放条覆盖最后一首歌：由布局预留真实高度；定位当前歌曲按钮、snackbar、批量操作条共用覆盖区契约。
- mini player 与侧栏没有第二份播放状态；位置变化只重排，播放流仍由 `PlayerService` 提供，进度重绘保持局部隔离。

## 5. 搜索：优先级最高的结构重排

### 5.1 一条主滚动链

紧凑壳层只固定输入工具栏，下面使用一个有界 `CustomScrollView`：

```text
AdaptivePageScaffold
  top: SearchToolbar（TextEditingController / FocusNode 保持）
  body: CurrentTrackLocator
    CustomScrollView(controller: 既有 AutoScrollController)
      SliverToBoxAdapter：种类 + 平台菜单 / 筛选摘要
      SliverToBoxAdapter：结果数 / 刷新；或历史标题
      SliverList：历史、热搜；或带 AutoScrollTag 的结果
      SliverToBoxAdapter：加载 / 重试 / 更多 / 到底
```

也允许纵向充裕时把筛选做 pinned sliver，但**短高模式只固定输入一行**。不把无限列表塞进 `SingleChildScrollView`，不通过 `shrinkWrap + NeverScrollableScrollPhysics` 一次构建所有结果。历史/热搜支持空内容拖动；结果分页仍是懒加载。

### 5.2 输入与筛选状态

- 默认搜索首页：历史与热搜同一纵向滚动内容；足够宽时两个区域并排、仍共享主滚动，不制造两个互相竞争的纵向滚动层。
- 搜索类型一行横向滚动；平台收敛为带当前名称的选择器。名称很长时省略，菜单展示全名；保留无可用插件/不支持某类搜索的真实提示和插件管理入口。
- 点击输入框后，横屏软键盘触发专注模式；筛选入口合并进输入栏，可在可滚动浮层选种类/平台。搜索框、清除、提交都可达。
- 提交后收起键盘，恢复 rail/播放条；清空保持输入焦点及原有 `_home(leaveSearch: false)` 语义；返回先遵循 IME 消费，再离开搜索子状态/路由。
- `_query`、`_focus`、`_submitted`、`_kind`、`_platform`、历史、结果、分页和 generation 属于原页面 State；旋转不调用 `_search()`、不更换 provider、不清空结果。
- 结果 `AutoScrollTag` 索引始终对应曲目索引，不把新 sliver header 算成歌曲；自动定位与触底加载互斥条件保留。
- 切换搜索/其他 tab 后恢复同一结果与滚动锚点；数据集更换才按现有业务规则回到顶部。
- 封面/歌词关联搜索复用同一自适应结构，返回结果合同不变；通过专门用例防止误显示普通播放/全部播放操作。

### 5.3 滚动验收不是只检查没有异常

必须从输入区下方、筛选区、列表中段分别拖动，确认目标主滚动位置变化；横滑类型只改变横向偏移。检查 `RetainedTabView.IgnorePointer` 在动画结束后释放，隐藏页不接收焦点/触摸/语义。键盘出现后上下拖到最后一个历史词、最后一项结果及重试按钮，实际点按成功。

## 6. 所有页面的横屏规则

| 页面 | 手机横屏 | 平板 / 桌面宽窗 | 验收重点 |
| --- | --- | --- | --- |
| 首页 | 无独立顶栏；去掉重复问候占高；推荐用较小封面或响应网格，栏目都在主滚动内 | 网格按最小卡宽 160–180 dp 分列；榜单和推荐可分区 | 平台切换、下拉刷新、空插件/加载/失败可滚可点；横向推荐不驱动纵向标题 |
| 音乐库 | 快捷入口横排/换行；歌单正文连续滚动，完整显示操作 | 歌单/收藏/历史列表 + 所选详情双栏（P2-B），窄窗保留同一详情路由 | 选择/收藏/排序/导入状态及锚点保留；不因换布局重复读库 |
| 歌单 / 专辑 / 作者 / 榜单 | 封面约 96–128 dp 与元信息横排；取消 300 dp 固定 hero；播放/下载动作放可滚区 | 左侧简要信息，右侧列表仅在两边均满足最小宽度时启用 | 超长标题/介绍可展开；至少能直接看到列表起始；3000 首仍懒构建 |
| 设置 | 默认单列整卡、最大宽 960；标题与操作合理换行 | 每列至少 360 dp 时可双列**完整 section 卡片**，不是把行随意拆开 | 外观、语言、播放、下载路径、命名、后台、备份、插件、关于均留在对应共享容器；顺序/焦点可预测 |
| 插件 / 订阅 | 紧凑工具栏；导入/更新主动作保留；次要操作进更多 | 信息列表可增列，但导入表单仍限宽 | URL/JSON 长文本、键盘、错误、禁用/重排和确认弹窗 |
| 下载 | 汇总/筛选不长期叠多排；任务列表占主体；批量模式只保留一条操作栏 | 可增加状态/速度列；任务详情后续可侧开 | 暂停/取消/重试可达，路径和错误可展开；状态不因旋转丢失 |
| 播放队列 | 同一 modal 路由的连续区全高面板；标题+清空保留，曲目列表独立可滚 | 安全宽度至少 840 dp 时从尾侧开 360–420 dp 内容面板；折叠屏按物理屏区选择，列表 State 稳定（P2-C） | 拖排手柄命中区、边缘自动滚动、当前曲目定位、删除末项、空队列、Esc/焦点恢复 |
| 评论 | 标题简化，正文最大 760 dp，元信息合理折行 | 居中阅读列，不强行铺满窗口 | 长评论、长作者名、分页/重试、选择文字及返回 |
| 导入预览 / 音乐输入 | 表单和预览主滚动；确认操作在可用视口内 | 表单限宽，可旁置预览说明 | 多行输入、IME、选歌/全选及最后一项可达；导入中旋转不重复提交 |
| MV | 画面适配实际剩余区域；非全屏仍可返回；全屏隐藏 App 导航 | 控件保持可达，尊重视频长宽比，不裁掉字幕/进度 | 横竖屏、全屏退出、系统返回、方向策略恢复、音乐/MV 互斥和播放意图保持 |

设置两列的焦点/阅读顺序按整卡从上到下再到下一列；若引入双列后的语义顺序不自然，先交付单列限宽。系统文件选择/分享/媒体通知仍由平台负责，预览不模拟它们已经实现。

## 7. 全屏播放器与歌词

- 全屏播放器隐藏全局 rail/mini player，避免重复控制；顶栏保留关闭、队列/更多。
- 依据**局部**可用宽度：实装以 `Cw >= 560` 为双栏入口，最小预算为“控件 224 + 间隔 16 + 歌词 288 + 两侧留白 32 = 560 dp”。原设计 600 dp 在 568×320 仍退到纵向，实测紧凑控件后下调；更窄或安全区占用更多时保留分页。
- 左侧通常约 42% 且限制宽度；低高度改为 48 dp 缩略封面、单行标题/歌手，主 transport 固定在面板底部，元信息和次要动作可滚动，动作条可横滑。窄矮窗亦固定主 transport，不要求先滚过大封面才能暂停。标题和控制按钮仍支持文字缩放，命中区至少 48 dp。
- 右侧歌词使用 Flutter 排版、绘制和手势；Rust 继续负责解密、格式解析、Baka 修复、对唱/背景人声、时间轴与数值运动。保持既有 FFI 合同，不启用 `native-lyric-renderer`。
- 不够双栏时保留封面/歌词 `PageView` 及用户选中页，下面保留紧凑 transport；不要为横屏新建第二个歌词文档/时钟。
- 旋转/字号变化会让行高变化：保持当前 lyric line + 行内锚点/用户浏览意图，重算 Flutter 布局；不盲目恢复旧像素偏移，也不把用户正在回看歌词强行拉回当前行。
- 保留翻译/音译、逐字高亮、左右对唱、背景人声、空行、seek/偏移、长段落、无歌词状态。只出现基础歌词格式不算行为 parity 完成。
- 背景继续采用当前封面取色/流动方案；短高减少昂贵玻璃覆盖面积。减少动态效果与辅助功能下不自动隐藏关键控件。

## 8. 浮层、键盘、安全区、手势

实装采用 `showAdaptiveSheet / AdaptiveSheetBody` 和 `AdaptiveOverlayDialog`，保留 Material 路由及 Miuix popup host 的关闭/返回合同；业务内容只写一次：

| 场景 | 展示与限制 |
| --- | --- |
| 矮屏 + 少量操作 | 锚定菜单或居中限宽对话框；48 dp 命中区，超长菜单滚动 |
| 矮屏 + 音质/偏移/批量下载等长内容 | 当前使用近全可用高度的限宽底部面板；高度来自避让后的约束；标题随正文滚动，批量下载提交固定，其他确认可滚到；尾侧面板留后续 |
| IME 后可用高度极小 | 表单用几乎全可用高度；标题精简、输入及确认可滚到；避免固定最小高度大于剩余高度 |
| 宽屏队列 / 详情 | 尾侧面板 360–420 dp；保留蒙层、关闭入口、Esc/返回及焦点恢复 |
| 确认删除 / 清空 | 限宽对话框；危险操作不因横屏换成无确认的图标 |

共用规则：

1. safe area **只消费一次**，左右刘海与 Android 侧边三键导航都要覆盖；背景可延伸，交互控件避开。页面内边距 = 已算安全区 + 设计间距，不用 `copyWith(left: 16)`抹掉前者。
2. 键盘打开/关闭、浮动键盘/硬件键盘、iPad 分屏分别测；`viewInsets.bottom == 0` 不等于没有输入焦点。
3. 浮层开启时锁定背景操作、焦点进入浮层，关闭后返回触发控件。旋转保留已输入数据，必要时改变浮层外壳但不重复创建提交操作。
4. iOS 边缘返回、Android 预测返回、歌词横向分页、列表纵向滚动、seek 横拖和队列拖排分别拥有手势区域；避免在页面根部增加全屏拖动检测吞掉子控件。
5. Snackbar、当前播放定位、批量操作条和 mini player 共享布局占用信息；不重复叠加 `MediaQuery.padding.bottom`，也不遮住最后一行/重试。

## 9. 实施架构与状态契约

以下名称是拟新增组件，不是现有 API：

```text
lib/ui/adaptive/
  adaptive_layout.dart           窗口指标 / 布局选择；纯 UI 规则
  adaptive_page_scaffold.dart    紧凑/大标题、宽度与 inset 所有权
  adaptive_overlay.dart          菜单/对话框/侧面板展示策略

AppShell
  全尺寸 popup/snackbar host
  稳定 shell composition
    navigation slot（0 / 80 / 240）
    RetainedTabView（位置/身份保持）
    bottom navigation slot（仅 compact portrait）
    mini player slot（按模式测量）
```

- **避免** `if (wide) Row(child: RetainedTabView(...)) else Column(child: RetainedTabView(...))` 让整个页面子树随旋转销毁。固定槽位、稳定 key/State，一次挂载；隐藏模式调整尺寸/语义/命中，而非复制页面。
- 保留 `RetainedTabView` 的按需挂载和状态缓存；只有真实切 tab 触发页面过渡，改变尺寸不伪造切页。隐藏页暂停 ticker、移除语义与焦点命中。
- 搜索 controller、筛选、分页、请求 generation；library selection；downloads selection；settings draft；player/queue/lyric 状态都有单一所有者。
- 列表↔网格/单双栏切换保存业务 ID 锚点和相对位置；同一数据集下不是每次回到顶部。关闭详情回到原位置。
- Miuix 弹窗 host 继续全高，保留既有“只避键盘一次”的测试。所有新设置入口（如果后续确有必要）放外观 section 的共享卡片内；本轮不新增面向用户的横屏调参页。
- 新增 UI 排版属于 Flutter；现有 Rust 业务合同保持。仅为布局重排增加 Rust/JS 业务副本会扩大风险，故不纳入本项目。
- 如需音乐库 master-detail 的路由重组，放独立后续提交；首批可以保留现有 `Navigator.push`，不要为了侧栏一次改掉全部导航架构。

## 10. 分期与原子提交

| 优先级 | 独立交付 | 主要文件 | 完成门槛 |
| --- | --- | --- | --- |
| **P0-A** | 自适应指标、紧凑顶栏、侧栏、单层播放条 | `ui/adaptive/*`、`ui/shell/app_shell.dart`、`widgets/mini_player_bar.dart` | 断点、IME、安全区、空播放、四 tab 状态测试通过；竖屏玻璃导航回归 |
| **P0-B** | 搜索 sliver 结构、紧凑筛选、关联搜索 | `features/search/*`、必要的 locator 接线 | 完整 shell 下历史/热搜/结果/错误均可滚；IME、旋转、分页、关联结果全部通过 |
| **P1-A** | 播放器低高度布局及歌词保持 | `player/now_playing_layout.dart`、`player/player_page.dart` | transport 直接可达；横竖来回不暂停、不重置；AMLL 行为和 existing pager 测试通过 |
| **P1-B** | 浮层与 IME 统一 | `widgets/baka_menu.dart`、批量/音质/偏移等 sheet | 横屏+键盘所有确认可达；遮罩/焦点/返回/旋转不丢数据 |
| **P1-C** | 歌单/首页/库/设置/插件/下载/评论逐页 | 第 6 节文件 | 每页有短高与长文本用例；所有设置仍成组；大列表保持懒构建 |
| P2 | 宽屏 master-detail、折叠屏细化、体验优化 | 独立导航与页面布局提交 | 双栏关闭/旋转/返回一致，铰链测试通过，性能/无障碍验收 |

P0-A 与 P0-B 是“横屏搜索可用”的共同门槛，只有侧栏落地时不标整体完成。每项完成后做相关测试、审查 diff、仅提交本项代码/测试/文档；不顺带提交工作区多语言等其他修改。不自动 push。

iOS 共用 UI 变更每个原子提交同步 `IOS_STATUS.md`。Apple 编译、iPhone/iPad 设备验证、免费账户签名及真实续签周期继续独立列待办，不被 HTML/Windows 测试替代。

## 11. 验收矩阵

### 11.1 窗口与环境

| 维度 | 必测 |
| --- | --- |
| 手机横屏 | 568×320、667×375、740×360、844×390、915×412（逻辑 dp；按真实安全区再测） |
| 竖屏回归 | 320×568、390×844；先搜索/滚动再横屏再竖屏 |
| 中/大窗 | 600×600、1024×600、1280×800、768×1024；桌面拖动跨断点；iPad 分屏 |
| 断点边界 | 宽 519/520、599/600、1199/1200；高 479/480、599/600；IME 前后布局稳定 |
| 安全区 | 左/右刘海各一次、底部 home indicator、Android 手势/侧边三键导航、铰链 |
| 字体语言 | 简中/繁中/英文长标签；1.0/1.3/1.6/2.0 字号，深浅色、高对比、减少动态效果 |
| 输入 | IME 关闭/弹出/切换输入法；键盘约 160–240 dp 的短高组合；硬件键盘焦点；输入中旋转 |
| 数据 | 无插件/单插件/多平台长名称；空/短/满 20 历史；加载/失败/分页；3000 首列表；超长曲名/路径 |

### 11.2 自动化用例规划（实际通过范围见第 12 节）

- `test/adaptive_layout_test.dart`：默认优先级、局部约束、边界值、避让一次、极小窗口非负尺寸。
- 壳层用例合并进 `test/search_landscape_test.dart`：导航模式、无播放时空间回收、紧凑播放条、安全区、大字、搜索页保持挂载；更多页级保留和设备语义测试继续补充。
- `test/search_landscape_test.dart`：**完整 shell**，打开输入→提交→滚动结果→下一页→换 tab→旋转→回来，查询/平台/结果/锚点保持；验证拖动改变 offset 和底部按钮可点击，而不只 `takeException()==null`。
- `test/landscape_overlay_test.dart`：音质/队列/批量下载/目录/命名/插件表单，输入、旋转、关闭、焦点恢复、确认可达。
- 扩充 `ui_layout_test.dart`、`lyric_pager_regression_test.dart`、`collection_header_layout_test.dart`、`settings_keyboard_layout_test.dart`、`retained_tab_view_test.dart`；保留 dock 动效及大集合测试。
- `flutter analyze --no-pub`、相关 Widget 测试、全量 Flutter 回归；Rust 合同未变仍按发布门禁跑 workspace 测试，避免把布局优化当 native parity 证明。

### 11.3 真机与可用性门槛

1. 无 RenderFlex overflow、截断关键操作、零高结果区或覆盖末行；触摸/鼠标都能实际滚动到末项。目标基准 844×390 有播放时，首屏可看到约 3 行 56 dp 曲目（真实安全区/字体下核验）。
2. 暂停、返回、搜索提交、弹窗确认不依赖看不见的手势。标准字号基础触控目标至少 48×48 dp。
3. 旋转十次以及键盘开关十次：播放不中断；搜索/输入/选中项/队列顺序不丢；不出现重复加载或多余服务实例。
4. TalkBack/VoiceOver 按逻辑顺序读到全部入口；隐藏的底栏/侧栏/背景页不被读出；对比度与大字人工检查。
5. Android profile 模式比较同一设备改前/改后帧时间、内存、长列表/歌词拖动；60/120 Hz 按设备帧预算评估。旋转不重复解析歌词、不逐帧重建全部 shell。
6. iOS 条目记录设备/OS/Xcode 版本及脱敏证据；模拟器结果与真机结果分列。免费签名/续签不属于本轮已经验证的能力。

## 12. 本轮实际验证与下一步

### P0：自适应导航和搜索（`78c9c44`）

- 新增 `AdaptiveLayout`：按安全窗口宽高选择底栏、80 dp 侧栏、展开侧栏或菜单；低高度 IME 隐藏导航/播放条，普通页面只避让一次，弹层 host 仍覆盖全窗。
- 壳层保留 `Row / Expanded / RetainedTabView` 的稳定祖先，搜索输入/焦点/结果和滚动不因旋转重建。紧凑窗使用小顶栏，搜索使用自身输入工具栏；无当前歌曲时回收播放条空间，横屏使用单层紧凑播放条。
- 搜索只有一条 `CustomScrollView` 主滚动链：发现内容、类型、来源提示、结果统计、懒加载结果/尾部均进入 sliver；短高时来源/类型也可从工具栏菜单操作，保留 provider 身份、选择封面/歌词、分页和当前歌曲定位合同。
- 内容宽度上限：首页 1440、搜索 1060、音乐库/设置 960 dp；不改变设置分组容器。
- 实施前基线 20 项通过；7 文件定向套件最初 45 项通过；随后补充全窗导航切换及真实分页用例，`search_landscape_test.dart` 5 项通过。最终 `flutter test --no-pub --concurrency=1` **395 项全部通过**，包含扩充后的全部定向用例。
- `flutter analyze --no-pub`：零问题。Windows 主机 Flutter **3.47.2**、Dart **3.13.2**，定向命令：

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 test/adaptive_layout_test.dart test/search_landscape_test.dart test/search_selection_test.dart test/search_page_test.dart test/settings_keyboard_layout_test.dart test/retained_tab_view_test.dart test/localization_test.dart
  ```

### P1-A：播放器及歌词保留（`531e491`）

- `NowPlayingLayout` 使用局部宽高决策；568×320、667×375、844×390 的真实 `PlayerPage` 首屏可直接点击暂停/前后曲/收起，安全区及 1.6 倍文字测试通过。保留同一个服务、时钟和曲目。
- 歌词子树通过稳定 key 在分页/双栏间重挂载，隐藏面板仍保留视口但不参与触摸/语义；12 次窗口/显隐切换测试验证同一 State 和 controller。
- 手动浏览保存“行 + 行内比例”而非旧像素偏移；排版高度提供给 `itemExtentBuilder`，修复旋转后不可见行的旧前缀高度导致锚点漂移。真实 Rust 插件歌词 + PlayerPage 用例验证换行/字号变化后仍定位同一行。
- 顶栏接入显式封面/歌词切换；修复 pager 初次点击被 lazy 字段初始化吞掉的问题，并将跳页移至帧末，覆盖减少动态效果及动画未结束再次切换。
- 6 文件定向回归 **37 项通过**；`flutter analyze --no-pub` 零问题；`flutter test --no-pub --concurrency=1` **409 项全部通过**。未改歌词解析/时间轴/数值运动合同，未启用归档 renderer。

### P1-B：共享浮层和输入（`b34ca1e`）

- 选择列表、音质、歌词偏移、批量下载、插件导入接入统一限宽面板。短高使用剩余高度而非整屏百分比；底部安全区/IME 取最大值，只避让一次，旋转不新建路由或加载任务。
- 长标题/曲目信息与选项共享滚动体，批量列表仍是懒 sliver，音质/全选控件可随列表滚走，提交留在可见底部；3000 首用例保持选择且只构建可见附近行。
- 设置路径/命名、歌单新建/重命名/删除/清空接入 `AdaptiveOverlayDialog`：Miuix 窗口弹层保留，标题、说明、输入和确认一起滚动；按钮使用 Wrap 适应大字，主设置 section 卡片未拆分。
- 新回归覆盖 568×320/844×390、1.6–2.0 倍文字、长表头末项、真实提交返回、IME 一次避让、旋转保留草稿/选择/加载次数、短高设置确认；相关套件 **31 项通过**，`flutter analyze --no-pub` 零问题。全量回归在页面专项收尾再执行。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 test/settings_keyboard_layout_test.dart test/landscape_overlay_test.dart test/track_quality_picker_test.dart test/batch_download_sheet_test.dart test/search_landscape_test.dart test/search_selection_test.dart
  flutter analyze --no-pub
  ```

### P1-C：歌单 / 专辑 / 作者详情（`6ad1336`）

- 按局部安全视口决策；低于 480 dp 可用高度取消至少 300 dp 的 hero，改为 56 dp 工具栏 + 可滚 96 dp 封面摘要。播放全部直接可点，搜索保留工具栏入口，下载/保存/刷新归入更多；普通竖屏保留原头图。
- 新详情面板提供完整标题/作者/介绍，长文本与关闭一起滚动，不因摘要省略而丢失内容；新宿主标签补齐简中/繁中/英文。左右安全区单次消费，正文/列表限制到 1060 dp，拖排手柄扩到 48 dp。
- 同一 `CollectionView`、`AutoScrollController` 和带稳定 key 的 sliver 树；旋转恢复首个可见行及行内比例，而非含旧 hero 高度的像素偏移；只检查已挂载 tag，超出缓存才定位锚点，3000 首不整体展开。
- 6 文件相关套件 **43 项通过**，`flutter analyze --no-pub` 零问题。新增覆盖左右刘海、568×320/667×375/844×390、2 倍字体、完整详情关闭/播放/更多刷新可达、局部短视口、同一行比例恢复、IME/旋转保留筛选与拖排模式及加载次数；原排序持久化、作者专辑、当前播放定位、750/3000 首懒构建回归通过。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 test/collection_header_layout_test.dart test/collection_sort_test.dart test/artist_albums_test.dart test/current_track_locator_test.dart test/discovery_and_large_collection_test.dart test/localization_test.dart
  flutter analyze --no-pub
  ```

### P1-C：首页推荐（`faf8d0f`）

- 短高推荐封面降到 112 dp、榜单封面 48 dp；平台选择放进栏目标题，收起重复问候与装饰性副标题，缩小栏目间距；字体仍正常随系统缩放，竖屏保留原 164 dp 封面。
- 首页纵向 feed 与推荐横向列表分开响应手势；仅保留推荐懒视口，宽度变化按“卡片 + 卡片内比例”恢复横向偏移。覆盖推荐已滚出主视口后旋转再返回，避免丢失位置；平台/异步 generation 合同保持，旋转不重新拉取推荐。
- 新增本地 Rust 插件 fixture，提供真实推荐/榜单与调用计数；568×320/667×375/844×390、1–2 倍文字、左右滚动不带动主 feed、最后榜单可达、错误重试与切平台通过。相关 4 文件 **19 项通过**，`flutter analyze --no-pub` 零问题。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 test/home_landscape_test.dart test/home_platform_test.dart test/home_discovery_dock_test.dart test/search_landscape_test.dart
  flutter analyze --no-pub
  ```

### P1-C：队列 / 下载 / 输入 / 插件 / 评论（`616c726`）

- 新增 `AdaptivePageBody`，仅供独立小顶栏 Miuix 页面：滚动视口在顶栏下、IME/底部安全区上，避免聚焦/程序滚动把控件送到顶栏后；消费过的垂直 inset 从子树移除，原窗口指标留在 `AdaptiveLayoutScope`，全窗 popup host 不缩小。左右安全区不被 gutter 覆盖，普通内容限宽 960 dp、音乐输入 720 dp。
- 队列改为单个 `CustomScrollView`：控制摘要可滚走，`SliverReorderableList` 保持懒构建和原拖排透明代理、双向滑删；保留同一 AutoScrollController、定位和当前歌曲。右侧刘海加入定位按钮避让；删至空队列同步禁用清空按钮；清空确认使用全内容可滚弹层。
- 下载使用带任务 key 的 `ListView.builder`，3000 条不提前生成整列表；短高空态可滚动。菜单限高，详情面板展示完整标题、错误/状态和路径，确认/关闭位于键盘上方；任务和下载服务不因旋转重建。
- 音乐输入移除重复键盘空白，表单/预览仍在共享卡片中。来源选择器改用窗口级 Miuix 控件，修复原局部 popup controller 随懒内容销毁后的回调异常。插件主页面增加水平 SafeArea、960 dp 上限和短高紧凑标题；四类 Material 对话框允许标题/内容整体滚动。
- 评论使用 760 dp 阅读列、短高 56 dp 缩略封面；主列表、回复展开和可选择正文使用独立 PageStorageKey，避免展开布尔值与内部滚动偏移的类型冲突。旋转不重复加载，展开回复和分页行为保留。
- Windows / Flutter **3.47.2** / Dart **3.13.2**：分析零问题；9 文件 **50 项通过**。新增回归验证真实 Rust 队列/插件合同、568×320/844×390、160 dp IME、1.6–2 倍文字、左右刘海、3000 条懒构建、拖排手柄 48 dp / 边缘自动滚动 / 滑删 / 删除末项、导入草稿/预览/回复旋转保留和分页末项。首轮评论测试的回复 fixture 缺少协议必填字段，补齐后复跑通过；未放宽生产解析合同。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter analyze --no-pub
  flutter test --no-pub --concurrency=1 --reporter expanded test/secondary_landscape_test.dart test/music_input_test.dart test/plugins_page_test.dart test/plugin_sort_page_test.dart test/music_comments_page_test.dart test/queue_swipe_tile_test.dart test/player_queue_test.dart test/import_playlist_preview_test.dart test/current_track_locator_test.dart
  ```

- 日志位于已忽略的 `artifacts/landscape-secondary-tests.log` 与 `artifacts/landscape-secondary-analyze.log`，不随源码提交。最终集成结果见下方汇总；本节不是 Apple/设备验证记录。

### 汇总回归：歌单编码 isolate 修复（`ce86399`）

- 首轮全量 `flutter test --no-pub --concurrency=1 --reporter expanded`：**467 项通过、1 项失败**。`collection_sort_test.dart` 导入快照保存定向复现，错误为 `Illegal argument in isolate message`；同方法的事务闭包间接让编码闭包捕获 LibraryService 及播放器 listener 的 Future。
- 导入保存、批量添加改为顶层 worker + `compute` 的显式参数，继续后台编码；原去重、前插顺序、原始 ID/JSON、事务写入合同保持。未新增业务或启动 Rust 迁移。页面测试新增成功反馈断言，独立两条回归挂接不可发送的 ReceivePort listener，确保服务对象不进入消息。
- **24 项定向测试通过**；改动 Dart 文件静态分析零问题。全量复跑已通过，最终集成结果见下方汇总；首轮日志保留为 `artifacts/landscape-full-tests.log`。

  ```powershell
  flutter analyze --no-pub lib/services/library_service.dart test/playlist_isolate_test.dart test/collection_sort_test.dart
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 --reporter expanded test/playlist_isolate_test.dart test/collection_sort_test.dart test/playlist_order_test.dart test/music_input_test.dart test/playlist_import_storage_test.dart test/library_playlist_actions_test.dart
  ```

### P1-C：MV 控件与长错误（`2b9f705`）

- 新用例实际复现 568×320 / 2 倍字下控制条右侧溢出 193 dp，以及长启动错误纵向溢出。MV 自身头尾控制层改为安全区域内有界 Column，中间播放提示/错误由剩余高度约束；视频仍独立占满原视口，控件显隐和旋转不改变 video Element。
- 播放与全屏固定在底栏两端，音量/清晰度/倍速在宽度不足时横滚；时间根据安全宽度及字号单独显示，字号不缩小。图标按钮与进度拖动区至少 48 dp；中间空间不足时仅保留底部播放，不叠加大播放按钮。
- 完整错误和重试在头尾之间滚动，失败时收起无效时间轴、仍保留可用清晰度/全屏入口；返回/全屏不被错误挡住。未改 MV 解析、播放互斥、控制器、系统方向设置或选项路由。
- 定向分析零问题，4 文件 **21 项通过**：视频尺寸/显隐、320×320/568×320/844×390、2 倍字体与左右刘海、实际点击、横滚不触发 seek、旋转保持 video Element、长错误重试，以及原清晰度/音量/播放控制器/Rust FFI 回归。

  ```powershell
  flutter analyze --no-pub lib/features/mv/mv_player_surface.dart test/mv_player_surface_test.dart
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 --reporter expanded test/mv_player_surface_test.dart test/mv_options_test.dart test/mv_playback_controller_test.dart test/mv_ffi_test.dart
  ```

- 主机视觉复核：`artifacts/landscape-ui-review/` 内 3 张 Flutter fixture PNG（568/844 控件、568 错误末项）逐张检查；测试加载 Windows 微软雅黑及 MaterialIcons 字体，使用占位渐变而非真实视频。生成用例 3 项通过；素材/工具保持在忽略目录，不纳入功能代码或设备证据。MV 系统方向恢复、真机视频与媒体互斥仍按设备矩阵验收。

### P2-A：连续屏区与折叠路由（`f48d345`）

- 新增 `AdaptiveDisplayRegions` / `AdaptivePane`：按真实遮挡或半开折痕拆分连续屏区，多铰链逐区求交，平放零宽折痕保留完整窗口；优先最大可用区域，同面积遵循阅读方向。横向铰链配合 IME 只扣除实际相交屏区的键盘高度。
- 每个屏区获得局部 `MediaQuery.size`、安全区/键盘/系统手势 inset 和平移后的 display feature；导航、输入、进度条、浮动播放器与页面 popup host 位于同一连续区。保持稳定的 Stack / Positioned / MediaQuery 祖先，姿态变化不重建页面 State 或控制器。
- 壳层及普通 `AdaptivePageRoute`、全屏播放器入口接线，覆盖搜索/首页/音乐库详情、输入、插件、设置、队列、评论、MV 等现有导航。这里只收敛布局，Rust 业务/歌词及播放服务保持原合同。
- 6 文件定向 **45 项通过**，含 7 项新折叠模型/路由回归、完整壳层搜索草稿/当前歌曲保留、书本/桌面姿态、双铰链、IME 分区、方向及既有路由/浮层操作。全项目分析首轮遇到共享工作区中壁纸新页面尚在创建的 4 项引用错误，相关日志单独保留；16 个相关文件定向分析零问题，最终全量集成另记。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  flutter test --no-pub --concurrency=1 --reporter expanded test/foldable_layout_test.dart test/search_landscape_test.dart test/adaptive_layout_test.dart test/landscape_overlay_test.dart test/library_playlist_actions_test.dart test/track_identity_navigation_test.dart
  ```

- 日志在忽略目录 `artifacts/adaptive-workspace/`。音乐库双屏主从与尾侧队列见 P2-B/C；Apple/Android 真机姿态、OEM 铰链报告、键盘及读屏/性能仍待设备验证。

### P2-B：宽屏音乐库主从工作区（`e6af84e`）

- 平放窗口的安全宽度至少 1000 dp、安全高度至少 600 dp、IME 后至少 280 dp 时，音乐库显示主从双栏。主栏预算为 360 dp 内容加 80/240 dp 导航，详情使用余下空间；保留整窗导航/顶栏策略，但左右安全区只由实际所属窗格消费。RTL 镜像。
- 书本/桌面姿态有两个至少 360×320 dp 的可用物理屏区时，按阅读顺序放置音乐库和详情，铰链直接作为分隔；空间不足时显示单个连续屏区。主栏编辑器打开 IME 时优先保持编辑器可见。
- `AdaptiveDetailWorkspace` 保留主栏与详情 Navigator；歌单、收藏和历史在详情区打开，重复点选不重开，另选项目替换详情。窄窗只显示详情，返回先退出详情的下级路由，再回到原列表。切换一级页、折叠、旋转保留 State、筛选和控制器。
- 隐藏窗格与退场/隐藏一级页冻结之前的 viewport、MediaQuery 和页面配置，避免不可见的重排把滚动位置夹到新列表末端；隐藏页排除焦点与语义。可见页面继续响应实际窗口约束。
- 主栏重命名更新同一详情 State 的元信息；删除选中歌单关闭详情；详情移除曲目后同步主栏数量。嵌入详情不重复显示浮动播放器，主栏保留唯一 mini player。播放器及 MV 从根 Navigator 打开，不被嵌套详情裁切。
- 新增 12 项布局测试与 5 项真实音乐库测试，覆盖断点、双轴铰链、RTL、局部刘海/IME、返回顺序、3000 首懒列表、三语/两倍字体、过滤、切页/旋转锚点、重命名删除和真实媒体入口。SQLite/FFI 测试交替等待真实 I/O 与 fake-clock 帧，避免固定 90 ms 等待后在加载动画中空转。
- Windows / Flutter 3.47.2 / Dart 3.13.2：11 文件定向 **79 项通过**，全项目分析零问题。初次集成首页独立 fixture 的末项定位出现一次失败，单独重跑通过，完整 11 文件重跑亦通过；非主从页面修改，原日志保留。日志位于 `artifacts/adaptive-workspace/`。Apple/设备姿态与键盘、读屏、触摸和性能验证继续待办，侧队列见 P2-C。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  $env:TEMP = Join-Path (Get-Location) 'artifacts\adaptive-workspace\temp'
  $env:TMP = $env:TEMP
  flutter test --no-pub --concurrency=1 --reporter expanded test/library_workspace_test.dart test/adaptive_detail_workspace_test.dart test/retained_tab_view_test.dart test/adaptive_layout_test.dart test/search_landscape_test.dart test/library_playlist_actions_test.dart test/collection_sort_test.dart test/localization_test.dart test/shell_top_bar_test.dart test/wallpaper_shell_test.dart test/home_landscape_test.dart
  flutter analyze --no-pub
  ```

### P2-C：连续屏区尾侧队列（`7fe44ac`）

- mini player 与全屏播放器统一调用 `openPlayerQueue`，始终使用根 Navigator 的同一 `PopupRoute`。安全可用宽度至少 840 dp、高度至少 280 dp 时尾侧展示 360–420 dp 内容面板，另计其所属安全 inset；较窄/较矮窗口使用完整连续屏区，RTL 镜像。
- 存在多个至少 320×280 dp 的可用物理屏区时，队列选择阅读顺序的尾区：书本尾屏、桌面下屏。IME 占用下屏后转入可用上屏；滑入动画在所属屏区内裁切，标题、列表和确认操作均避开铰链。
- 保留同一 `PlayerQueuePage` State 与 `AutoScrollController`，旋转/折叠/字体变化按已挂载行及行内比例恢复阅读锚点；跨 Miuix 顶栏的二次测量保留原锚点，原生队列变化或用户拖动优先。3000 首队列继续懒构建，播放、拖排、滑删、清空均调用既有 Rust/服务合同。
- 标题改为 Miuix 主题下的有界 Row：关闭/返回及清空固定 48 dp，长标题在两者之间省略，修复英语两倍字体覆盖清空按钮的命中区。保留蒙层、根级焦点闭环/恢复及 Esc/返回；显示清空确认时先关闭确认，随后才退出队列。系统减少动态效果时取消入退场动画。
- 主机验证：Windows / Flutter 3.47.2 / Dart 3.13.2，7 文件 **45 项通过**（含 15 项新模型/实际页面测试），全项目分析零问题。覆盖断点/安全区、RTL、书本/桌面/IME、3000 首及多姿态阅读锚点、两入口、根级焦点、真实拖排与边缘自动滚动、双向滑删、删除末项停止/清空和两倍字体确认。
- 测试修正：服务单例的持久化 Future 链跨 Widget fixture 时留在上一 fake-async 调度器；新增用例在 real-I/O zone 内驱动 UI，并等待异步停止完成，生产服务保持原样。初轮还包含一个不存在的测试文件路径；最终命令使用实际的 `floating_player_test.dart`。失败与最终通过日志分别保留于 `artifacts/adaptive-workspace/`。

  ```powershell
  $env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
  $env:TEMP = Join-Path (Get-Location) 'artifacts\adaptive-workspace\temp'
  $env:TMP = $env:TEMP
  flutter test --no-pub --concurrency=1 --reporter expanded test/queue_panel_test.dart test/secondary_landscape_test.dart test/player_queue_test.dart test/queue_swipe_tile_test.dart test/player_landscape_test.dart test/floating_player_test.dart test/landscape_overlay_test.dart
  flutter analyze --no-pub
  flutter test --no-pub --concurrency=1 --update-goldens --reporter expanded artifacts/adaptive-workspace/workspace_review_test.dart
  ```

- Flutter 真实字体视觉复核 **8 项通过、8 张 PNG 已检查**：宽屏/书本/桌面主从，宽窗侧队列、英语两倍字书本队列、桌面 IME 确认、568×320 紧凑队列及 RTL。使用真实 SQLite/FFI 页面，微软雅黑/MaterialIcons 主机字体与占位曲目、模拟铰链/键盘；截图及临时 fixture 留在忽略目录。初轮截图工具的嵌套 `runAsync`、滚动后尚未布局的点击已修正，最终日志为 `workspace-review-validated.log`。
- 以上为主机证据；Apple 编译、物理姿态/OEM 报告、真实系统键盘、读屏、触摸与帧时间仍按设备矩阵验收。完整集成结果见下节，既有 iOS parity 和免费签名/续签限制保持可见。

### 一级页面横屏顶栏（`3f8fa29`）

- 首页、搜索、音乐库、设置在横屏直接从正文开始，移除独立顶栏和其高度；保留安全区、页面间距及侧栏。竖屏大/小顶栏、搜索输入行和二级返回栏保持原有行为。
- 新增主壳层回归覆盖 568/844/1280 dp 横屏、四页切换、旋转后的 State 保留与竖屏恢复、竖屏平板、菜单/IME 回退；直接断言顶栏组件消失且页面顶部 padding 仅含系统安全区。
- Windows 主机定向 **50 项测试通过**；本次变更的 4 个 Dart 文件静态分析零问题。这里是共享工作区主机验证，不是设备运行或发布构建证据。

  ```powershell
  flutter test --no-pub --concurrency=1 test/shell_top_bar_test.dart test/adaptive_layout_test.dart test/search_landscape_test.dart test/home_landscape_test.dart test/wallpaper_shell_test.dart test/foldable_layout_test.dart test/retained_tab_view_test.dart test/settings_keyboard_layout_test.dart
  flutter analyze --no-pub lib/ui/adaptive/adaptive_layout.dart lib/ui/shell/app_shell.dart test/adaptive_layout_test.dart test/shell_top_bar_test.dart
  ```

### 横屏侧栏收尾（本提交）

- 四入口按实际可用高度上下对齐、等距分布；宽窗保留展开/收起按钮，短高/大字采用可滚内容及至少 48 dp 点击区。壁纸下移除通栏矩形底色，仅选中入口使用局部圆角表面；普通主题与高对比度策略保持一致。
- Windows / Flutter 3.47.2 / Dart 3.13.2：专项 **12 项通过**，全量 **606 项通过**（2 分 51 秒），静态分析零问题。专项首轮 6 项失败准确复现旧版的贴顶堆叠和 86% 通栏底色，修复后覆盖旋转/页面状态、展开/收起、安全区、两倍英文字号及深浅色/高对比度；像素逐点验证侧栏边缘和按钮间隙与共用壁纸一致。
- 20 张 Noto Sans SC / Material Icons 主机截图已复核，包括横竖屏四页、568/844/1280 dp、深浅色及高对比度；日志与图片保留在忽略目录 `artifacts/sidebar-polish/`。主机证据不代表 Apple 编译、真机触摸/读屏/性能或免费账户签名/续签验收。
- Android ARM64 debug APK 构建成功（`build/app/outputs/flutter-apk/app-debug.apk`），保留既有 package_info_plus KGP 迁移提示；iOS 工程静态检查 5 项通过，3 个 Dart 文件格式与 diff 检查通过。Rust 与平台代码未调整。

  ```powershell
  flutter test --no-pub --concurrency=1 test/shell_top_bar_test.dart test/wallpaper_shell_test.dart --dart-define=wallpaper.font=C:/Windows/Fonts/NotoSansSC-VF.ttf --dart-define=wallpaper.icons=D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf --dart-define=wallpaper.screenshotDirectory=artifacts/sidebar-polish/after
  flutter analyze --no-pub
  flutter test --no-pub --concurrency=1
  python -m unittest discover -s scripts -p test_ios_shell.py -v
  flutter build apk --debug --target-platform android-arm64 --no-pub
  ```

### P2 全量集成验证（功能基线 `7fe44ac`）

- Windows / PowerShell，Flutter **3.47.2**、Dart **3.13.2**、Rust/Cargo **1.93.1**、NDK **29.0.14206865**。对应 P2-A `f48d345`、P2-B `e6af84e`、P2-C `7fe44ac`，亦包含已独立提交的顶栏、壁纸、播放器重排及本地详情过渡修复。
- 此轮全量结束后，共享工作区又出现独立队列滑动视觉测试/绘制更新；这些后续编辑保持原样，与以下 **592 项**基线结果、APK 快照和本次文档提交分开。

| 检查 | 本轮结果 | 本地证据（`artifacts/adaptive-workspace/`） |
| --- | --- | --- |
| 全量 Flutter | **592 项全部通过**，2 分 55 秒，退出码 0 | `p2-full-tests.log` |
| 全项目分析 | **零问题**，11.2 秒 | `side-queue-analyze-final.log` |
| 5 个侧队列相关 Dart 文件格式 | 通过，0 个文件变化 | `p2-format.log` |
| Rust workspace | **165 项通过、2 项既有在线测试 ignored**；23 组结果均为 ok | `p2-rust-tests.log`、`p2-rust-summary.json` |
| iOS 工程静态检查 | **5 项通过**，仅工程结构与配置脚本 | `p2-ios-shell-tests.log` |
| Android ARM64 debug | **构建成功**，Rust release 复用编译 0.35 秒、Gradle 56.0 秒；ZIP 仅包含 `arm64-v8a`，FFI ELF 为 64 位小端 AArch64 | `p2-android-build.log`、`p2-apk.json` |
| 实际 Flutter 布局视觉复核 | **8 项通过、8 张截图已检查**，范围见 P2-C | `workspace-review-validated.log`、`*.png` |

```powershell
$env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
$env:TEMP = Join-Path (Get-Location) 'artifacts\adaptive-workspace\temp'
$env:TMP = $env:TEMP
flutter test --no-pub --concurrency=1 --reporter expanded
flutter analyze --no-pub
dart format --output=none --set-exit-if-changed lib/features/queue/player_queue_page.dart lib/features/queue/player_queue_presenter.dart lib/player/player_page.dart lib/widgets/mini_player_bar.dart test/queue_panel_test.dart
python -m unittest discover -s scripts -p test_ios_shell.py -v

# Rust 测试复用前轮低内存目录；生产配置保持原样。
$env:CARGO_TARGET_DIR = Join-Path (Get-Location) 'artifacts\landscape-rust-target'
$env:CARGO_PROFILE_TEST_DEBUG = '0'
$env:CARGO_PROFILE_TEST_INCREMENTAL = 'false'
$env:CARGO_INCREMENTAL = '0'
cargo test --manifest-path rust/Cargo.toml --workspace --locked -j 1

# 还原临时测试变量，Android 使用默认生产 target 目录。
Remove-Item Env:CARGO_TARGET_DIR, Env:CARGO_PROFILE_TEST_DEBUG, Env:CARGO_PROFILE_TEST_INCREMENTAL, Env:CARGO_INCREMENTAL -ErrorAction SilentlyContinue
$env:CARGO_BUILD_JOBS = '1'
scripts/build-arm64-v8a.bat debug
```

- 为避免共享构建目录随后覆盖，APK 已另存 `artifacts/adaptive-workspace/app-arm64-v8a-p2-debug.apk`（73,959,878 bytes）；SHA-256 为 `059c282a03f10c0138c102a5c5343f8abef38e20cbd670c35d7ccfe82578dc8d`，校验元数据见 `p2-apk.json`。此为本机调试包，非发行产物或设备运行证明。依赖锁文件保持原样，仍有既有 `package_info_plus` KGP 迁移提示。
- Rust 在线忽略项仍为 `music_input::tests::live_qq_large_import_uses_plugin_only` 与 `qq_live_lyrics_decode_and_parse`，没有计入通过数量。以上主机结果均不等同 Apple 编译/模拟器/真机；姿态、系统键盘、返回手势、读屏和性能，以及既有 iOS parity/免费账户签名续签继续待验收。

### 上轮集成验证（`6155465`）

- 环境：Windows / PowerShell，Flutter **3.47.2**、Dart **3.13.2**、Rust/Cargo **1.93.1**、Android NDK **29.0.14206865**。执行时横屏功能最新提交为 `2b9f705`；测试及 APK 构建使用当前共享工作区，包含独立进行中的主题壁纸变更，不代表仅检出横屏提交的洁净产物。壁纸源码与本轮提交隔离。
- 下列日志及视觉 PNG 均留在忽略的 `artifacts/` 中，构建输出、缓存和设备诊断不随源码提交。早先全量失败记录保留为 `landscape-full-tests.log`，修复 `ce86399` 后另存最终回归日志，保留失败与成功的区分。

| 检查 | 结果 | 本地证据（`artifacts/`） |
| --- | --- | --- |
| Windows host `baka-ffi` 构建 | 通过，供真实 FFI Widget 测试使用 | `landscape-final-native-build.log` |
| 全项目 `flutter analyze --no-pub` | **零问题**，23.7 秒 | `landscape-final-analyze.log` |
| 全量 Flutter 测试 | **507 项全部通过**，2 分 14 秒 | `landscape-final-tests.log` |
| iOS 工程静态脚本 | **5 项通过**，仅结构/脚本校验，非 Apple 编译 | `landscape-final-ios-shell-tests.log` |
| Rust workspace 测试 | **165 项通过、2 项既有在线服务测试保持 ignored**；默认配置两次编译因 LLVM 内存不足 / OS 1455 终止，独立目录低内存复核成功（编译 5 分 59 秒、退出码 0），测试范围保持 | `landscape-final-rust-tests.log`、`landscape-final-rust-tests-retry.log`、`landscape-final-rust-tests-low-memory.log`、`landscape-final-rust-summary.json` |
| Android ARM64 debug 包 | **构建成功**，Rust release 3 分 04 秒、Gradle 70.6 秒，退出码 0；包内 FFI 为 AArch64 | `landscape-final-android-build.log`、`landscape-final-apk.json` |
| MV Flutter 主机视觉复核 | **3 项 fixture 通过，3 张截图已检查**；真实字体、占位视频背景 | `landscape-ui-review/` |

```powershell
$env:PATH = (Join-Path (Get-Location) 'rust\target\debug') + ';' + $env:PATH
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked -j 1
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 --reporter expanded
python -m unittest discover -s scripts -p test_ios_shell.py -v
$env:CARGO_BUILD_JOBS = '1'
scripts/build-arm64-v8a.bat debug
# 默认配置重试仍受主机虚拟内存限制，另开低内存测试构建。
cargo test --manifest-path rust/Cargo.toml --workspace --locked -j 1
$env:CARGO_TARGET_DIR = Join-Path (Get-Location) 'artifacts\landscape-rust-target'
$env:CARGO_PROFILE_TEST_DEBUG = '0'
$env:CARGO_PROFILE_TEST_INCREMENTAL = 'false'
$env:CARGO_INCREMENTAL = '0'
cargo test --manifest-path rust/Cargo.toml --workspace --locked -j 1
```

- APK 输出：`build/app/outputs/flutter-apk/app-arm64-v8a-debug.apk`。验证时 ZIP 仅有 `arm64-v8a` 原生库，`libbaka_ffi.so` 的 ELF 头为 64 位小端 AArch64；校验快照在 `landscape-final-apk.json`。共享输出可能被其他构建更新，该文件是本机调试集成包，不作为正式发行或设备运行证明。当前构建有 `package_info_plus` 的 Kotlin Gradle Plugin 迁移提示，未阻断构建；后续依赖兼容升级另行处理。
- 低内存变量仅用于本次临时 PowerShell 测试进程：测试调试信息和增量构建关闭，目录独立；生产 Cargo profile、features 和测试断言保持原样。默认配置的两次失败都发生在测试编译阶段，保留原日志，分别记录 LLVM allocation failure 与 Windows OS 1455，避免误报为测试断言失败或通过。
- Rust 现有忽略项为 `music_input::tests::live_qq_large_import_uses_plugin_only` 和 `qq_live_lyrics_decode_and_parse`，均为在线 QQ provider smoke test；本次没有启用 `--ignored`，不将其计入 165 项已通过用例。
- 以上均为主机自动化/构建证据。真实 Android/iOS 键盘、物理旋转、MV 方向恢复、视频解码与播放互斥、读屏和帧时间仍按设备矩阵验收；Apple 构建/签名/续签保持独立待办，`native-lyric-renderer` 仍是非默认归档功能。

### 设计预览与后续

- 已完成源码审计、方案及离线交互预览；覆盖 A/B/C 导航比较、窗口预设/旋转、搜索/滚动、键盘占位、播放/队列、设置 section 卡片。
- Chrome **152.0.7977.83**：36 项浏览器检查通过，控制台与资源加载无错误；验证命令和边界见 [预览说明](design/landscape/DESIGN_CONTEXT.md)。HTML 检查不替代 Flutter 或设备结果。
- 下一步：**设备专项验收**，包括 MV 系统方向恢复、真实视频/媒体互斥、系统键盘、读屏及性能。折叠连续区、音乐库 master-detail 和宽窗尾侧队列已按 P2-A/B/C 实施并通过主机专项；设备与平台验收继续单独跟踪，尚未把所有设计项标为交付完成。
- 本轮未执行 Android/iOS 真机、Apple 编译、签名或续签测试；不把共用 UI 主机测试标成 iOS 完成。
