import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../rust/wallpaper.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/wallpaper/wallpaper_settings.dart';
import 'compact_dropdown_preference.dart';

/// Kept inside AppearancePreferences' shared card, including preview, status
/// and every action. The native system picker needs no broad photo permission.
class WallpaperPreferences extends StatefulWidget {
  const WallpaperPreferences({super.key, this.settings, this.pickImage});

  final WallpaperSettings? settings;
  final Future<String?> Function()? pickImage;

  @override
  State<WallpaperPreferences> createState() => _WallpaperPreferencesState();
}

class _WallpaperPreferencesState extends State<WallpaperPreferences> {
  WallpaperSettings get _settings =>
      widget.settings ?? WallpaperSettings.instance;
  bool _busy = false;
  String? _error;
  double? _blur;
  double? _scrim;

  static Future<String?> _pickImage() async => (await openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        label: tr('壁纸图片'),
        extensions: const ['jpg', 'jpeg', 'png', 'webp'],
        mimeTypes: const ['image/jpeg', 'image/png', 'image/webp'],
        uniformTypeIdentifiers: const [
          'public.jpeg',
          'public.png',
          'org.webmproject.webp',
        ],
      ),
    ],
  ))?.path;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch (error) {
          WallpaperException(code: 'wallpaper_size') =>
            '图片过大，请选择 20 MB、3200 万像素以内的图片',
          WallpaperException(code: 'wallpaper_format' || 'wallpaper_decode') =>
            '图片格式或内容异常，请选择有效的 JPG、PNG 或 WebP 图片',
          _ => '壁纸保存失败，原设置已保留，请重试',
        };
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _blur = null;
          _scrim = null;
        });
      }
    }
  }

  Future<void> _choose() => _run(() async {
    final path = await (widget.pickImage ?? _pickImage)();
    if (path == null) return; // System cancellation leaves all state untouched.
    await _settings.importImage(path);
  });

  Future<void> _saveAdjustments() {
    final blur = _blur;
    final scrim = _scrim;
    return _run(() => _settings.adjust(blur: blur, scrim: scrim));
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    return ValueListenableBuilder<WallpaperState>(
      valueListenable: _settings,
      builder: (context, state, _) {
        final options = state.options;
        final preview = options.copyWith(blur: _blur, scrim: _scrim);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MiuixArrowPreference(
              key: const ValueKey('wallpaper-picker'),
              title: tr('自定义主题壁纸'),
              summary: _busy
                  ? tr('正在处理壁纸…')
                  : options.asset == null
                  ? tr('选择 JPG、PNG 或 WebP 图片')
                  : tr('更换图片 · 已保存应用内副本'),
              startAction: const Icon(Icons.wallpaper_rounded),
              enabled: !_busy,
              onClick: _choose,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                tr('用于首页、搜索、音乐库和设置；播放、歌词及详情页保持原有背景。'),
                style: theme.textStyles.footnote1.copyWith(
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ),
            ),
            if (options.asset != null) ...[
              MiuixSwitchPreference(
                title: tr('启用壁纸'),
                summary: tr('关闭后保留图片与调节，随时重新开启'),
                value: options.enabled,
                enabled: !_busy && !state.missing,
                onChanged: (enabled) =>
                    _run(() => _settings.adjust(enabled: enabled)),
              ),
              if (state.missing)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Text(
                    tr('壁纸文件已丢失，请重新选择图片'),
                    style: theme.textStyles.body2.copyWith(
                      color: theme.colors.error,
                    ),
                  ),
                )
              else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Semantics(
                    label: tr('壁纸预览'),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: WallpaperImage(
                              imagePath: state.imagePath,
                              options: preview,
                              imageRevision: state.imageRevision,
                            ),
                          ),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 200),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    tr('壁纸预览'),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textStyles.title3.copyWith(
                                      color: theme.colors.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 56),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: theme.colors.surfaceContainer,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.music_note_rounded,
                                            color: theme.colors.primary,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              tr('音乐库'),
                                              style: theme.textStyles.body2
                                                  .copyWith(
                                                    color:
                                                        theme.colors.onSurface,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                MiuixSliderPreference(
                  key: const ValueKey('wallpaper-blur'),
                  title: tr('壁纸模糊'),
                  summary: tr('预览随拖动更新，松手保存'),
                  value: preview.blur,
                  valueText: '${preview.blur.round()}',
                  max: WallpaperOptions.maxBlur,
                  steps: 23,
                  enabled: !_busy,
                  onValueChange: (value) => setState(() => _blur = value),
                  onValueChangeFinished: _saveAdjustments,
                ),
                MiuixSliderPreference(
                  key: const ValueKey('wallpaper-scrim-control'),
                  title: tr('壁纸遮罩'),
                  summary: tr('跟随主题明暗，数值越大文字越清晰'),
                  value: preview.scrim,
                  valueText: '${(preview.scrim * 100).round()}%',
                  min: WallpaperOptions.minScrim,
                  max: WallpaperOptions.maxScrim,
                  enabled: !_busy,
                  onValueChange: (value) => setState(() => _scrim = value),
                  onValueChangeFinished: _saveAdjustments,
                ),
                CompactDropdownPreference(
                  title: tr('壁纸适配'),
                  summary: options.fit == WallpaperFit.cover
                      ? tr('铺满背景，超出部分居中裁剪')
                      : tr('保留完整图片，空白处使用主题底色'),
                  valueLabel: options.fit == WallpaperFit.cover
                      ? tr('裁剪')
                      : tr('完整'),
                  enabled: !_busy,
                  items: [
                    MiuixDropdownItem(
                      text: tr('居中裁剪'),
                      selected: options.fit == WallpaperFit.cover,
                      onClick: () =>
                          _run(() => _settings.adjust(fit: WallpaperFit.cover)),
                    ),
                    MiuixDropdownItem(
                      text: tr('完整显示'),
                      selected: options.fit == WallpaperFit.contain,
                      onClick: () => _run(
                        () => _settings.adjust(fit: WallpaperFit.contain),
                      ),
                    ),
                  ],
                ),
              ],
              MiuixArrowPreference(
                key: const ValueKey('wallpaper-remove'),
                title: tr('移除壁纸'),
                summary: tr('只删除应用内副本，原图片保持不变'),
                enabled: !_busy,
                onClick: () => _run(_settings.remove),
              ),
            ],
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Text(
                    tr(_error!),
                    style: theme.textStyles.body2.copyWith(
                      color: theme.colors.error,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
