# 多语言

## 用户行为

- 首次启动默认跟随系统；设置 → 外观 → 语言，可选择跟随系统、简体中文、繁體中文、English。
- `zh-Hans`、大陆/新加坡中文匹配简中；`zh-Hant`、台湾/香港/澳门中文匹配繁中。显式 script 优先于地区。
- 按系统首选语言列表依次匹配；全部不支持时使用英语。
- 手动选择保存在 `app.language.v1`，下次启动恢复；跟随系统时响应运行中的系统语言变化。
- 切换语言不重建导航栈、不重置保留页面，不改变播放队列、输入内容或用户设置值。

## 实现与边界

- Flutter 负责界面文案。Rust 的歌词解析、修复、时间轴和业务算法保持原有职责。
- `lib/l10n/app_locale.dart` 负责匹配、持久化及系统语言监听。主应用、启动/错误页、独立桌面歌词引擎都配置了 Flutter 的 Material、Cupertino 和 Widgets 本地化代理。
- 系统文本选择工具栏使用 SDK 翻译，不自行覆盖复制、剪切、粘贴、全选等交互。
- 文案采用简中原文作为稳定键，`en.json`、`zh_Hant.json` 为翻译目录。`strings.dart` 不依赖 Flutter，可供服务适配器同步使用；生成的静态目录不依赖运行时文件读取或网络翻译。
- 含文案的 widget 在 `build` 中调用 `AppLocale.watch(context)`，建立 Flutter Localizations 依赖，保证保留页面和 const 子组件在语言变化后刷新。新增组件也应遵循这一规则。
- `tr('共 {0} 首', [count])` 采用单次占位替换；参数不会再次被当作模板解释。文件命名中的 `{title}` 等业务变量保留原样。
- 桌面歌词通过现有 snapshot 通道同步语言，语言变化也使布局测量缓存失效。媒体通知按钮在语言变化时刷新；Android 分享选择器接收本地化标题。
- 歌曲名、歌词正文、插件内容、复制载荷、存储/协议标识、用户创建的名称及外部原始诊断不翻译。已经记录的错误保留发生时文案。由操作系统提供的文件选择器、权限页面和通知渠道等界面仍受系统控制；Android 通知渠道名称在初始化时设置。
- iOS `CFBundleLocalizations` 声明三种语言。Windows 上的 iOS 风格 widget 测试不是 Apple 编译、模拟器或真机证据；相关状态见 [IOS_STATUS.md](IOS_STATUS.md)。

## 更新与检查

1. 为固定界面文本调用 `tr`，不要翻译业务标识，也不要使用翻译后的文本作为业务判断条件。
2. 同时更新两份 JSON，保持键与占位符一致；繁中需要校对术语，而非仅替换字形。
3. 运行：

   ```text
   dart run tool/generate_localizations.dart
   dart format lib/l10n/catalog.dart
   flutter analyze --no-pub
   flutter test
   python -m unittest discover -s scripts -p test_ios_shell.py -v
   ```

`test/localization_test.dart` 检查目录与生成文件一致、静态调用键覆盖、占位符、语言匹配、持久化、损坏配置、快速连续切换、保留状态、系统变更、六组 Android/iOS 风格选择工具栏及设置卡片下拉交互。

发布前仍需在实际 Android/iOS 设备上检查长英文布局、大字体、系统选择菜单、桌面歌词和重启恢复。
