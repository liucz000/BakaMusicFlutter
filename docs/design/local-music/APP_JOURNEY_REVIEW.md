# P0 正式 App 流程与队尾播放验收

日期：2026-10-05。对应 PRODUCT_DELIVERY_PLAN 工作包2/4/5、DESIGN 第8节。保持 P0 未完成、P1 未启动；默认 BAKA_LOCAL_STARTUP 仍 false。

## 本次用户问题与修复

在正式本地歌单中，单首原 WAV 播到结尾后，播放器仍显示“暂停”，系统媒体会话仍 PLAYING。Rust 队列在不循环且没有下一首时返回 none，Flutter 无法停止平台播放器。本次改为返回 stop，保留原歌曲、队列顺序及两侧草稿；空队列保持 none，手动下一首、列表循环、单曲循环沿原规则。

第一次设备复验发现只停止平台还不足：再次点击播放会使用曲末位置，立即结束。Rust 的自然结束结果同时返回 resumePositionMs=0；Flutter 沿已有队列动作执行停止并保存该位置，不自行推断完成时间。用户主动停止没有这个指令，仍保留原进度。循环、换曲及解析规则仍由 Rust 决定，没有新增独立播放器或复制音频。

## 主机验证

- cargo test --manifest-path rust/Cargo.toml -p baka-ffi playback_queue --lib：13项通过，覆盖本地/在线、单曲/多曲、随机顺序、队尾停止/身份保持、手动重播及循环语义。
- cargo test --manifest-path rust/Cargo.toml -p baka-ffi workspace_queues --lib：12项通过，实际读取另一侧草稿验证保持，不以不存在字段的 null 相等冒充证据。
- Flutter相关6文件16项通过：player_queue、workspace_queue_drafts、workspace_player_lifecycle、playback_restore、local_playback、playback_loading。真实FFI返回验证 stop/0；模拟平台完成事件验证音频停止、不重新解析或装载、两侧队列保持、存储位置归零及显式重播从零装载。原主动停止/恢复回归继续通过。
- 改动3个Dart文件静态分析通过，Android arm64/x86_64 Rust release构建通过；最终APK与设备结果见下节。原生测试保留既有 video_download dead_code 警告，Android构建保留既有 baka-proxy 未使用变量警告。

测试初次失败分别是共享测试引擎继承单曲循环状态、显式播放后的新装载次数被误当作完成时装载；已让fixture显式恢复off，并在播放后取得装载基线。没有修改生产行为迁就错误预期。

## 正式页面的设备流程

使用 Android15/API35 x86_64、1440×2560 模拟器，创建临时Android用户隔离应用数据，install-existing使用已安装opt-in APK。确认用户RUNNING_UNLOCKED、尚无shared_prefs后首次启动：COLD完成，Dart appRunApp约771ms，原版听听空态/添加目录/四页导航可见；workers0、pluginLoadMs0。此次没有force-stop或首次重试。它证明已解锁系统用户的空应用数据首次启动，不证明整个系统新装/重启，也没有定位历史立即切换新用户后的启动异常。

正式首页添加自有原目录，经系统目录选择及所有文件访问权限，扫描显示检查3项、入库2项、跳过1项，两首WAV在播放前显示标签。通过歌曲行收藏一首，歌曲菜单→添加到本地歌单→创建并添加，歌单页显示P0-Journey/1首，整行可进入详情。明确单首播放及歌单播放全部/替换确认可达；共享播放器横向切到歌词显示原目录LRC三行。媒体会话在回桌面后为PLAYING；没有测量物理声音或证明锁屏/中断。

停止再启动后，正式听听显示继续听及暂停的迷你播放器，歌单页仍有1成员。前后数据库sources、assets、tracks、track_metadata、favorites（1行）、playlists（1行）、playlist_entries（1行）、album_memberships逐行相同；两首歌曲/收藏/歌单稳定身份保持，工作区偏好相同，未自动播放。播放位置保存值变化，不能宣称全部偏好逐字节一致。

断网尝试：启用飞行模式使MuMu的ADB连接失去响应；经其直接控制通道关闭飞行模式并恢复Wi-Fi，未重置设备/清数据。第二次Wi-Fi关闭期间控制通道的UI/网络诊断返回空内容，未取得有效断网或锁屏证据。冷启动命令完成及联网恢复后的画面不当成“断网完整流程通过”。这些门槛继续待验。

## 最终设备复验与清理

Android双ABI release构建通过，debug x86_64 build-number4004构建成功并原位安装。正式共享播放器明确播放60秒原WAV：播放中媒体会话PLAYING、进度推进；自然结束后媒体会话NONE(0)，页面显示播放按钮与00:00，存储队列仍1成员/index0/loopMode off，positionMs=0。再次明确点播放后，同一媒体会话PLAYING(3)、position=0，原侧车歌词元数据重新出现，确认可以从零重播。不是物理出声证明；系统媒体会话停止时保留旧updatePosition，不能把这一平台字段当作App保存的重播位置。

最终sources、assets、tracks、track_metadata、favorites、playlists、playlist_entries、album_memberships与最初集合快照逐行相同。两首原WAV哈希与生成文件相同，App私有files/cache清单只有数据库、图片缓存和运行标记，无音频副本。已停止测试App，删除自有两首WAV及LRC、切回原用户并移除临时用户。模拟器拒绝rmdir，空测试目录残留；不触碰其他文件。飞行模式恢复0、Wi-Fi恢复1；原用户Flutter偏好与本轮开始前逐键逐值相同。没有清原App数据或写回旧偏好。

诊断/截图/数据库/构建日志只在忽略目录artifacts/local-p0-runtime，不提交设备地址、用户标识或原用户内容。该修复按独立文件集审查提交，不混入上一轮原文档入口改动；若签名失败，保留就绪改动并记录实际结果，不绕过签名。

## 剩余发布条件

通用SAF tree、跨提供者/外置卷、完整离线请求观测、真机后台/锁屏/中断、全主题/方向/大字体/读屏、默认入口迁移继续按冻结矩阵收尾。本次目录流程依赖所有文件访问权限，不冒充通用SAF。Halcyon没有新增运行证据；仍是源码参考，原版在线UI继续为样式基准。
