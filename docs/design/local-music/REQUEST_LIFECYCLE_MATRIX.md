# P0 生产请求与生命周期清单

冻结核对日期：2026-10-04。范围为现有 Android 托管入口中的生产路径，依据 DESIGN.md 模式隔离验收和 PRODUCT_DELIVERY_PLAN.md 工作包3。该清单记录已知路径、证据和缺口，不是全应用已通过证明，也不新增功能承诺。新增网络入口必须归入已有类别并说明实际边界。

默认 main.dart 的 BAKA_LOCAL_STARTUP 仍为 false；下表托管策略只在启用本地入口、WorkspaceApplication绑定后成立。旧入口不能凭下表称为默认离线启动。已有源码与主机证据；本地路径另有 Android 10/15 模拟器增量，见 ANDROID_RUNTIME_REVIEW.md。未记录的设备条件仍待验证，模拟器不填成真机证明。

| 用户/生产路径 | 实际准入与停止路径 | 当前证据 | 尚缺的验收 |
|---|---|---|---|
| 冷启动、记忆在线与回退 | main → WorkspaceService localBootstrap → WorkspaceApplication → activateStartup；本地不loadScriptSources、不openDownloads、不startLxUpdates | workspace_local_bootstrap、application_bootstrap、startup_fallback、startup_tasks测试 | Android15 opt-in已验证解锁/CE准备后的空数据首次进入、坏外观/混播偏好恢复、关于确认默认在线、设置记忆启动及音乐库找回旧队列；历史启动图停留唯一原因未定，默认发行矩阵仍待验 |
| 在线搜索、推荐、专辑/歌单/评论页面 | RustBridge.callEntry捕获Plugin许可 → plugin_call →原始epoch；WorkspacePluginBinding停止/惰性重建 | workspace_page_requests、discovery_pages、collection_pages、plugin_calls | 真实保留页面树切换和请求观测 |
| 插件导入/订阅/备份插件拉取 | __pluginSourceFetch捕获原Plugin许可，原生正文撤销、相对订阅子项不重取许可；注册沿用原许可 | workspace_plugin_source、plugin_transport、plugin_binding | Android取消/恢复操作及用户提示 |
| LX轮询/更新 | workspaceLxUpdatesStep按Update许可启动，原生__lxUpdates绑定原许可，stopLxUpdates停止调度 | workspace_lx_updates、online_steps | 整机后台与重入 |
| 在线歌单刷新并写库 | WorkspaceLibraryBinding捕获CloudLibrary；__playlistSyncBegin/Commit共享原cloud/plugin上下文，原生事务提交闸门 | workspace_playlist_sync、Rust playlist_sync测试 | 真机刷新中切换/重启 |
| WebDAV上传与恢复传输 | 设置点击先捕获CloudLibrary再等配置/数据库；__webdav共享引擎策略，MKCOL/PUT/GET各自派发检查原根；撤销取消正文，旧结果拒绝返回 | workspace_webdav真实FFI+HTTP；Rust WebDAV协议测试 | 远端服务器/设备；传输完成之后的备份导入事务见下一行 |
| 备份内容落库与插件恢复 | 设置点击捕获原cloud/plugin；importCloudBackup→__cloudBackupCommit单事务与最终许可闸门；插件拉取/版本登记不重取epoch；本地JSON沿原离线流程 | Rust cloud_backup、workspace_cloud_backup真实FFI/SQLite/HTTP、backup_v3/plugin_source/playlist_sync回归 | 数据库提交缺口已修复；合法提交后的网络插件注册不属于整体原子事务，设备取消/恢复及完整设置流程待验 |
| 点歌/预取/正在播放保留 | Rust播放owner和Stream许可 → 媒体代理；只保留原生确认已安装歌曲，切页不采用另一草稿 | workspace_current_stream、player_lifecycle、playback_binding、Rust playback测试 | Android实际出声、耳机/通知/锁屏、中断、跨侧连续播放 |
| 在线歌词与蓝牙歌词 | getLyric按原Plugin许可缓存/返回；本地歌词走本地加载器；启动恢复后共用BluetoothLyricService | plugin_calls、bluetooth_lyric_startup、bluetooth_lyrics | Lyrics能力与实际Plugin路由的语义对照；设备蓝牙/显示 |
| UI封面、调色与系统媒体封面 | ArtworkWorkspaceBinding → __artworkFetch；缓存按scope；MediaArtworkPublisher托管时不给OS远端URL | workspace_artwork_transport、media_artwork_publisher | 设备请求观测，失效/切换后缓存呈现 |
| 下载源地址及加密探测 | __downloadSource一次性上下文继承原下载根；停止取消；恢复重新解析 | workspace_download_source、Rust download_source、proxy workspace_streaming | 设备取消/恢复，不等于后处理完成 |
| 音频/MV正文、重定向/HLS与文件发布 | __audioDownload/__mvDownload共享原任务根，释放终止，原生断点/完整性/无覆盖发布 | workspace_audio_task_chain、mv_task_chain、audio_download、mv_download | 设备空间不足、重启/断点恢复；继续下载选择尚未交付 |
| 下载封面/歌词后处理 | 托管歌词disposable插件上下文及封面Rust HTTP沿原taskLease；取消释放原根，侧车/标签最终替换在root.publish策略锁内；历史非托管路径兼容 | download_source_tests、download_postprocess原生测试、workspace_download_postprocess/lyrics、download_tags_ffi及原下载回归 | 主机已验证任务取消/重试、跨源凭据去除、大小/类型限制及单文件原子提交；Android设备取消/恢复请求观测待验；继续下载选择尚未交付 |
| 本地扫描/播放/侧车歌词/封面 | AndroidLocalMusicRuntime按需打开，Rust索引与解析；目录枚举后逐首补标签；来源失联报状态，不复制音乐 | local_library_service及本地浏览/解析测试；Android10模拟器原WAV标题搜索/播放和断网冷启动增量见ANDROID_RUNTIME_REVIEW.md | SAF树递归、元数据、基础侧车、OS读授权检查与取消/选错/同树恢复已实现并有Android15单提供者证据；多提供者/外置卷/断网请求观测、完整歌词视觉及真机后台仍待验 |
| 外部入口、系统媒体按钮与分享 | Android content/audio VIEW接原授权FD/Rust索引与共享确认/播放器；ACTION_OPEN_DOCUMENT恢复同原件。iOS复制inbox独立；TrackShareService沿原桥接 | Android原件平台/界面回归、Rust原文档回归；模拟器原件确认/加入/共享装载和进程保持再次入口 | Android15模拟器同Activity暖入口、真实ExternalStorageDocumentsProvider持久授权/进程重启及原件重选恢复已验；SAF树授权撤销/同树恢复已有独立单提供者证据；单文档完整撤销/OS重启、其他提供者待验；SEND/file://未声明；媒体按钮设备矩阵及分享支持范围继续待验 |

