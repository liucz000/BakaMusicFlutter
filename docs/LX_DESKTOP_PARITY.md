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
| 媒体探测 / 重试 | 待评估接入 | PC Range 探测 200/206、同档最多两次探测重试；当前移动端保留单档 3 秒及总 30 秒预算 |
| 代理环境 | 待实现显式对齐 | 当前 reqwest 环境与 PC 每次 invoke 注入 proxyUrl 有差异 |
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

### 导入 UI 的原生等待回归（本提交）

- 页面测试按真实时间等待原生 10 秒初始化超时，而不是用 fake widget time 假定失败立即返回；成功导入等待目录出现，不依赖固定 120 ms。
- 初次 Flutter 回归暴露旧等待假设（18 项通过 / 2 项失败）；调整后以下 20 项全部通过：
  `flutter test --no-pub --concurrency=2 test/lx_plugin_activation_test.dart test/lx_plugin_routing_test.dart test/lx_plugin_persistence_test.dart test/lazy_plugin_bridge_test.dart test/plugins_page_test.dart test/local_plugin_import_test.dart`。
- `flutter analyze --no-pub test/plugins_page_test.dart`：通过。

后续补全环境与差分测试，再推进更新生命周期 / 后台驱动。

### Web 全局对象与 PC 差分（760332d）

- 收尾上轮遗留实现：URL 算法留在 Rust，JS 仅承载 API 对象；媒体 URL 使用相同解析器规范化并检查协议、主机及长度。
- Node / 本地 PC adapter 生成的 14 组 fixture 覆盖 URL、查询参数、取消事件、五平台曲目转换、音质降级和脚本元数据。
- node scripts/gen-lx-runtime-parity.cjs --check：14 组一致。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --lib --test lx_desktop_parity --test lx_lifecycle --test lx_http --test lx_compat --test axios_compat --test buffer_compat --test concurrent_entries：58 项通过，1 项外部脚本探针跳过。
- 未执行设备验证；自动更新、后台持续驱动、代理与媒体探测仍待推进。

### 音源声明容错（本提交）

- qualitys 仅在为数组时优先，否则回退 qualities；空数组仍优先，重复 / 非字符串 / 未支持音质过滤，畸形邻接音源跳过而不是中断整个导入。
- 校验 sources 和各音源的对象形态，过滤显式非 music 类型。为兼容既有移动端脚本，仍接受省略 type；此处是相对 PC 严格类型检查的有意扩展。
- 新增 2 项回归，覆盖上述分支及 8 种无效声明。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lx_compat --test lx_desktop_parity --test lx_lifecycle --test lx_http：16 项通过，1 项外部脚本探针跳过。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib lx：8 项通过。
- 本轮未运行 Flutter 或真机测试；剩余待办仍以矩阵为准。

### LX 后台驱动（本提交）

- Rust host 提供弱运行时后台 driver，FFI 对成功加载的 LX 启动；重新启动取消旧 driver，释放 host 时停止。惰性插件仍在首次使用时启动，不为读取目录执行脚本。
- 后台和前台复用唤醒分发；空闲唤醒刷新 5 秒同步执行预算，不延长在途前台预算。
- cargo test --manifest-path rust/Cargo.toml -p baka-plugin-host --test lx_background --test concurrent_entries --test lx_lifecycle：9 项通过。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib lx：8 项通过。
- 此处后台指 App 进程内无插件调用期间，非 Android/iOS OS 后台保活证明。

### 自动更新生命周期（本提交）

- updateAlert 不再输出完整对象：只保留限定长度的 log/updateUrl，按 PC 每个 host 首次事件去重；初始化阶段可排队。
- App 启动后每 5 秒由独立 isolate 检查已运行的 LX；Rust 处理 HTTP(S)、5 次重定向、15 秒下载上限、5 MB 流式限制、UTF-8、初始化与同名校验。
- 同源码不替换；native 注册表代际检查 + Dart snapshot 检查防止慢下载恢复已删除或替换的插件；最终导入再次校验名字。保持 ID、排序、开关和变量，通过已有持久化事务失败回滚。错误在插件页显示。
- 有意保留惰性加载：未执行过的持久化脚本、禁用插件不为自动更新被额外唤醒；手动在线更新仍可使用。
- Flutter 4 文件回归 10 项通过（lx_plugin_updates / activation / persistence / plugins_page）；新增本地 HTTP 场景覆盖成功、去重、同源码、错名、503、超大文件、删除竞态。
- Rust host lx_compat + lx_background：8 项通过，1 项外部探针跳过；FFI lx：9 项通过；相关 Dart analyze 无问题。
- 尚无设备 / 在线第三方音源验证。
