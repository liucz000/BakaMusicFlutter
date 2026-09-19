# LX 插件 PC 对齐进度

## 基线（2026-09-18）

只读对比 `D:\Github\Music\BakaMusic`，当前 HEAD `1a3823b`：

- `src/shared/plugin-manager/utility/lx-plugin-host.ts`：事件、HTTP、运行环境、初始化、媒体探测。
- `src/shared/plugin-manager/main/lx-plugin-manager.ts`：安装、更新、激活、播放重试。
- `src/shared/plugin-manager/lx-adapter.ts` 与 `scripts/lx-plugin.test.cjs`：曲目信息、音质和平台映射。

本页区分已实现、主机已验证、待实现和设备待验证；不是完整 PC 等价声明。

## 对齐矩阵

| 范围 | 当前状态 | 差异 / 工作 |
| --- | --- | --- |
| LX HTTP 响应 | 已实现，主机已验证（本提交） | 非 2xx 交付正常响应；`statusCode/statusMessage/headers/bytes/raw/body`；JSON 标量、文本、无效 JSON、二进制 |
| LX HTTP 请求 | 已实现，主机已验证（本提交） | 独立 Rust reqwest 路径；PC 默认 UA、方法和头校验、15 秒默认 / 60 秒上限、5 次重定向、16 MB 响应限制；body/form/formData 优先级和字符串转换 |
| HTTP 取消 | 已实现，主机已验证（本提交） | 立即取消与在途取消均中止 native future，回调一次 `ERR_CANCELED`；本地服务器验证连接释放 |
| 定时器 / 异步初始化 | API 与加载边界已实现，主机已验证 | Rust 可取消等待；独立句柄、传参、interval 自取消；LX loader 等待 inited，5 秒同步执行 / 10 秒初始化上限，不等待全部后台任务 |
| 后台任务持续调度 | 已实现，主机已验证 | LX 成功加载后由 FFI 长生命周期 executor 驱动；共享唤醒、防止并发调用丢失；宿主释放时取消。移动 OS 挂起进程期间不保证运行 |
| 全局对象 | 常用 API 已实现，主机已验证 | Rust URL 解析 / 编码，URLSearchParams 双向同步，AbortController / AbortSignal 基础事件及 timeout；不是完整浏览器 API 实现 |
| 曲目适配 | 已有移植，基础差分已验证 | 五平台字段、Kugou hash、元数据、音质描述；继续保持 Rust 业务计算与 JS 插件协议胶水分层 |
| 更新生命周期 | 已接通，主机已验证 | 运行中 LX 的 updateAlert 一次性队列、原地址回退、Rust 限额下载 / 同名校验、持久化替换和错误展示；未唤醒的惰性 / 禁用插件不为检查更新执行脚本 |
| 媒体探测 / 重试 | 已实现，可选开启，主机已验证 | Range 200/206；仅 HTTP 状态失败重新取源，同档最多两次；移动端默认关闭，解析器仍保留单档 3 秒 / 总 30 秒预算 |
| 代理环境 | 已实现，主机已验证 | 插件页 LX 网络设置显式 HTTP(S) 代理；Rust 实时共享配置覆盖初始化、回调 HTTP、自动更新和媒体探测；留空沿用 reqwest 环境，普通插件不变 |
| 激活 | 有意保留移动端规则 | 新导入默认关闭；开启互斥；删除当前后回到普通插件；更新不改变原开关与排序 |
| 音质菜单 | 保留当前移动端行为，待单独决策 | 当前菜单以歌曲已声明音质为依据；PC 列出 LX 全部能力。旧 `PLUGIN_ROUTING_PARITY.md` 的菜单描述已过时 |
| showConfigView | 保留兼容扩展 | 接受注册/发送但没有配置视图 UI；当前 PC 基线也未提供此事件 UI |
| Android / 真机 | 待验证 | 主机协议测试不代表已安装设备或实际在线音源的播放结果 |

## 验证记录

### HTTP 对齐（836395d）

- `cargo test -p baka-plugin-host --test lx_http`：5 项离线集成测试通过。
- `cargo test -p baka-plugin-host --lib --test lx_compat --test axios_compat`：41 项通过，1 项本地外部脚本探针按原定义跳过。
- 新路径没有改变普通 MusicFree axios 的调用语义。
- 本地 fixture 不包含第三方脚本、密钥或真实服务 URL。

### 定时器与初始化（4cc0e44）

- FFI 普通 / 自动检测 / 惰性恢复的 LX 加载统一使用 `PluginHost::load_lx_script`。
- `cargo test -p baka-plugin-host --lib --test lx_lifecycle`：38 项单元测试、4 项生命周期测试通过。
- `cargo test -p baka-ffi --lib lx`：8 项通过。
- 回归：异步 inited、常驻 interval 和 120 秒 timeout 不阻塞初始化、缺少 inited 的超时、缺失 handler、原始异常、回调 this、homepage、句柄隔离及参数传递。
- 主机验证没有证明 App 后台持续调度或设备播放；这些仍是独立待办。

