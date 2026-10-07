# Android 正式本地路径的运行证据

日期：2026-10-04。关联：PRODUCT_DELIVERY_PLAN工作包2/4/5、DESIGN第8节、P0_STATUS及REQUEST_LIFECYCLE_MATRIX。本提交只修复首次扫描标签接线；下列增量不关闭完整发布矩阵。

## 环境与方法

- Android10/API29，x86_64模拟器，1080×2220、dpi440；没有本次真机出声证明。
- Flutter3.47.2、Dart3.13.2、rustc1.93.1；Android NDK29.0.14206865。Rust arm64和x86_64构建成功；运行的是debug x86_64 APK。
- 显式启用BAKA_LOCAL_STARTUP与BAKA_STARTUP_TRACE；默认开关仍false，不属于默认发行入口迁移证明。
- 保留已有模拟器数据并覆盖安装，没有清数据、卸载或wipe。最初应用只有初始化文件，本轮无旧用户云数据迁移证明。
- 自行生成两首60秒PCM16/16kHz WAV，带RIFF INFO标题、艺术家、专辑及一份LRC侧车。通过adb预置到共享Music目录是测试fixture准备；App不执行该音频复制。
- 用户操作从实际App首页、系统目录选择/授权、原曲库/搜索/菜单及共享播放器进入。截图/XML/构建日志/数据库诊断在忽略目录artifacts/local-p0-runtime，不提交设备诊断、音频、APK或私有数据。

## 已观察的结果

| 条件 | 实际结果 | 证据边界 |
|---|---|---|
| 首次原目录授权与扫描 | 系统目录选择后登记两首WAV，一份LRC作为非音频跳过；原版本扫描完成仍未索引标签，复现本次修复原因 | 支持当前本地存储provider路径，不是通用SAF |
| 修复后首次播放前找歌 | 同一目录重扫后展示P0 Original One/Two、Baka Test；按P0 Original One搜索只有对应一首 | 未先用播放解析器补标签；尚未覆盖大库性能 |
| 原版播放与整理入口 | 查询保留；共享迷你播放器显示歌曲/进度；收藏后菜单创建并添加P0 Local Journey返回原曲库 | Android媒体会话playing及装载日志可见，未测物理音频输出 |
| 断网冷启动 | Wi-Fi与移动数据均关闭，force-stop后重开完整App；首页继续听保留歌曲，初始不自动播放 | 用户随后明确点击才进入媒体会话state3；不是零HTTP尝试证明 |
| 数据保持 | 离线重启后歌单1成员可见，收藏页保留目标歌曲；数据库收藏1记录、两个原资产保持 | 当前生成数据，未覆盖升级旧云队列/损坏偏好/深链 |
| Android原文件政策 | 两个索引locator指向共享原目录；扫描/播放/重启后原WAV SHA256与初始一致，应用私有文件清单无音频后缀副本 | 本fixture与当前存储范围；历史托管导入未删除/改指 |
| 停驻启动 | trace显示pluginLoadMs0、workers0和空runtimeCounts | 不是网络抓包；完整请求观测仍待验 |

原文件哈希：original-one.wav为b84f17ff5f9088945ede8b346c4148eed0921bf4641d99690f36545f2b2876ad；original-two.wav为2711c60f3baaf9589d71cff3b0f1fe13e01562d72ff2b978c44e092d0857ddc4。测试后恢复模拟器原Wi-Fi/移动数据开关，保留fixture及App数据用于后续复现。

## 未闭合项与下一步

1. 覆盖安装后的首次进入曲库报告需目录权限，重新选择原目录后恢复；其后普通断网冷启动可以播放。尚未定位是安装权限变化还是恢复链问题，不能写成“权限恢复全部完成”，后续需记录安装前后授权状态并复现。
2. English页面部分权限标题/选择目录、歌单标题和创建控件仍中文；应使用共享语言目录补齐，不将工程诊断放入普通用户界面。
3. 首轮两首同专辑WAV无albumArtist被拆成单曲卡的聚合缺口已修复，见下节。使用已存来源/目录证据，不以track artist冒充albumArtist；其他规模与设备条件仍按发布矩阵验证。
4. 现有软件GLES/Impeller日志出现uniform限制和shader链接失败。已能查看曲库、底部导航、共享迷你播放器等截图，但不能据此宣布全主题/动效视觉达标；真机/可用渲染环境及明暗、横竖屏、大字体、读屏待验。
5. 默认入口、新安装/升级数据保留通知、旧队列、损坏偏好及外部入口仍按既定门槛验收；未翻转默认开关。
6. 真机后台/锁屏/耳机/音频中断、权限撤销、外置卷拔出/恢复、完整歌词渲染、请求抓包未做；通用SAF tree未实现。冻结清单中的下载后处理等发布条件继续保留。

Halcyon仍仅有既有源码参考；本次没有运行Halcyon、没有参考App截图或设备对比。继续P0，不启动P1，不以测试/提交数计算完成百分比。

## 2026-10-04 增量：v9旧库升级与正式专辑路径

