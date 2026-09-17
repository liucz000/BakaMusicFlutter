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
| 定时器 / 异步初始化 | 待补齐 | 原 clearTimeout 空实现、缺少 interval；原 loader 等待全部任务清空，常驻任务可能卡住初始化 |
| 全局对象 | 待补齐 | self/global、URL、AbortController 等与 PC 有差异 |
| 曲目适配 | 已有移植，待增加差分验证 | 五平台字段、Kugou hash、元数据、音质描述；继续保持 Rust 业务计算与 JS 插件协议胶水分层 |
| 更新生命周期 | 待实现 | 当前 updateAlert 仅写日志；PC 去重、排队、同名校验、自动下载安装替换尚未完整接线 |
| 媒体探测 / 重试 | 待评估接入 | PC Range 探测 200/206、同档最多两次探测重试；当前移动端保留单档 3 秒及总 30 秒预算 |
| 代理环境 | 待实现显式对齐 | 当前 reqwest 环境与 PC 每次 invoke 注入 proxyUrl 有差异 |
| 激活 | 有意保留移动端规则 | 新导入默认关闭；开启互斥；删除当前后回到普通插件；更新不改变原开关与排序 |
| 音质菜单 | 保留当前移动端行为，待单独决策 | 当前菜单以歌曲已声明音质为依据；PC 列出 LX 全部能力。旧 `PLUGIN_ROUTING_PARITY.md` 的菜单描述已过时 |
| showConfigView | 保留兼容扩展 | 接受注册/发送但没有配置视图 UI；当前 PC 基线也未提供此事件 UI |
| Android / 真机 | 待验证 | 主机协议测试不代表已安装设备或实际在线音源的播放结果 |

## 验证记录

### HTTP 对齐（本提交）

- `cargo test -p baka-plugin-host --test lx_http`：5 项离线集成测试通过。
- `cargo test -p baka-plugin-host --lib --test lx_compat --test axios_compat`：41 项通过，1 项本地外部脚本探针按原定义跳过。
- 新路径没有改变普通 MusicFree axios 的调用语义。
- 本地 fixture 不包含第三方脚本、密钥或真实服务 URL。

后续优先补齐可取消定时器和以 `inited` 为边界的 LX loader，再补全环境 / 差分测试。
