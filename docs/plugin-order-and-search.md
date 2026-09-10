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
- Preserve the current platform when supported. Otherwise use the first matching
  platform; an empty match leaves the type selected and shows an empty state.
- Missing `supportedSearchType` means unrestricted types; an explicit empty list
  means none, matching BakaMusic. `musicSheet` maps to the sheet tab.
- `search.selection.v1` stores the type and stable plugin ID. New keywords,
  history/hot-search submissions and page recreation retain the combination.
- Request generations prevent an old type/platform response from replacing the
  active results. Flutter owns tab gestures, presentation and preference storage;
  no additional JS application framework is introduced.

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