本提交将目录证据接入Rust专辑候选并迁移schema10。在同一Android10模拟器保留上一轮全部数据，覆盖安装新arm64/x86_64原生构建对应的x86_64debug opt-in APK。未重新授权、重新选择目录或重扫；正式Library→Albums显示Original Album/2 tracks，从实际左侧卡片进入详情，两首曲目及已有收藏标记保留。Play entire album确认明确表示替换当前队列、2首和0跳过；明确Start playback后原共享队列显示两首，Android装载日志也观察到两首先后装载。未测物理音频输出或全套中断。

停止App后读取本fixture数据库诊断，schema由9升级10，原assets、tracks、track_metadata、favorites、playlists、playlist_entries、asset_directories逐行完全一致，album_memberships由2个候选合成1个2成员候选。原音频哈希与上节相同，私有文件无音频副本。运行过程只改变用户明确选择的播放队列，迁移不改原歌曲/收藏/手动歌单。没有从路径猜URI父级，迁移未访问音乐原件。

安装前后READ_EXTERNAL_STORAGE和WRITE_EXTERNAL_STORAGE均granted=true，启动可直接浏览/播放原目录；本轮未复现上轮覆盖安装后的重授现象。权限诊断保存在忽略目录，不包含进度文档中的权限令牌或设备标识。该观察不能关闭权限撤销/升级差异/外置卷待验条件。

截图albums-directory-migrated已实际查看；album-directory-detail和album-directory-queue用于复现。首次按合并语义节点宽度中心点击落在卡片右侧空白，未进入详情；依据实际截图点击左侧可见卡片后进入。返回时XML可能短暂保留转场中的旧节点，后续截图与新dump确认已回Library，再打开正式共享队列。未据瞬时节点宣布导航/读屏全矩阵通过。软件GLES/Impeller、真机视觉及性能限制继续保留。

此项关闭首轮同目录专辑拆碎缺口；默认入口迁移、英文文案、授权差异定位、全请求观测与真机发布矩阵仍待完成。Halcyon本轮只读取本地HEAD372524e2的聚合源码，未运行参考App。P0未完成，P1未启动。

## 2026-10-04 增量：英文正式页面与撤销权限恢复

沿相同Android10/API29 x86_64模拟器、debug opt-in配置覆盖安装并冷启动，未清数据。实际曲库歌曲选项→添加到歌单→展开创建页面显示Add to local playlist、Create playlist、Create and add及Add to this playlist；既有P0 Local Journey仍显示1个成员。本轮只查看设备创建控件，实际创建/名称保持由英/繁主机测试验证，未额外创建设备歌单。截图localization-playlist-add.png已人工查看。

通过adb明确撤销READ_EXTERNAL_STORAGE，冷启动后点首页继续听，实际播放失败提示与Browse library可达；曲库显示Folder access required、英文恢复说明、Choose music folder，两首旧记录及收藏仍可见。点击该按钮，经系统原目录选择和ALLOW确认后，同一来源重扫完成（3项/入库2/跳过1），权限恢复，明确播放后迷你播放器出现Pause及进度19。本轮未测量音频输出，不将进度当真机出声证明。权限恢复截图localization-permission-required.png已人工查看；已恢复READ/WRITE权限，完成后停止App。

与上一轮v10数据库比较：tracks、favorites、playlists、playlist_entries完全相同；2个assets只有seen_generation因重新授权扫描从5变8，asset/track身份和原locator不变，专辑仍2成员。两首共享原WAV的SHA-256与原fixture一致，应用files中无音频副本。数据库/截图/日志仅留忽略目录artifacts/local-p0-runtime，不提交诊断。

本轮证明该模拟器路径的英文呈现与显式撤销后的原目录恢复，未关闭覆盖安装授权偶发变化的根因、通用SAF、外置卷、真机后台/锁屏/中断、全主题/语言切换/读屏或请求观测门槛。软件GLES/Impeller限制继续保留；Halcyon无新增运行证据。P0继续收尾，P1未启动。

## 2026-10-04 增量：已有在线数据的原位升级与保留通知

使用用户提供的Android15/API35 x86_64模拟器（1440×2560），保留已有App、歌单、历史及偏好。原安装versionCode4001；首次debug versionCode1覆盖安装被INSTALL_FAILED_VERSION_DOWNGRADE拒绝，未卸载或清数据。随后以相同既有签名、build-number4001构建debug x86_64 opt-in APK并成功原位覆盖。Rust arm64/x86_64 release均构建成功；BAKA_LOCAL_STARTUP与BAKA_STARTUP_TRACE显式启用，源代码默认仍false。

实际首次启动听听页显示“原有数据已保留”共享卡片，没有列出旧在线队列、插件或自动播放旧曲目。点“知道了”后卡片移除，workspace.upgrade.notice.v1保存true；force-stop冷启动后不再出现。已实际查看supplied-upgrade-first-launch、supplied-upgrade-acknowledged及supplied-upgrade-cold-restart截图，沿原暗色主题、卡片和玻璃导航，没有新增迁移页面。另一Android10模拟器的初始截图曾暴露卡片缺少内边距，本提交修正20逻辑像素内边距，并加入几何回归；该初始截图不作为最终样式证明。

