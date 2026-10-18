# 自定义主题壁纸

## 使用与范围

入口：**设置 → 外观 → 图标与壁纸 → 自定义壁纸卡片**。外观卡片合并为一个入口；二级页面包含桌面图标、启动图案、壁纸三个独立设置区。壁纸的选图、预览、开关、调节和移除全部留在自己的共享卡片内，两种图标的变更不影响壁纸。图标范围见 [图标与启动屏](APPEARANCE_CUSTOMIZATION.md)。

- 移动端打开系统照片选择器（Android Photo Picker / iOS 照片库），桌面使用图片文件选择器；支持 JPG/JPEG、PNG 或 WebP；取消保持原设置。导入成功自动启用，替换失败保留当前图片。
- 主页面共用一张固定背景：**首页、搜索、音乐库、设置**，包括底部导航/侧栏所在的壳层。切换页面时背景不随页面滑动。
- 横屏/宽窗侧栏直接透出共用壁纸，不叠加通栏矩形底色；只在当前导航按钮上保留局部圆角选中表面（45% 不透明度，高对比度实心）。四个入口在可用高度内上下对齐、等距分布，大字超出时仍可滚动。
- 播放/歌词继续使用专辑氛围背景；图标与壁纸二级页显示当前壁纸；MV、详情及其他二级页面继续使用原有背景。壁纸范围内的共享卡片、首页榜单、搜索框及历史条目使用 45% 不透明度的主题表面，顶栏使用 22%；系统高对比度恢复实心表面。底栏、菜单和弹窗保持原样。这避免改变歌曲内容的视觉语义及长列表/表单阅读体验。
- 支持 0–24 的模糊、45%–90% 的主题底色遮罩（默认 72%）、居中裁剪或完整显示。拖动时更新小预览，松手保存；主背景随后应用。深浅色及莫奈模式保持独立，图片不自动改写主题种子色；系统高对比度下遮罩至少 90%。
- **关闭**保留图片与调节；**移除**仅删除应用内副本，原图不变。重新开启无需再次访问原图。

这是静态主题背景，不增加动画定时器。单个背景层位于保留式导航之外，忽略触摸和读屏；模糊仅作用于图片，不模糊文字、歌词或控件。

### 横竖屏适配（2026-10-18）

完整显示保留原图比例，并在后方使用同图居中裁剪、至少 24 sigma 模糊的全幅衬底，避免竖图在横屏中形成两侧大块纯色留白。居中裁剪模式保持原行为；不改动已保存的显示方式、模糊或遮罩偏好。衬底与原图共享解码缓存，统一应用主题遮罩和高对比度策略，设置预览与主背景使用同一实现。

主机像素回归覆盖深浅色、两种显示方式，以及竖屏→横屏→竖屏的四边和中心合成；不作为 Android/iOS 真机效果或 GPU 性能证明。

本提交验证（Windows，`D:\flutter`）：`theme_wallpaper_test.dart` 9 项、壁纸设置/偏好/壳层/重构与三组导航回归 65 项、`localization_test.dart` 14 项全部通过。改动的渲染、设置和测试文件定向 analyze 无问题；全量 `flutter analyze --no-pub` 返回 7 条 `third_party/just_audio/lib/just_audio.dart` 既有 `use_super_parameters` info，未改动第三方代码。Android 真机横屏观感和性能待复核。

## 架构与资源生命周期

| 层 | 职责 |
| --- | --- |
| `appearance_photo_picker.dart` | `image_picker` 移动端照片库，关闭完整元数据请求；Android 启用 Photo Picker，打开前持久化壁纸/启动图/桌面图标用途，启动时按用途分发恢复结果。未关联的数据不自动成为壁纸；桌面保留 `file_selector` 类型过滤。iOS 声明照片用途，无新增相机/麦克风/全盘权限 |
| `rust/crates/baka-ffi/src/wallpaper.rs` | 图片内容识别/校验、EXIF 方向、缩放、PNG 编码、原子发布、受限清理 |
| `lib/rust/wallpaper.dart` | 在 worker isolate 调用独立 `baka_wallpaper` ABI，使用统一平台加载器，不需要创建插件引擎 |
| `lib/ui/wallpaper/wallpaper_settings.dart` | 串行 UI 偏好事务、重启恢复、失败保留、图片运行时版本 |
| `lib/ui/wallpaper/theme_wallpaper.dart` | 共享图片解码缓存、局部滤镜/主题遮罩、固定背景、路由范围 |
| `lib/features/settings/wallpaper_preferences.dart` | 图标与壁纸二级页的壁纸卡片：选图与即时预览控件、错误/缺失状态、三语文案 |

输入限额：20 MiB、3200 万像素、单边 16384 像素；另设解码资源预算。超限或损坏图片在发布之前报错。JPEG/PNG/WebP 根据实际内容识别，不依赖扩展名；动图取首帧。输出为最长边不超过 2048 的 8-bit RGBA PNG，小图不放大，保留透明度和原始宽高比，去除源 EXIF/GPS 等元数据。

