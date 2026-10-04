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