升级前、确认后停止App读取诊断比对：原1个歌单、999条歌单成员、38条历史及空收藏/插件注册表的全部原字段、身份和顺序保持；player.state.v1与plugins.sources.v1字符串完全相同。已有LibraryDb负责schema3→5迁移，playlist_tracks增加manual与source_keys字段，因此不宣称整库字节不变；保留通知本身的Rust查询只读、不建库或迁移。没有清除旧数据、将旧在线队列改成本地队列或解锁在线。未添加音频fixture、导入或播放音乐，此项没有新增原文件播放/出声证明。

uiautomator dump在本模拟器间歇返回139；直接adb dump/pull与截图可用，依据实际XML按钮边界完成点击。此工具故障未算作App崩溃，也未通过重置设备规避。所有截图/XML/偏好/数据库/构建日志留在忽略目录artifacts/local-p0-runtime，设备地址、用户曲目及插件内容不入库。此项是已有数据的一次opt-in升级与确认路径证据；全新安装、损坏偏好、外部入口、默认入口发布、全主题/大字体/读屏及真机后台/锁屏/中断仍待验。Halcyon没有新增运行证据，P0未完成，P1未启动。

## 2026-10-04 增量：隔离用户的空数据启动、损坏偏好与旧队列

沿上一节Android15/API35模拟器及b7ed8cc对应debug opt-in APK，以系统新建的临时用户建立独立应用数据空间，install-existing不会读取原用户的歌单/配置。测试结束切回原用户并停止临时用户，系统已移除临时用户；原用户player.state.v1、plugins.sources.v1、workspace.device.v1及升级提示确认偏好均与测试前相同。没有清原App数据或重置设备，也没有导入/复制音频。

首次切换新用户后立即启动曾停留在系统启动图，初次日志只有引擎加载而没有Dart启动埋点；后续确认用户已RUNNING_UNLOCKED，force-stop重启才进入正常听听。原因未定位，因此此轮只能作为空应用数据空间的成功启动证据，不能关闭“全新安装首次启动无阻塞”门槛。重启前尚无工作区偏好和曲库记录；成功启动后旧库歌单/收藏/历史与本地库来源/资产/曲目均0行，workspace.device.v1为onlineUnlocked=false/startupMode=local/lastMode=local。upgrade.notice.v1静默保存true，旧队列与插件偏好均不存在；页面显示原版听听空态、添加目录/浏览曲库及共享玻璃导航，无升级提示、在线内容或播放器。实际查看fresh-user-retry.png。

只在该临时用户停止App后注入坏workspace.device.v1字符串，核验fixture写入后冷启动。正式听听正常进入，偏好修复成未解锁本地默认值；未建立旧在线队列/插件记录。再注入一首虚构旧在线队列、不会运行的插件脚本、坏本地队列和坏工作区偏好；冷启动仍是本地空态，不显示旧曲目或自动播放。再次停止读取诊断：旧在线队列与插件JSON逐字完全保留，坏本地队列仍保存原字符串，工作区偏好修复为未解锁本地。最新rustStartupProfile为pluginLoadMs0/workers0/runtimeCounts全0；这证明该启动未加载插件，不替代网络抓包或物理音频测量。实际查看fresh-user-legacy-parked.png，诊断与fixture仅在忽略目录保存。

隐式ACTION_VIEW、audio/wav、外部文档content URI并限定BakaMusic包的系统请求返回unable to resolve Intent，与Manifest只有MAIN且ExternalDocumentInbox仅支持iOS的源码一致。该请求使用不存在的测试URI，只验证Intent匹配缺口，不是授权/音频读取测试。Android外部音乐入口确实未实现，不能当成已通过或用显式启动Activity冒充正常“打开方式”流程。

当前设备增量分别证明空数据重启、坏工作区回退、旧在线数据停驻；首次新用户启动异常、完整新安装、默认编译入口、外部URI持久访问/冷暖接收、请求矩阵与真机发布条件仍未闭合。Halcyon无新增运行证据，P0未完成，P1未启动。

## 2026-10-04 增量：原文档FD适配的Android原生验证

本提交新增Rust原文档索引/绑定/释放基础，Android arm64/x86_64 release均构建成功。使用NDK29.0.14206865/API24工具链交叉构建x86_64 release原生测试ELF，在用户提供Android15/API35模拟器的自有临时目录运行：`env TMPDIR=<own-test-tmp> <test-elf> local_library --test-threads=1`，39项通过、0失败。该测试进程生成自己的音频fixture和数据库，不安装APK、不访问或更改用户App曲库。

平台专用测试验证新FD与平台原FD不同、Rust未关闭原FD、平台关闭原FD后Rust仍可读RIFF、无效FD拒绝、不可定位管道拒绝且原管道仍归调用者；跨平台回归同时验证精确URI身份、重复导入保留收藏/歌单、原件字节保持、读预算及富嵌入歌词。测试音频是自行生成/仓库fixture，未读取用户音乐。两个ABI构建保留既有baka-proxy未使用变量警告。

