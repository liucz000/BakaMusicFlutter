# Plugin Order and Search

## Registry

- Installed order is persisted in the existing `plugins.sources.v1` array.
- Rust owns enabled-registry order; catalog and platform enumeration retain it.
- `baka_reorder_plugins` validates a complete permutation without reloading JS
  contexts. Dart persistence failures restore the previous runtime order.
- Native and LX sections reorder their own occupied slots; disabled entries keep
  their slots. Re-importing/updating a plugin replaces it in place.
- Dragging is the only reorder control. Drop synchronously publishes the new
  order using retained catalog objects; persistence runs in the background.
  Success emits no second catalog notification or loading indicator. Failure
  restores the previous UI/native order and displays an error.
- Search platform tabs, the unchanged home dropdown and quality fallback consume
  the same ordered bridge registry.

## Search Selection

- The primary tab is media type; the secondary scrolling tab lists only the
  platforms supporting that type, in registry order.
- Compact headers use a platform-only menu whenever the media-type tabs are
  visible. The menu also offers types when the keyboard hides the tab row;
  cover and lyric pickers remain platform-only in both layouts.
- Preserve the current platform when supported. Otherwise use the first matching
  platform; an empty match leaves the type selected and shows an empty state.
- Missing `supportedSearchType` means unrestricted types; an explicit empty list
  means none, matching BakaMusic. `musicSheet` maps to the sheet tab.
- `search.selection.v1` stores the type and stable plugin ID. New keywords,
  history/hot-search submissions and page recreation retain the combination.
- Request generations prevent an old type/platform response from replacing the
  active results. Flutter owns tab gestures, presentation and preference storage;
  no additional JS application framework is introduced.

### Compact-menu validation (2026-09-13)

- Windows host: Flutter 3.47.2 / Dart 3.13.2.
- `flutter analyze --no-pub lib/features/search/search_page.dart test/search_selection_test.dart`: no issues.
- `flutter test --no-pub --concurrency=1 test/search_selection_test.dart test/search_page_test.dart`: 16 passed. New regressions cover platform-only menus at 568x320, 844x390 and 1280x800, type/provider changes, empty providers, keyboard layout and rotation with retained selection. The three size cases reproduced duplicate type entries before this fix.
- `flutter test --no-pub --concurrency=1 test/search_landscape_test.dart test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`: 27 passed, 2 failed. The folding case is missing `navigation-rail-1` at `search_landscape_test.dart:249`; the secondary-navigation case finds no entry at `secondary_navigation_test.dart:114`.
- Both failures also reproduce in an isolated, unmodified `8bbcbf6` source snapshot using the same SDK/native library, with `flutter test --no-pub --concurrency=1 test/search_landscape_test.dart test/secondary_navigation_test.dart --name 'folding preserves shell search|production shell uses retained transitions'`. They remain outside this menu fix.
- These are host checks, not device validation.

### Lyrics-only providers (2026-09-13)

- The lyric picker includes plugins exporting both `search` and `getLyric` and
  declaring either `lyric` or music search. Explicit lyric support uses the
  `lyric` search argument; legacy music providers continue to receive `music`.
- A provider declaring only `lyric` stays out of ordinary music and cover search.
- Lyric source selection uses `search.lyricSelection.v1`, independently of the
  ordinary search selection. Selection validates lyrics and does not play audio.
- Returned lyric documents continue through the existing Rust parser, including
  TTML; this change adds source discovery/routing rather than a new lyric parser.

#### Host validation for this change

- Windows host: Flutter 3.47.2 / Dart 3.13.2.
- `flutter analyze --no-pub lib/services/plugin_discovery.dart lib/features/search/search_page.dart test/search_selection_test.dart`: no issues.
- `flutter test --no-pub --concurrency=1 test/search_selection_test.dart test/search_page_test.dart`: 12 passed, including lyric-only capability filtering, portrait/landscape routing, legacy music providers and independent selection persistence.
- `flutter test --no-pub --concurrency=1 test/app_page_transitions_test.dart test/secondary_navigation_test.dart test/adaptive_detail_workspace_transition_test.dart`: 23 passed.
- Extended `test/search_landscape_test.dart`: 5 passed; the folding case fails at
  line 249 because `navigation-rail-1` is absent. The same focused failure was
  reproduced in a pristine `319bf10` source snapshot with the same SDK/native
  library; it remains outside this lyric-search change.
- These are host checks, not device or full application release validation.

## Verification

- Rust registry permutation and invalid-input tests.
- Real FFI persistence, disabled-slot, update-position and runtime-state tests.
- Widget drag test, type-first filtering, repeated query and page restoration,
  active-platform removal and reorder tests.
- Search layout tests at 320 and 900 pixels with enlarged text and long history.
- Android arm64/x86_64 native libraries and debug APK rebuilt.

## 2026-09-09 音质选择与下载

- 参考桌面端 `renderer/utils/music-quality.ts`、`music-quality-metadata.ts`
  与 `shared/plugin-manager/main/plugin-methods.ts`。
- 新增 Rust `quality_request`：获取详情、保留歌曲身份与源 hash、合并音质信息，
  读取 `qualities`/`source`，兼容 `qualitys`、`filesize`、`fileSize`、`size_bytes`。
  数字与数字字符串按字节格式化；带单位字符串保留；未知大小明确显示未知。
- 播放和下载复用 `TrackQualityPicker`，音质名称左对齐、大小右对齐，
  无前置图标和勾选图标；选中项用底色/文字区分，支持滚动、加载与失败重试。
- 下载入口先选音质再入队；`requestedQuality` 持久化，重试/恢复保留选择。
  显式下载选择仅解析该档，不执行播放器的自动降级或跨源替代。
  旧队列中没有该字段的任务保留原自动选优行为。
- 已有同曲任务继续沿用原去重规则，不重复入队；取消面板不创建任务。
- 覆盖 Rust 元数据测试、Flutter 面板交互/无图标测试、任务序列化测试，
  以及真实 DLL + 本地 HTTP 下载测试（确认实际传入所选音质、失败不降级、
  播放偏好不变）。Android 双 ABI 原生库已重建；真机视觉与在线源仍需验收。