### 导入 UI 的原生等待回归（3a81160）

- 页面测试按真实时间等待原生 10 秒初始化超时，而不是用 fake widget time 假定失败立即返回；成功导入等待目录出现，不依赖固定 120 ms。
- 初次 Flutter 回归暴露旧等待假设（18 项通过 / 2 项失败）；调整后以下 20 项全部通过：
  `flutter test --no-pub --concurrency=2 test/lx_plugin_activation_test.dart test/lx_plugin_routing_test.dart test/lx_plugin_persistence_test.dart test/lazy_plugin_bridge_test.dart test/plugins_page_test.dart test/local_plugin_import_test.dart`。
- `flutter analyze --no-pub test/plugins_page_test.dart`：通过。

主要运行时链路已接通；仍需扩大第三方脚本兼容样本并完成设备 / 在线播放验证，有意保留的移动端策略见矩阵。

### Web 全局对象与 PC 差分（760332d）

- 收尾上轮遗留实现：URL 算法留在 Rust，JS 仅承载 API 对象；媒体 URL 使用相同解析器规范化并检查协议、主机及长度。
- Node / 本地 PC adapter 生成的 14 组 fixture 覆盖 URL、查询参数、取消事件、五平台曲目转换、音质降级和脚本元数据。
- node scripts/gen-lx-runtime-parity.cjs --check：14 组一致。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib --test lx_desktop_parity --test lx_lifecycle --test lx_http --test lx_compat --test axios_compat --test buffer_compat --test concurrent_entries：58 项通过，1 项外部脚本探针跳过。
- 未执行设备验证；自动更新、后台持续驱动、代理与媒体探测仍待推进。

### 音源声明容错（fc98824）

- qualitys 仅在为数组时优先，否则回退 qualities；空数组仍优先，重复 / 非字符串 / 未支持音质过滤，畸形邻接音源跳过而不是中断整个导入。
- 校验 sources 和各音源的对象形态，过滤显式非 music 类型。为兼容既有移动端脚本，仍接受省略 type；此处是相对 PC 严格类型检查的有意扩展。
- 新增 2 项回归，覆盖上述分支及 8 种无效声明。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lx_compat --test lx_desktop_parity --test lx_lifecycle --test lx_http：16 项通过，1 项外部脚本探针跳过。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib lx：8 项通过。
- 本轮未运行 Flutter 或真机测试；剩余待办仍以矩阵为准。

### LX 后台驱动（922c25b）

- Rust host 提供弱运行时后台 driver，FFI 对成功加载的 LX 启动；重新启动取消旧 driver，释放 host 时停止。惰性插件仍在首次使用时启动，不为读取目录执行脚本。
- 后台和前台复用唤醒分发；空闲唤醒刷新 5 秒同步执行预算，不延长在途前台预算。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lx_background --test concurrent_entries --test lx_lifecycle：9 项通过。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib lx：8 项通过。
- 此处后台指 App 进程内无插件调用期间，非 Android/iOS OS 后台保活证明。

### 自动更新生命周期（50abb86）

- updateAlert 不再输出完整对象：只保留限定长度的 log/updateUrl，按 PC 每个 host 首次事件去重；初始化阶段可排队。
- App 启动后每 5 秒由独立 isolate 检查已运行的 LX；Rust 处理 HTTP(S)、5 次重定向、15 秒下载上限、5 MB 流式限制、UTF-8、初始化与同名校验。
- 同源码不替换；native 注册表代际检查 + Dart snapshot 检查防止慢下载恢复已删除或替换的插件；最终导入再次校验名字。保持 ID、排序、开关和变量，通过已有持久化事务失败回滚。错误在插件页显示。
- 有意保留惰性加载：未执行过的持久化脚本、禁用插件不为自动更新被额外唤醒；手动在线更新仍可使用。
- Flutter 4 文件回归 10 项通过（lx_plugin_updates / activation / persistence / plugins_page）；新增本地 HTTP 场景覆盖成功、去重、同源码、错名、503、超大文件、删除竞态。
- Rust host lx_compat + lx_background：8 项通过，1 项外部探针跳过；FFI lx：9 项通过；相关 Dart analyze 无问题。
- 尚无设备 / 在线第三方音源验证。

### LX 网络环境与可选媒体探测（8adb4d4）