这是Android进程内原生文件描述符行为证据，尚无ContentResolver提供者授权/撤销、系统Intent冷暖启动、持久访问、正式UI确认、真实content URI解码与播放证明。现有App未升级，本地默认入口不变；下一步接平台原URI授权及Flutter共享播放器，不增加复制回退、实验页面或独立播放器。P0外部入口门槛仍未关闭，P1未启动。

### 2026-10-05：外部原文件确认、索引和共享播放

用户提供的 Android15/API35 x86_64 模拟器用于本次验证。原用户保留，另建临时 Android 用户隔离导入/队列；使用自建测试 ContentProvider 的 4 秒 WAV，不访问用户音乐。debug opt-in APK build-number4002 安装成功。

观察：原用户冷打开共享确认面板并取消，临时用户浅色确认加入原件后原生数据库保持精确 content URI、无播放队列；修复 ResolveAsset sourceId 与通知宿主后，明确立即播放成功，系统媒体会话 PLAYING(3)、曲目 Fixture Original/Local Fixture，日志记录播放源加载成功。原提供者 WAV SHA256 前后相同，App 私有 files 清单只有数据库/缓存等，无音频副本。进程保持情况下再次 VIEW 出现原共享面板，背后继续听保留原曲；取消后媒体元数据与会话仍保持。这次再次 VIEW 建立新 Activity，因此不是同 Activity onNewIntent 的设备证明。

初始截图捕获系统启动图，随后页面正常呈现；不能将过早截图或 uiautomator 偶发 exit139 判断为 App 崩溃，也不能据此关闭已有首次用户启动异常待验项。实际没有验证物理出声、耳机/锁屏/音频中断。测试提供者不是 DocumentsProvider，恢复选择的正确文件成功路径、临时/持久授权重启和撤销、多个真实文件管理器、后台入口仍待验。原文档来源启动选中与失联状态即时刷新也列为后续完整恢复流程检查项。

清理已完成：切回原用户，停止并移除本次临时用户，卸载自建测试提供者；原用户所有 Flutter 偏好键和值与测试前完全相同。截图、媒体会话、日志和测试数据库仅在忽略的 artifacts/local-p0-runtime 下，不提交设备诊断。此项模拟器证据不替代真机验收，不翻转默认入口。

### 2026-10-05：原件授权撤销、重启与重新打开

再次使用隔离临时用户与同一测试提供者，原件加入后提供者显式撤销读权限，停止 App 再启动。数据库仍保留同一来源/资产/曲目，来源 permissionRequired；正式曲库已选中原来源，显示需要文件访问权限、记录保留说明及重新选择原文件。该操作确实启动系统 DocumentsUI PickActivity，取消返回。测试提供者不在 DocumentsUI 中，正确文件经选择器成功恢复仍未证明。

随后从原提供者重新授予同一 URI 并显式加入：来源回到 available，资产和曲目 ID 未变，tracks/track_metadata 全行保持；资产仅 seen_generation 改变，无重复曲目。WAV 哈希仍为同一值，App 私有 files 无音频副本。收藏/歌单为空样本，不把空表保持称为非空集合恢复证明。新 APK 构建和相关 115 项回归通过；同 Activity 暖入口、多提供者、持久授权/重启和真机矩阵继续待验。

临时用户与测试提供者再次移除，原用户恢复。相较最早诊断快照，原用户仅 plugins.sources.v1 有变化：8 个插件条目的 lazySnapshot 只更新 digest，其他插件字段/快照字段、工作区/队列和其余偏好保持；源码 _persistRestoredSnapshots 会在启动保存更新的快照。本轮不宣称偏好逐字节全不变，也未回写旧 digest 覆盖正常恢复结果。所有设备诊断留在忽略目录。


### 2026-10-05：真实系统文档、持久权限与原件恢复

沿 Android15/API35 x86_64 模拟器、debug opt-in build-number4002，在独立临时 Android 用户中验证系统 ExternalStorageDocumentsProvider。辅助 Activity 仅发起系统 ACTION_OPEN_DOCUMENT 并转交授权；正式 App 通过自身恢复按钮再次打开系统选择器，不使用测试提供者模拟恢复。选中的原 WAV 经过共享确认加入曲库，数据库保存原 content URI；停止 App 再启动后 dumpsys activity permissions 仍显示读权限 persistedModeFlags=0x1，原来源可访问。明确播放后系统媒体会话显示 System Original / Local Fixture、PLAYING(3)。这是系统装载与会话证据，未测量物理出声。

暖入口：同一 MainActivity 的 ActivityRecord、task 保持，系统 wm_new_intent 记录到达，正式共享确认再次出现；取消后原曲目仍在。由此补上上一轮“新 Activity 再次 VIEW”未覆盖的同 Activity 暖入口证据，不扩大到全部后台/多文件管理器情形。

恢复：将自有 WAV 暂时改名，停止 App 再启动，原来源 offline，曲目记录保留。正式曲库的“重新选择原文件”可滚动到达，并启动系统 DocumentsUI；恢复原文件名称后经内部存储→Download→自有测试目录重新选回同一原件，返回曲库时离线说明消失、来源 available。来源/资产/曲目 ID 与原 URI 均保持，tracks、track_metadata、专辑/艺术家成员逐行相同，资产仅 seen_generation 和来源代次更新。收藏/歌单本次为空，不宣称非空集合恢复已由本次设备验证。队列成员、索引、循环/随机状态保持；冷启动播放位置由曲末变为0，恢复保持暂停。隔离用户的 onlineUnlocked 字段在此期间变化，因此不宣称全部工作区偏好不变。