## 执行边界

先补阻断上述P0验收的现有路径，然后进入默认入口迁移和真实听歌流程验证。不要把每个待验收项自动扩展成新功能，也不要删除设计承诺来制造完成。通用SAF、外部入口和继续下载的支持决定需在同一设计/发布范围中明确；设备不可用时保持待验证。

Halcyon仍只做源码对照，没有运行/截图/设备证明。本清单的工程术语不进入听歌页面。P0仍未完成，P1未启动。


### 2026-10-05 当前状态核对

f614fec关闭无当前歌曲时旧在线队列入口不可达，61a7f7d落实确认启用后默认在线和仅设置切换；3c67efc及ANDROID_RUNTIME_REVIEW.md的SAF树原件/侧车/撤权恢复证据更新上表，历史记录不当作现状。76ff287补托管歌词后处理的任务许可与用户取消传播；该提交时封面/最终写入原子发布仍待完成（本次收尾见下节）。设备请求观测、默认发行和其他原有门槛继续待验，不启动P1。

### 2026-10-05 后处理收尾

本次实现托管封面传输及侧车/标签最终提交沿同一原生下载根，关闭上述代码接线缺口；不是跨文件事务或Android设备验收。下一步回到冻结P0的设备请求观测、默认入口迁移与真实听歌流程，不继续扩充下载内部增强。