- 代理由 engine 独立持有，所有已加载 / 惰性 LX 共享；变更废弃旧 client 缓存，已发出的请求仍保留其原 client；失效播放缓存，不重启插件。
- Rust 统一处理代理校验和 HTTP(S) 重定向，自动更新下载及候选脚本初始化也使用同一网络环境。Flutter 只负责设置展示和偏好事务；启动时在恢复脚本前注入配置。
- 新增插件页网络设置对话框，两项设置都放在卡片内；简中 / 繁中 / 英文均覆盖。网络偏好使用 lx.network.v1，写入失败回滚 native 配置。
- 媒体探测为可选能力，默认关闭以保留现有移动端行为。开启后 Range: bytes=0-1，仅接收 200/206，立即丢弃响应体；HTTP 状态失败重新调用插件取新 URL，最多两次；传输失败不重复。播放解析器外层 3 秒 / 30 秒预算继续生效。
- 本地 Rust lx_network 4 项通过：已运行宿主热切换代理、状态失败后新 URL、尝试次数及连接错误、200 大文件响应仅取头并释放 socket。最后一项首次测试在 current-thread runtime 上阻塞 join，修正为 spawn_blocking 后验证通过。
- Host 扩展回归 67 项通过（当时网络测试 3 项；随后新增第 4 项并通过）；FFI 全部 131 项通过 / 1 项既有测试跳过。
- Flutter LX/插件 8 文件 24 项通过；本地化 13 项通过；相关 analyze 无问题；Node 14 组差分 fixture 校验一致。
- adb devices 当前无连接设备，设备验证保持待办。Android arm64-v8a / x86_64 release 原生库编译通过（NDK 29.0.14206865），debug APK 打包通过；这不是设备运行证明。

### 手动更新身份保护与更新失败回滚（本提交）

- 手动在线更新 / 同地址重新导入 LX 也传入 expectedLxName，由 Rust 在发布注册表前校验，避免远端变成另一音源后静默覆盖。
- 更新集成测试补充：手动错名保持原记录；仅 log 的 updateAlert 回退原来源 URL；自动更新持久化失败时恢复版本、开关、native 注册表及偏好缓存。
- flutter test --no-pub --concurrency=1 test/lx_plugin_updates_test.dart test/lx_plugin_activation_test.dart test/lx_plugin_persistence_test.dart：3 项通过；对应 analyze 无问题。
- 同时运行构建时激活测试曾触及 30 秒超时；单独重跑及上述串行三文件重跑均通过，未以延长默认超时掩盖问题。

### 全量审计（2026-09-18）

- flutter test --no-pub --concurrency=2：902 项通过，8 项失败；本轮 LX 相关测试通过，全量尚非绿色。
- 失败清单：flowing_background_test 的外部封面 HTTPS 握手；library_workspace_test 的英文大字导航查找与 MV 页面缺 DownloadService 初始化；player_landscape_test 的 3 个横屏控制可达性及旋转用例；search_landscape_test 的折叠导航查找。
- 将后三个文件串行复跑：12 项通过 / 7 项失败，复现上述界面 / 测试初始化问题；这些位于本轮 LX 修改路径之外，尚未修复，不将其归为已解决或全量通过。
- 日志在忽略目录 artifacts/lx-parity/；APK 与 jniLibs 属于本地构建产物，未加入 Git。
- 仍待设备验证：后台网络回调 / 更新替换 / 真实五平台及音质播放、代理环境、移动 OS 挂起恢复；adb 当前无连接设备。

### LX 网络面板与批量工具栏（当前实现）

- 网络设置采用 Miuix 弹层、输入框、开关和按钮，两项设置统一收在 BakaCard；补充独立页面的 Miuix popup host。
- 文案使用“代理地址”“媒体地址探测”；探测说明保留 HTTP 200/206 与同音质重取行为，同时明确可能增加少量等待，校验错误转为用户提示并补齐英文 / 繁中。
- 工具栏顺序调整为 LX 网络设置、批量管理、添加。全选固定短文案并使用与页面一致的 Miuix 圆形三态选择控件，卡片选择控件同步统一；计数单独一行，窄屏固定两列两排，宽屏一排，避免切换全选后布局跳动。
- 本次调整验证：`lx_network_settings_test.dart`、`plugin_batch_page_test.dart`、`localization_test.dart` 共 19 项通过；`flutter analyze --no-pub` 无错误或警告，仅报告 third_party/just_audio 的 7 项既有 info。
- 测试覆盖 320 / 900 宽批量操作几何稳定、网络面板横竖屏旋转保留编辑、取消后重开恢复已保存值。无真机视觉证明。
- 另行探索曾发现：320×568 旋转后模拟 150px 键盘并收起时，共享 Miuix 弹层短暂出现 23px RenderFlex 溢出；已在后续提交中修复并补入逐帧回归。

### Miuix 弹层键盘动画约束（本提交）

- 共享 `AdaptiveOverlayDialog` 的可滚动内容加入 Flex 约束，使弹层在 Miuix 外层键盘避让动画与内部可见高度更新不同步时，仍以父级当帧可用空间为上限。
- LX 网络面板回归覆盖 320×568 与 800×480、横竖屏切换，以及键盘高度 150→0→180→75→0 的每个初始帧和 16ms 动画中间帧；编辑内容在变化期间保持。
- `settings_keyboard_layout_test.dart` 与 LX、批量、本地化、三项导航回归共 46 项通过；相关 analyze 无问题。无真机视觉证明。