原 WAV SHA256 前后相同，App 私有 files/cache 只有索引/图片缓存等，无音频副本。诊断、截图和数据库仅留忽略目录 artifacts/local-p0-runtime。切回原用户，停止并移除临时用户，卸载辅助 App，已删除测试音频；模拟器对空测试目录 rmdir 返回 Operation not permitted，空目录残留，不触碰其他文件。与最早原用户快照比较，旧队列及其余数据保持，插件 lazySnapshot 变化和 lastMode 从 local 变 online 仍明确记录，未回写旧偏好掩盖变化。

限制：DownloadsDocumentsProvider 在本次隔离用户的 raw 文档返回中被系统 UriGrantsManager 拒绝转授权限，辅助 Activity 首次持久授权抛出 SecurityException；不是正式 App 崩溃，也不能由此推断全部 Downloads 均不支持。改用真实 ExternalStorageDocumentsProvider 后上述路径成功。权限重启证据为停止/启动进程，未重启整个 Android；完整撤销、不同提供者/外置卷、真机后台/锁屏/中断、请求观测继续待验。P0未完成，P1未启动，默认入口仍false。


### 2026-10-05：真实树目录、拒绝宽权限与重启保持

环境：用户提供的MuMu Android15/API35 x86_64，1440×2560；debug opt-in APK4006。创建并解锁临时隔离用户，保留原用户数据，网络保持开启。真实DocumentsUI选择测试目录，其Album子目录含2首带标题/艺术家/专辑标签的WAV；未使用模拟提供者或直接写DB。

| 验收步骤 | 实际结果 |
|---|---|
| 首次选择/递归索引 | 根树只有1个来源，2资产/2歌曲/2份元数据/2条Album父目录证据；首次播放前标题和艺术家已呈现 |
| 所有文件访问 | 初始未授权；之后明确设为deny，冷启动仍显示两曲，不要求此权限 |
| 收藏与普通歌单 | 正式曲库收藏首曲；现有“添加到本地歌单”创建并添加，返回曲库；1收藏、1歌单、1成员 |
| 原URI播放 | 接受系统通知权限后媒体会话PLAYING、时长60秒及正确标签；原件经作用域FD解析、播放器使用原content URI |
| 强停/冷启动 | 启动Status ok、860ms；首页恢复继续听及共享迷你播放器，歌单页可见1曲歌单，进入共享播放器再次明确播放，系统状态PLAYING |
| 身份保持 | 强停前后sources/assets/tracks/track_metadata/asset_directories/favorites/playlists/playlist_entries逐行完全一致 |
| 无音频复制 | run-as列出的私有files仅索引/图片缓存数据库及profile文件；2首原文件SHA256和主机原样本完全相同 |

过程说明：显式更改all-files appop导致进程退出到桌面，之后一次冷启动成功；不计为应用崩溃或权限恢复失败。播放动画期间uiautomator不能取得idle快照，使用dumpsys媒体状态另行验证，并检查重启首页稳定截图。没有断网操作，不计为离线请求零发生证明。

证据保存在忽略目录artifacts/local-p0-runtime：saf-final-tests.txt（81项）、saf-final-analyze.txt、saf-tree-app-build-final.txt、saf-media-session.txt/saf-media-after-restart-playing.txt、saf-final-restart.png、saf-restored-playlist.xml、saf-collections-before/after.db、saf-private-files.txt。这些包含本地运行信息，不进入提交。

边界：仅该系统提供者与临时用户场景。树侧车LRC未实现，权限撤销/重新授权、外置卷、虚拟/远程文件、多提供者、大曲库、明暗横屏/大字体/读屏、真机后台/中断和完整请求观测未在此次关闭。Halcyon仍为源码参考，无新运行证据。历史“树平台未接线”的条目由此增量更新，不修改原历史结论；P0未完成，P1未启动，默认入口仍false。

清理：已切回原用户并移除本次临时用户，只删除本次两首测试原文件；原用户12项Flutter偏好前后完全一致。首次移除因切换尚未结束失败，等待实际切换并停止临时用户后成功。测试目录的空目录可保留，不影响原用户音乐数据。


### 2026-10-05：原目录侧车歌词进入共享播放器

环境仍为Android15/API35 x86_64 MuMu、1440×2560，最终debug opt-in APK4008（dumpsys确认versionCode4008），Rust arm64/x86_64 release均构建成功。使用临时隔离用户，所有文件访问权限明确deny，真实DocumentsUI授权原目录。样本为一首60秒带标签WAV及同目录UTF16 `original-one.LRC`、UTF8翻译/音译各一份；不使用模拟提供者。

