# 图标、启动图案与壁纸

## 入口与独立配置

**设置 → 外观 → 图标与壁纸**。同一二级页面内有三个独立共享卡片，按“自定义壁纸 → 桌面图标 → 启动图案”从上到下排列：

| 设置区 | 操作 | 影响范围 |
| --- | --- | --- |
| 自定义壁纸 | 系统照片选图、预览、启用、模糊程度、背景淡化、显示方式、移除 | 保留现有[壁纸范围](THEME_WALLPAPER.md) |
| 桌面图标 | 系统照片选图、预览、复制启动图、恢复默认图片、系统添加/更新或导出 | 只保存桌面图片；按下方系统操作应用到快捷入口 |
| 启动图案 | 系统照片选图、预览、复制桌面图片、恢复默认 | 应用打开时显示的图案；最初的系统启动画面保留 |

只改其中一项时直接操作对应卡片，无需同时设置其他项。桌面与启动图可用不同图片；“使用另一项图片”创建独立副本，不建立后续联动。分别恢复默认，互不清理对方的文件。其他页面图标保持原样。

## 系统边界与使用步骤

### Android 桌面

1. 在桌面图标卡片选择照片，Rust 生成正方形 PNG；此时只是保存所选图片。
2. 点“添加或更新桌面图标”，在系统弹窗中确认。Android 8.0+ 且桌面实现固定快捷方式时可执行；系统取消不等于已添加。
3. 使用固定 ID `baka_music_custom_icon` 更新已有入口，并向当前桌面发送同 ID 的固定请求。更换桌面后仍可请求添加，去重与最终显示由桌面管理。
4. 恢复默认图片后再次点系统操作更新入口，或手动删除快捷方式。原安装图标保留，程序不隐藏/禁用原启动 Activity。

插件返回 `requested` 只表示请求已发送；`updated` 表示已有快捷方式更新已提交，仍需以桌面显示/系统提示为准。系统限制、更新限流和异常均有单独反馈；失败不改变已保存图片或启动图。

### iOS 主屏幕

1. 在桌面图标卡片选图，点“导出桌面图标”，使用系统文档导出器保存 PNG 到“文件”。取消不显示已导出。
2. 打开系统“快捷指令”，新建“打开 App”操作，选择 BakaMusic。
3. 选择“添加到主屏幕”，点图标 → 选取文件，使用刚导出的 PNG。
4. 以后更换图片或恢复默认时重新导出并完成上述步骤，旧入口在主屏幕中手动移除。

这里只使用当前 App 的本地 PNG、Files 导出和系统快捷指令；没有动态写入 App bundle、替换安装图标或新增相册写入权限。iPad 使用系统 form-sheet 文档导出器，滑动关闭与按钮取消均收尾临时文件；Apple 编译/设备体验另行验收。

### 两段启动屏

- **系统原生开屏**：Android 12+ 系统 splash / Android 启动主题 / iOS LaunchScreen，继续使用安装包内资源。
- **Flutter 启动页**：`BootstrapApp` 显示用户的启动图。启动前先恢复启动图偏好，再挂载第一帧，避免 Flutter 默认 Logo → 自定义 Logo 的闪换；图片缺失/损坏时显示包内默认 Logo。
- 不额外延迟启动来展示图片；启动较快时 Flutter 启动页可能很短。桌面图标设置不会改变这一页。

## 架构与存储

