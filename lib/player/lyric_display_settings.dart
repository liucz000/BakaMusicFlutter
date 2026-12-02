import 'package:baka_music/l10n/app_locale.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class LyricDisplayOptions {
  static const minFontSize = 16.0;
  static const maxFontSize = 36.0;
  static const defaultFontSize = 23.0;

  const LyricDisplayOptions({
    this.fontSize = defaultFontSize,
    this.alignment,
    this.translation = true,
    this.romaji = true,
  });

  final double fontSize;
  final TextAlign? alignment;
  final bool translation;
  final bool romaji;
  double get scale => fontSize / defaultFontSize;

  LyricDisplayOptions copyWith({
    double? fontSize,
    TextAlign? alignment,
    bool resetAlignment = false,
    bool? translation,
    bool? romaji,
  }) => LyricDisplayOptions(
    fontSize: fontSize ?? this.fontSize,
    alignment: resetAlignment ? null : alignment ?? this.alignment,
    translation: translation ?? this.translation,
    romaji: romaji ?? this.romaji,
  );

  static const key = 'player.lyricDisplay.v1';
  static Future<LyricDisplayOptions> restore() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final json =
          jsonDecode(prefs.getString(key) ?? '{}') as Map<String, dynamic>;
      final size = json['size'];
      return LyricDisplayOptions(
        fontSize: size is num && size.isFinite
            ? size.toDouble().clamp(minFontSize, maxFontSize)
            : defaultFontSize,
        alignment: switch (json['alignment']) {
          'left' => TextAlign.left,
          'center' => TextAlign.center,
          'right' => TextAlign.right,
          _ => null,
        },
        translation: json['translation'] is bool
            ? json['translation'] as bool
            : true,
        romaji: json['romaji'] is bool ? json['romaji'] as bool : true,
      );
    } catch (_) {
      return const LyricDisplayOptions();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
      key,
      jsonEncode({
        'size': fontSize,
        'alignment': alignment?.name,
        'translation': translation,
        'romaji': romaji,
      }),
    )) {
      throw StateError('Could not save lyric display settings');
    }
  }
}

class LyricDisplayPanel extends StatelessWidget {
  const LyricDisplayPanel({
    super.key,
    required this.options,
    required this.onChanged,
    required this.hasTranslation,
    required this.hasRomaji,
    this.onClose,
    this.footer,
  });
  final LyricDisplayOptions options;
  final ValueChanged<LyricDisplayOptions> onChanged;
  final bool hasTranslation;
  final bool hasRomaji;
  final VoidCallback? onClose;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('歌词显示'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (onClose != null)
                    IconButton.filledTonal(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: onClose,
                    ),
                ],
              ),
            ),
            _LyricSettingsSection(
              title: tr('字号'),
              trailing: Text(
                '${options.fontSize.round()}',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  Semantics(
                    label: tr('排版预览'),
                    child: ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            tr('让音乐，自然流动'),
                            textAlign: options.alignment ?? TextAlign.left,
                            style: TextStyle(
                              fontSize: options.fontSize,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            tr('与你，轻声合唱'),
                            textAlign: options.alignment ?? TextAlign.right,
                            style: TextStyle(
                              fontSize: options.fontSize,
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Slider(
                    key: const ValueKey('lyric-font-size'),
                    value: options.fontSize,
                    min: LyricDisplayOptions.minFontSize,
                    max: LyricDisplayOptions.maxFontSize,
                    divisions:
                        (LyricDisplayOptions.maxFontSize -
                                LyricDisplayOptions.minFontSize)
                            .round(),
                    label: '${options.fontSize.round()}',
                    semanticFormatterCallback: (value) => '${value.round()}',
                    onChanged: (value) =>
                        onChanged(options.copyWith(fontSize: value)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _LyricSettingsSection(
              title: tr('对齐方式'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns =
                          constraints.maxWidth >= 230 &&
                              MediaQuery.textScalerOf(context).scale(14) <= 21
                          ? 2
                          : 1;
                      return Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final alignment in [
                            null,
                            TextAlign.left,
                            TextAlign.center,
                            TextAlign.right,
                          ])
                            SizedBox(
                              width:
                                  (constraints.maxWidth - (columns - 1) * 8) /
                                  columns,
                              child: _alignmentButton(context, alignment),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    options.alignment == null
                        ? tr('跟随歌词布局，保留对唱左右分布')
                        : tr('所有歌词统一对齐；选择自动可恢复对唱布局'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _LyricSettingsSection(
              title: tr('辅助歌词'),
              child: Column(
                children: [
                  const SizedBox(height: 4),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('翻译')),
                    subtitle: hasTranslation ? null : Text(tr('当前歌曲暂无翻译')),
                    value: options.translation,
                    onChanged: (value) =>
                        onChanged(options.copyWith(translation: value)),
                  ),
                  Divider(
                    height: 1,
                    color: colors.outlineVariant.withValues(alpha: .5),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('罗马音')),
                    subtitle: hasRomaji ? null : Text(tr('当前歌曲暂无音译')),
                    value: options.romaji,
                    onChanged: (value) =>
                        onChanged(options.copyWith(romaji: value)),
                  ),
                ],
              ),
            ),
            if (footer != null) ...[
              const SizedBox(height: 12),
              _LyricSettingsSection(child: footer!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _alignmentButton(BuildContext context, TextAlign? alignment) {
    final selected = options.alignment == alignment;
    final colors = Theme.of(context).colorScheme;
    final label = tr(switch (alignment) {
      TextAlign.left => '左对齐',
      TextAlign.center => '居中',
      TextAlign.right => '右对齐',
      _ => '自动',
    });
    return MergeSemantics(
      key: ValueKey('lyric-alignment-${alignment?.name ?? 'auto'}'),
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: selected
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
            backgroundColor: selected
                ? colors.primaryContainer
                : colors.surface,
            side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            minimumSize: const Size(0, 52),
            textStyle: Theme.of(context).textTheme.labelLarge
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          onPressed: () {
            if (!selected) {
              onChanged(
                options.copyWith(
                  alignment: alignment,
                  resetAlignment: alignment == null,
                ),
              );
            }
          },
          child: Row(
            children: [
              Icon(switch (alignment) {
                TextAlign.left => Icons.format_align_left,
                TextAlign.center => Icons.format_align_center,
                TextAlign.right => Icons.format_align_right,
                _ => Icons.swap_horiz_rounded,
              }, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(label)),
              if (selected) ...[
                const SizedBox(width: 4),
                const Icon(Icons.check_circle_rounded, size: 16),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LyricSettingsSection extends StatelessWidget {
  const _LyricSettingsSection({this.title, this.trailing, required this.child});

  final String? title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title!,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            child,
          ],
        ),
      ),
    );
  }
}