| 路径 | 实际结果 |
|---|---|
| 修复前真实扫描 | 原生宽松头探测将UTF16 BOM误认音频，4文件加入2项，其中一条无标签；据此补原生歌词扩展名排除及回归 |
| 覆盖升级并正式重扫 | 原WAV资产ID保持且available=1；旧误识别歌词记录按保留规则available=0，不删除或改指原件 |
| 隔离用户空数据首次导入 | 只清空本次临时用户应用数据，重新授权，正式页面“检查4项/加入1项/跳过3项”；DB来源/资产/歌曲均1条，无歌词资产 |
| 原URI播放与歌词 | 拒绝所有文件访问时媒体会话PLAYING；共享歌词页实际显示UTF16主词、中文翻译及音译，稳定截图已检查 |
| 原侧车更新与重启 | 在测试原目录更新主词首句，强停/冷启动Status ok、749ms；明确点击继续听后PLAYING，歌词页显示新首句，而非旧进程文本，翻译/音译保持 |
| 数据与原件 | 强停前后sources/assets/tracks/track_metadata/asset_directories逐行完全相同；WAV的SHA256与原主机样本相同，私有files仅索引/图片缓存DB及profile，无音乐副本 |

测试过程中歌曲自然结束后的媒体状态NONE不计为播放失败；再次明确点击时单独观测到PLAYING。播放器转场首帧只有标题的UI快照不作为歌词验证，最终稳定帧和重新读取的新歌词另有截图。早期4007的误识别结果已保留，不能用最终空数据测试掩盖升级/重扫行为。

忽略目录证据：saf-lyrics-final-app-build.txt、saf-lyrics-android-rust-final-build.txt、saf-lyrics-final-import.xml、saf-lyrics-rescan-fixed.db、saf-lyrics-final-paused.png、saf-lyrics-restart-fresh.png/xml、saf-lyrics-final-media-playing.txt、saf-lyrics-restart-media-playing.txt、saf-lyrics-before/after-restart.db及saf-lyrics-private-files.txt。临时用户已移除，切回原用户；仅删除本次4个样本文件，原用户12项Flutter偏好完全一致。

仅关闭该系统提供者上基础同名侧车、翻译/音译、原件重读和不混入音乐的路径。富词逐字及损坏/超限回退有原生主机测试，不代表全部设备渲染已验；16384目录限制、15候选/256KiB读取预算见DESIGN.md。多提供者、授权撤销/原树恢复、外置卷、真机后台/锁屏/中断、请求观测及默认入口仍待完成，Halcyon无新增运行证据。P0未完成，P1未启动。


### 2026-10-05：真实树撤权、保留集合与同目录恢复

本提交使用现有MuMu Android15/API35 x86_64、1440×2560，debug opt-in APK4009，临时隔离用户；所有文件访问明确deny。通过真实DocumentsUI导入测试原目录的2首WAV，在正式曲库收藏1首、创建含1成员的RecoveryKeep歌单并建立2曲共享队列。没有使用改文件名或清空数据库替代授权撤销。

撤权工具调用目标App UID的 `releasePersistableUriPermission`，返回持久授权已释放、系统树URI读检查=-1。4008在授权记录移除后仍能查询/播放且来源available；不能将这个异常当恢复通过。修复增加实际OS URI授权检查后，4009冷启动来源permissionRequired，首页明确播放失败、媒体状态NONE；正式曲库有重新选择原目录的提示，音乐索引/收藏仍可见。

| 验收路径 | 实际证据 |
|---|---|
| OS拒绝与平台守卫 | androidTest verifyDenied返回root_and_child_reads_denied；验证生产守卫拒绝根目录及原歌曲文档URI |
| 取消选择 | 从恢复按钮进入真实DocumentsUI，返回至正式曲库；来源仍失联，所有身份/集合和队列保留 |
| 选错目录 | 选择另一个测试目录并允许，恢复拒绝并显示重试提示；未新增来源、未改指原文件，原来源仍permissionRequired |
| 选回同目录 | 正式恢复入口选回原目录并允许；重扫完成，原source_id/asset_id/track_id与集合保持，来源available |
| 恢复与再次冷启动播放 | 明确点击后PLAYING；强停/811ms冷启动后再次明确播放PLAYING，歌单页仍显示RecoveryKeep/1首 |
| 数据/原件 | baseline→失联→取消→选错→恢复→再次冷启动，资产身份/locator/文件观测、歌曲/标签、目录/分类、收藏/歌单及成员、队列与index逐项一致；来源代际/状态及seen_generation因恢复扫描正常变化，不宣称整库字节不变 |
| 无复制与测试边界 | 两首WAV SHA256与主机样本相同；私有files只有索引/图片缓存DB及profile，无音频副本；检查正式APK dex含权限守卫、不含instrumentation工具 |

首次播放状态采集未捕获到PLAYING，不计为成功；之后捕获的撤权旧版异常、恢复播放和重启播放分别记录。动画idle失败、过早点击或只返回到选择器父目录不作为取消/恢复证明；取消证据以正式App实际返回为准。未改变WiFi/飞行模式，不计为完整离线请求观测。