资源位于 **Application Support/wallpapers/**，名称为 `wallpaper-<SHA-256>.png`。偏好键 `appearance.wallpaper.v1` 只保存资源名、启用状态、模糊、遮罩与适配方式，不保存来源路径或安装容器绝对路径。

导入顺序：

1. Rust 限量读取、解码/缩放，在目标目录写临时文件并原子发布。
2. 持久化新偏好成功后再切换 UI；写入失败保留旧状态并清理未提交副本。
3. 仅清理该目录内与命名规则精确匹配的未引用普通文件，不递归、不跟随符号链接、不删除用户原图。
4. 清理失败不撤销已保存的设置，下次恢复重试。缺失文件/异常读取使用主题纯色；同图重新导入产生新的运行时缓存版本，刷新失败的旧图片流。

偏好文件损坏不阻断启动。背景开关或调节不更改页面 key/挂载结构，保留查询、滚动位置与播放状态。图片层和小预览使用同一缓存键，解码已缩小的应用内副本，不直接解码原始大图。

## 验证

Windows 主机，Flutter 3.47.2 / Dart 3.13.2 / Rust 1.93.1。验证结果同步记录在 [iOS 状态](IOS_STATUS.md#本次共用主题壁纸2026-09-12)。

初版（`2443c2f`）：Flutter 全量 **508 项通过**；Rust FFI lib **80 项通过、1 项 live provider 忽略**，其中壁纸原生测试 9 项；静态分析零问题。Android ARM64 Rust release 库与 debug APK 构建通过，并确认 `baka_wallpaper` 导出；保留既有 package_info_plus KGP 迁移提示。15 项带主机字体的界面测试与截图复核通过。

```powershell
cargo test --manifest-path rust/Cargo.toml -p baka-ffi --lib --locked -j 1 -- --test-threads=1
cargo build --manifest-path rust/Cargo.toml -p baka-ffi --locked -j 1
Copy-Item rust/target/debug/baka_ffi.dll baka_ffi.dll -Force
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --concurrency=1 test/wallpaper_settings_test.dart test/wallpaper_ffi_test.dart test/theme_wallpaper_test.dart test/wallpaper_preferences_test.dart test/wallpaper_shell_test.dart test/appearance_test.dart test/production_ffi_surface_test.dart test/localization_test.dart
flutter test --no-pub --concurrency=1
scripts/build-arm64-v8a.bat debug
```

覆盖：PNG/JPEG/WebP、方向/透明度、尺寸上限/伪造大图头、损坏输入、原子文件、路径与清理边界；真实 DLL/worker 调用、中文路径、安装容器变化；保存失败/取消/并发/关闭/移除/重启；图片合成、同图失败缓存刷新、三语 × 2 倍文字 × 320/568/844 dp 视口；真实四页壳层和搜索状态/旋转；既有主题与本地化回归。

可选的主机视觉 QA（按本机字体路径传参；测试专用，不打包字体）：

```powershell
flutter test --no-pub --concurrency=1 test/wallpaper_preferences_test.dart test/wallpaper_shell_test.dart --dart-define=wallpaper.screenshotDirectory=artifacts/wallpaper --dart-define=wallpaper.font=C:/Windows/Fonts/msyh.ttc --dart-define=wallpaper.icons=D:/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf
```

截图及日志位于忽略目录 `artifacts/wallpaper/`。主机截图用于检查排版/合成，不代表 Android/iOS 字体、触摸、性能或系统选择器实测。

## 平台与迁移边界

- 新增原生符号 `baka_wallpaper`，运行新版 Dart 代码前须同步构建/打包 Rust 库，仅热重载 Flutter 不足以更新 ABI。生产仍不启用 `native-lyric-renderer`。
- Android/iOS 的选择器接入由官方插件提供；真实系统 UI、云端文件提供器、低内存/后台返回需设备验收。当前 iOS 静态集成/Apple 编译仍待执行，Files/iPad 和真机效果仍待验证，不据 Windows 结果宣称 iOS 已交付。
- 现有 v3 歌单备份不包含本地壁纸。卸载或变更安装身份后，重新选择原图；完整迁移包、免费账户签名/续签限制及其他 iOS parity 工作继续按原计划推进。

## 2026-09-12 体验重构验证

- 本提交：入口/独立导航、卡片范围、深浅色/高对比度、照片库参数/取消/Android 恢复、主壳层表面与页面状态保留纳入回归。
- 照片选择平台行为依据 [Flutter image_picker 文档](https://pub.dev/packages/image_picker)。旧 Android 若系统无 Photo Picker 提供者，其系统回退界面由插件与系统决定。
- 原生图片校验与处理仍在 Rust，没有迁移到 Dart/JS。iOS HEIC 实际输入和系统转换、照片权限体验、Android 进程回收需真机验收；Windows 测试不作为设备证明。支持格式之外的输入保留原壁纸并显示错误。

- 最终主机结果：`flutter analyze --no-pub` 零问题；`flutter test --no-pub --concurrency=1` 540 项通过；iOS 配置 Python 检查 5 项通过；Android ARM64 debug APK 构建成功（既有 KGP 警告不影响构建）。
- 视觉 QA：`flutter test --no-pub --dart-define=wallpaper.font=C:/Windows/Fonts/NotoSansSC-VF.ttf --dart-define=wallpaper.icons=D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf --dart-define=wallpaper.screenshotDirectory=.git/wallpaper-qa test/wallpaper_shell_test.dart --concurrency=1`，8 张四页面横竖屏截图复核。字体路径按主机调整；截图为本地检查产物，不提交。
