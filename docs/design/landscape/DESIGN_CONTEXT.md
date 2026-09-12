# 横屏交互预览：设计依据与使用说明

打开 [index.html](index.html)；直接双击即可离线运行，也可在仓库根目录运行 `python -m http.server 8765 --bind 127.0.0.1` 后访问 `http://127.0.0.1:8765/docs/design/landscape/`。不访问音乐服务、不读取用户歌单、不执行下载或播放。

## 范围

这是 [横屏方案](../../LANDSCAPE_DESIGN.md) 的布局/交互模型，**不是 Flutter 实装或设备验证**。所有搜索结果、歌词、设置变化和播放状态都是明确标记的演示数据；搜索只筛选/生成本地排版样本，声音不会播放。预览 JS 仅用于设计交互，不进入 App。

三个方向：A 保留底栏（比较项）、B 80 dp 紧凑侧栏（手机横屏推荐）、C 240 dp 展开侧栏（宽窗）。点击方案会切换到适宜的演示窗口；随后选窗口预设可检查自适应降级。极小浏览器中预览窗口按实际可用宽度排版，不按截图缩小字体，顶部标注实际尺寸。

可操作：四个导航入口；输入搜索/清除/筛选；纵向结果滚动；点选演示曲目；播放/暂停状态、队列、全屏播放器；设置卡片；手机/平板窗口、旋转、示意键盘、示意安全区、深色、大字号。控件“键盘”只是占位模拟，不等同系统 IME；安全区数值为模型输入，不冒充特定手机测量值。

## 冻结的视觉依据

| 项目 | 来源 | 采用方式 |
| --- | --- | --- |
| Logo | `assets/branding/logo.png` | 复制同一资源到本预览目录的 `logo.png`，不重绘品牌标志 |
| 组件 | `pubspec.yaml` 的 flutter_miuix 固定 SHA `964c180e3b4687820986a53ff2d8b7bc9cf7a395` | 沿用共享卡片/圆角/语义配色及导航尺寸，不引入第二套 UI 库 |
| 浅色 | 依赖 `miuix_colors.dart` | primary `#3482FF`、surface `#F7F7F7`、surfaceContainer `#FFFFFF`、onSurface `#000000`、divider `#E0E0E0` |
| 深色 | 同上 | primary `#277AF7`、surface `#000000`、surfaceContainer `#242424`、onSurface `#F2F2F2`、divider `#393939` |
| 字体 | `lib/ui/app.dart` 未指定/打包 MiSans | 使用平台系统字体；不宣称预览包含 MiSans。HTML 字形/行高与 Flutter 最终渲染存在差异 |
| 字号 | 现有页面 12–18 dp 与 Miuix 标题体系 | 小标注 12、辅助 13、正文/输入 15–16、section 18、紧凑标题 20；大字号整体 1.3× 模拟 |
| 间距 | `app_shell.dart`、`glass_dock.dart`、`baka_card.dart` | 4/8/12/16/24 节奏；内容卡片 22 dp 圆角近似、播放胶囊 28/32 dp；HTML 不宣称复刻 Flutter squircle 算法 |
| 玻璃 | 现有 `GlassDockSurface` | 仅局部低强度 blur；正文清晰；降低动态效果时去掉额外动画 |
| 封面/UI 截图 | 本轮未提供横屏设备截图或曲目封面资产 | 明确使用“封面占位”，不以生成图片冒充实际 App 截图或专辑资产 |

视觉系统：灰白两层底色、蓝色只强调当前导航/主要操作、整卡 section 标题、不加彩色侧边条。设计说明属于预览外围，不侵入 App 页面。曲目/播放模型仅支撑用户要求的交互验证，没有真实业务推荐或统计。

## 验证账本

- 浏览器：Chrome **152.0.7977.83**，36 项检查通过；覆盖三种导航、输入/搜索/滚动/旋转、示意 IME/安全区、设置卡片、队列/播放器、关闭弹层、深色/大字、窄浏览器和表单草稿保留。控制台、资源加载无错误，初始截图已人工检查。
- 复验：`python docs/design/landscape/verify_preview.py --browser-executable 'C:\Program Files\Google\Chrome\Application\chrome.exe'`。依赖仅安装在忽略目录 `artifacts/landscape-preview-tools`；JSON 结果及截图在 `artifacts/landscape-preview`，不随源码提交。
- Flutter 已落地的 P0 及主机测试结果见总方案第 12 节；HTML 演示不代表每个页面的 Flutter 实现均完成。
- Android/iOS 真机、系统键盘、系统分享：本轮未执行；预览不调用 Rust/Flutter。

## 实装差异

1. CSS overflow 用于表达主滚动边界；实装需使用 Flutter sliver、现有 controller/locator 和请求 generation。
2. HTML 大字号只是对比入口；实装必须使用 `TextScaler` 与无障碍读屏测试。
3. 队列拖排、真实播放、网络分页、下载、歌词逐字时间及平台返回手势不在这个模型执行。
4. 平板 master-detail 是后续实现阶段；预览的宽屏效果不是该能力已完成的承诺。