相关Flutter4文件36项通过；Android JVM4项通过；App和androidTest构建成功。诊断证据在忽略目录artifacts/local-p0-runtime/saf-recovery-*，包括comparison、权限/appops、SQLite/偏好快照、required-source/wrong-feedback/final-playlist截图、两份PLAYING状态及构建/回归日志。诊断不提交。工具命令/安全范围见IMPLEMENTATION.md。

已卸载本次用户的测试工具，切回主用户并移除临时用户，仅删除2个测试原件，主用户12项Flutter偏好完全一致。首次移除用户在切换过程中失败，确认用户状态后第二次移除成功。此次仅关闭该系统提供者上撤权/取消/选错/同树恢复与非空集合保留的模拟器路径；多提供者、整个OS重启、外置卷、真机后台/锁屏/中断、默认入口、完整请求观测及完整视觉/访问性仍待验。P0未完成，P1未启动。


### 2026-10-05：默认迁移前的错误类型偏好启动恢复

环境为MuMu Android15/API35 x86_64、1440×2560，debug opt-in APK4009→4010。两个临时用户隔离主用户；系统用户RUNNING_UNLOCKED、CE应用目录可访问后才启动，不通过重试掩盖首次结果。4009在空数据用户首次进入正常听听；向同一用户的实际flutter前缀偏好注入错误类型appearance.options.v1(bool)、appearance.monetEnabled(String)、playback.mixWithOtherApps(String)后，冷启动复现“启动失败/type bool is not a subtype of String”，没有appRunApp，bootstrapError明确记录。最早一次未带flutter前缀的fixture未命中实际偏好，不作为故障复现或恢复证明。

4010保留同一损坏数据覆盖安装后，冷启动1409ms进入正式听听，无bootstrapError；Dart appRunApp879ms，profile pluginLoadMs0/workers0/runtimeCounts全0。完整5项偏好前后逐项相同，坏值未被重写。正式本地设置→原主题模式选择深色→冷启动848ms后深色听听实际显示，证明用户能重新保存外观，而不是永久只读回退；没有新增恢复页。混播的重新保存/焦点行为和OS配置错误传播有主机回归，尚未以此项宣称设备多应用实际混播通过。

另一个无偏好/无库的临时用户在4010首次启动直接进入听听，未强停重试；am报告Status ok/LaunchState UNKNOWN/WaitTime1844ms，所以不把WaitTime写成完整UI启动耗时。Dart begin/appRunApp及无bootstrapError、正式空态有独立日志/截图。历史首次新用户启动图滞留日志包含cache/files/code_cache/app_flutter的ENOENT，并早于系统用户解锁完成事件；支持环境准备问题这一排查方向，但没有证明唯一根因，不能把本次正确准备后的成功当成历史根因已解决或全新安装/默认发行矩阵全部通过。

7个相关Flutter文件57项通过（含错误类型/原值保持/有效设置/重新保存/OS真实错误及三个转场守卫）；4个改动Dart文件analyze无问题；debug x64 APK4010构建成功。忽略目录证据startup-gates-*含corrupt-before/fixed、dark-restart、final-first图/日志、fixture/偏好、构建/测试及cleanup。动画中的主题选择帧不作为最终深色验收，已检查重启稳定截图。

两个测试用户及自己的临时XML已删除，主用户12项偏好完全一致；未创建、复制或导入音乐文件。默认入口仍false，P0未完成/P1未启动。发现本地播放设置卡片遗漏原版AudioMixingPreference，接下来补共享控件及用户重新保存入口，再继续旧队列显式解锁/记忆启动与冻结请求矩阵；不扩大偏好修复机制。


### 2026-10-05：正式本地设置中的共享混播入口（APK4011）

MuMu Android15/API35 x86_64，debug/local opt-in；隔离临时用户完成解锁与CE目录准备。预置 flutter.playback.mixWithOtherApps 为字符串 true，正式设置页面显示关闭；控件与蓝牙歌词同处播放卡片，截图已检查。打开后存储为 boolean true，停止进程再冷启动，正式设置仍开启；关闭后存储为 boolean false，再冷启动恢复关闭。复用在线 AudioMixingPreference/AudioMixingSettings，不引入新的页面、偏好键或播放政策。

证据文件位于忽略目录 artifacts/local-p0-runtime：local-mixing-off.png、local-mixing-restarted-on.png、local-mixing-restarted-off.png、local-mixing-on-prefs.xml、local-mixing-off-prefs.xml、local-mixing-tests-final.txt、local-mixing-analyze-final.txt、local-mixing-app-build.txt。这里只证明UI/保存/冷启动状态，未运行第二音频App验证实际混播，不代表真机后台/中断或iOS通过。测试未导入或复制音频。临时用户及专用偏好fixture清理后，比对主用户原12项偏好保持。Halcyon参考仍是源代码依据，本次没有运行其App。


### 2026-10-05：在线启动默认值与设置内切换（APK4012）