- Rust 的 `baka_wallpaper` 图片 ABI 新增可选 `kind: app_icon`，旧请求仍默认壁纸。两种图标共用限量读取、内容识别、解码预算、EXIF 方向、居中正方形裁剪、512×512 RGBA PNG、去元数据、SHA-256 命名、原子发布与受限清理。
- 输入支持 JPEG/PNG/WebP；限额沿用 20 MiB / 3200 万像素 / 单边 16384。动画取首帧；系统 Photos 的 HEIC 转换行为保留真机验证项。Flutter 不承担图片处理业务，平台插件仅适配系统 API。
- 图标名 `app-icon-<SHA-256>.png`；`Application Support/startup-logos/` 与 `Application Support/desktop-icons/` 分开存放，即便同图同 hash 也各自拥有副本。壁纸仍在 `wallpapers/`。
- `appearance.startupLogo.v1` 与 `appearance.desktopIcon.v1` 分别持久化相对资源名；不保存照片来源路径、安装容器路径或照片元数据。容器路径变化后重新定位。
- 每项独立串行事务：发布副本 → 保存偏好 → 更新 UI → 清理旧副本。导入/写偏好失败保留原状态；清理失败在恢复时重试，不递归、不跟随符号链接、不删除用户原图。损坏 JSON、缺少 `asset` 或非法图片标识均保留可恢复文件；显式 `{"asset": null}` 才代表恢复默认并清理旧副本。
- 图片流缓存包含运行时版本，同图重新导入能修复失败缓存。Android 的单个 lost-data 信箱由 `AppearancePhotoPicker` 统一消费，`appearance.pendingPhoto.v1` 在打开 Photos 前写入 `wallpaper/startupLogo/desktopIcon`，避免回收后串台。
- 系统入口操作独立于图片保存；Android 只传受限 PNG 字节并按系统图标尺寸缩小 Bitmap，iOS 只导出规范化副本。临时导出与用户保存的文件分开清理。
- 未纳入 v3 歌单备份；完整迁移、iOS 既有 parity、免费账户签名/续签限制保持待办。

## 验证入口