按本轮用户要求，首次关于连续点击并确认后保存startupMode=online，当前会话仍本地；后续默认在线，模式切换只在设置卡片。MuMu Android15/API35 x86_64 debug/local opt-in：新隔离用户注入2首旧在线队列与自动播放true，无插件、无音频样本。首次仍本地且提示旧数据保留；正式关于页7次点击出现新说明，确认后仍本地设置，旧在线队列原字符串完全一致。停止进程再冷启动进入在线首页；从在线设置切回本地，重新冷启动仍在线。主动开启rememberLast后切本地，重启本地；从本地设置关闭记忆后冷启动恢复在线，最终偏好online/lastMode online，旧队列仍完全一致。已检查在线首页稳定截图，全局模式顶栏消失，设置仍有卡片内模式控件。

历史偏好隔离用户覆盖升级保留rememberLast/lastMode local，启动本地；这是旧偏好兼容样本，不是新在线默认失败。所有队列均未采用/播放；磁盘保留不等于用户能找回队列：实际在线首页没有当前歌曲时迷你栏隐藏，现有播放队列入口随之不可达，这项迁移阻断待补音乐库正式入口。两首虚构队列不能作为在线真实出声或本地音乐播放证明。没有创建或复制音乐。

验证：baka-core全部60项、Flutter12文件83项（包括三个必跑转场守卫）通过；11文件analyze无问题；Windows release原生库、Android arm64/x86_64 release原生库、APK4012 debug x64构建成功。首次像素守卫采样撞到顶栏移除后移动的测试文字；截图确认并为测试页面留独立背景带，复跑保留无露底断言。普通导航回归含框架Android预测返回/iOS手势，并不等于设备手势证明。日志首次pidof因两个用户进程而拒绝，随后按当前用户筛选确切PID采集，appRunApp存在、bootstrapError不存在，不将日志当抓包。

证据在忽略目录artifacts/local-p0-runtime/workspace-default-*、workspace-online-default-*；设置开关截图/偏好与每次冷启动结果分别保存。清理两个专用临时用户和XML后主用户12项偏好保持，回到主用户。P0仍未完成，默认发行入口编译开关仍false，P1未启动；既有local/rememberLast偏好未静默迁移。


### 2026-10-05：从正式音乐库找回旧在线队列（APK4013）

MuMu Android15/API35 x86_64、1440×2560，debug/local opt-in。在已RUNNING_UNLOCKED且CE目录可访问的隔离临时用户，预置实际flutter前缀的两首旧在线队列，index1、position8000、autoplay=true；不安装来源插件、不创建音乐原件。首次仍本地，正式关于7次点击并确认后当前保持本地；冷启动进入原在线首页，无全局模式栏或迷你播放器。音乐库常驻「播放队列」卡片→共享面板显示两首旧歌曲、第二首保存标记及「已保留的队列」。返回、停止进程、冷启动后再次从该入口找到同样两首。最终文案/本地化构建覆盖安装后再次进入首页→音乐库→原面板，稳定卡片截图已检查。

偏好逐项检查：在线队列字符串与fixture完全相同，index1/position8000未变，startupModeonline、onlineUnlockedtrue；对应隔离用户媒体会话active=false、PlaybackStateNONE、metadata为空。此项证明查看/关闭/冷启动保持，不证明旧平台真实解析或点按采用后出声；完整请求观测仍独立待验。

诊断位于忽略目录artifacts/local-p0-runtime/queue-entry-*及library-queue-entry-*，含实际fixture、稳定页面、媒体状态、偏好/构建/64项回归和analyze日志。测试用户切回主用户后移除；首次移除遇到切换状态失败，核对仍是本次用户后重试成功，未清理其他用户。自己的临时偏好XML已删除，主用户原12项偏好完全一致，无音乐文件复制。默认入口仍false，P0未完成，P1未启动。


## 2026-10-07 普通 Android 本地启动 / 五次开启在线

原因：main.dart 的编译开关无参数默认 false，普通 APK 绕过工作区入口。当前无参数 Android 默认本地工作区入口，显式编译覆盖与桌面原入口保留；关于版本手势从七次改为五次。Rust 已保存策略不变，不迁移或重置开启状态、记忆偏好与队列。开启确认不切当前会话；开启后默认在线、设置内可自由切换和选择记住上次。

验证：flutter test --concurrency=1 的 workspace_version_preference / workspace_service / workspace_preferences / workspace_home / workspace_startup 共 39 项通过；app_page_transitions / secondary_navigation / adaptive_detail_workspace_transition 共 23 项通过；main.dart、版本控件及对应测试 analyze 无问题。flutter build apk --debug --target-platform android-x64 --build-number=4020 无 BAKA_LOCAL_STARTUP 参数构建成功。

设备证据：MuMu Android15/API35 x86_64，覆盖安装保留原用户，并新建独立全新测试用户。首次普通启动本地听听（local-default-fresh4020）；锁定设置无工作区卡；五次版本点击出现开启确认（local-default-five-confirm4020）；确认后仍本地；设置卡切在线，再从在线设置切回本地；强停冷启动默认在线（local-default-unlocked-restart4020）。在线 Library 首屏无“播放队列”卡（local-default-online-library4020），minibar 与既有队列功能未改。截图/XML及测试日志在忽略目录 artifacts/local-p0-runtime。完成后返回原用户并移除本轮测试用户，不清原用户数据。仅为上述启动与界面流程证明，不是音频/真机/全 P0 证明。