主机：Windows / Flutter 3.47.2 / Dart 3.13.2 / Rust 1.93.1 / Python 3.13.5。当前结果和设备待办同步记入 [iOS 状态](IOS_STATUS.md#本次图标与壁纸界面优化2026-09-12)。

本提交接续收尾：11 文件专项 **83 项**、全量 Flutter **656 项**通过（3 分 02 秒），静态分析零问题；Rust FFI lib **89 项通过、1 项既有在线测试 ignored**，含 12 项图片用例，host DLL 构建成功；iOS 主机静态配置 **6 项**通过。11 项真实字体视觉 fixture、21 个 Dart 文件与 Rust 图片模块格式检查通过，**21 张 Noto Sans SC / Material Icons 主机截图已复核**。验证基线为 `e57080b` 加本次功能；Rust 使用核对过的暂存快照，未混入其他工作区改动。Android ARM64 Rust release 库及 **debug APK 构建成功**（NDK 29.0.14206865），APK 内 AArch64 与 `baka_wallpaper` 导出通过检查，归档歌词 renderer 保持关闭；既有 package_info_plus KGP 迁移提示保留。

接续复核新增两项偏好恢复回归，覆盖桌面与启动图：修复前 **9 项通过、1 项失败**，复现缺失/非法 `asset` 误清理原图标副本；修复后定向和全量均通过。原始日志保留在 `artifacts/appearance-polish/resume/`。上轮 Rust 编译随会话中断，未视为测试完成；上轮截图曾与全量测试争用 SQLite DLL，串行复跑通过。本轮临时目录使用 D 盘忽略目录，避免 C 盘空间不足影响检查。

前置实现的历史验证：`78d2205` 加功能的隔离快照中，专项 81 项、Flutter 全量 650 项、Rust lib 83 项（1 项 ignored）、6 项 iOS 静态检查通过，Android ARM64 Rust release 库及 debug APK 构建成功（NDK 29.0.14206865）。首轮全量出现 1 项既有 `lazy_plugin_bridge_test` 30 秒超时（其余 649 项通过），单独重试后全量 650 项通过，超时根因未判定；首轮交叉构建遗漏子目录 linker 配置，明确 NDK linker 后通过。fake-async 图片/截图等待已修正。这些结果与失败/重试日志保留在 `artifacts/app-icon/`，与本次最终版本结果分开记录。构建物和本地证据均位于忽略目录。

干净工作区的复现入口如下。本轮为隔离无关改动，Rust 命令实际使用 `--manifest-path artifacts/appearance-polish/native/rust/Cargo.toml --target-dir rust/target`；Android 交叉构建显式指定 NDK linker/CC/AR，使用 `--locked -j 1`，随后执行 `flutter build apk --debug --target-platform android-arm64 --split-per-abi --no-pub`。快照核对、产物 SHA-256、ABI 检查、真实字体截图及全部日志保留在 `artifacts/appearance-polish/resume/`。

```powershell
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib --locked -j 1 -- --test-threads=1
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked -j 1
Copy-Item rust/target/debug/baka_ffi.dll baka_ffi.dll -Force
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 test/app_icon_settings_test.dart test/app_icon_ffi_test.dart test/app_icon_desktop_test.dart test/appearance_photo_picker_test.dart test/app_startup_logo_test.dart test/appearance_customization_test.dart test/appearance_test.dart test/wallpaper_redesign_test.dart test/wallpaper_preferences_test.dart test/wallpaper_ffi_test.dart test/localization_test.dart
python -m unittest discover -s scripts -p test_ios_shell.py -v
flutter test --no-pub --concurrency=1
scripts/build-arm64-v8a.bat debug
```

可选主机截图：向 `appearance_customization_test.dart` 传 `--dart-define=appIcon.screenshots=true`、`--dart-define=wallpaper.font=<FONT>`、`--dart-define=wallpaper.icons=<ICONS>`，三语/大字/横竖屏截图写入忽略目录 `artifacts/app-icon/`。这不是系统 Photos、桌面或 Apple 设备证据。

设备待验收：两项独立选图/冷启动、Photos 取消/云端/HEIC/Android 进程回收、多个桌面的确认/取消/更新/限流/入口启动、iPhone/iPad 的 Files 导出/取消/快捷指令主屏幕入口、系统原生开屏边界和真实字体/读屏。Apple 构建及静态 Rust 集成继续依赖既有 iOS 工作计划。


## 设置页体验优化（本提交）

- 三张卡片继续独立容纳所有操作；卡片标题统一左对齐，图标使用 80 dp 紧凑预览，与当前图片状态和用途说明并排展示。窄屏大字号时预览与说明上下排列，顶栏标题为返回按钮保留空间。移除反复解释存储方式的段落，图片裁剪与原照片保留提示紧邻选图入口。
- 用户界面使用“启动图案”，不显示 Flutter、原生开屏等实现术语；“壁纸遮罩/适配”对应“背景淡化/显示方式”。保留真实使用边界，不暗示原应用图标或最初的系统启动画面已替换。
- iOS 选图/恢复默认后提示导出，Android 提示添加或更新；照片权限说明同步使用用户文案。简体、繁体与英文同步，繁中/英文统一使用主屏幕用词，清理 20 条已停用的翻译键。错误与取消仍保留原设置。
- 本轮不调整顶栏透明度，不新增壁纸覆盖页面、透明输入框或面板主题。验证结果见 `IOS_STATUS.md` 的本次界面优化条目，截图与日志在忽略目录 `artifacts/appearance-polish/`（截图原始输出在 `artifacts/app-icon/`）。

## 后续方案（待实施）

建议按 A → B → C 渐进实施，而非一次开放全部颜色选项。

| 方案 | 内容 | 适用取舍 |
| --- | --- | --- |
| A · 轻透壁纸（优先） | 降低壁纸模式顶栏的主题底色叠加；播放队列、导入歌单、通过 ID 播放页复用共享壁纸。保留高对比度下实心表面。 | 最贴近当前诉求，保持现有设置数量；先验证明暗壁纸、滚动、键盘、横屏与路由切换。 |
| B · 协调表单与面板 | 在 A 上统一输入框、对话框、底部面板和选择器的主题色与半透明表面，覆盖新建歌单、WebDAV。输入焦点、错误提示和选中态保留明确边界。 | 改善全局一致性；不是所有控件一律全透明，避免照片背景影响表单阅读。 |
| C · 个性化外观 | 在壁纸卡片内增加“清晰 / 轻透 / 自定义”预设；高级选项再展开顶栏、卡片、输入框和面板的不透明度，可选壁纸取色、实时预览及单项/整体恢复默认。 | 自由度最高，需版本化偏好、迁移、默认值和对比度约束，避免与主题种子色设置相互覆盖。 |

参考了本地 MusicFree 的 `src/pages/setCustomTheme/body.tsx`（选图取色、模糊、不透明度与语义颜色编辑）、`src/components/base/pageBackground.tsx`（共用背景层）及 `src/core/theme.ts`（主题表面颜色）。借鉴分层设置与预览，不搬入 React Native/JS 实现。若进入 C，图片分析、取色及数值约束优先放 Rust，Flutter 继续负责控件、绘制与交互。A/B/C 均为方案，不代表已接入或设备验证通过。
