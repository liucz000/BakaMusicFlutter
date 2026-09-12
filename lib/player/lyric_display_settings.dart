import 'package:baka_music/l10n/app_locale.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class LyricDisplayOptions {
  const LyricDisplayOptions({
    this.fontSize = 28,
    this.alignment,
    this.translation = true,
    this.romaji = true,
  });

  final double fontSize;
  final TextAlign? alignment;
  final bool translation;
  final bool romaji;
  double get scale => fontSize / 28;

  LyricDisplayOptions copyWith({
    double? fontSize,
    TextAlign? alignment,
    bool? translation,
    bool? romaji,
  }) => LyricDisplayOptions(
    fontSize: fontSize ?? this.fontSize,
    alignment: alignment ?? this.alignment,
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
            ? size.toDouble().clamp(18, 40)
            : 28,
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
    this.showLyrics,
    this.onVisibilityChanged,
  });
  final LyricDisplayOptions options;
  final ValueChanged<LyricDisplayOptions> onChanged;
  final bool hasTranslation;
  final bool hasRomaji;
  final bool? showLyrics;
  final ValueChanged<bool>? onVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr("歌词显示"),
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            if (showLyrics != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr("显示歌词")),
                value: showLyrics!,
                onChanged: onVisibilityChanged,
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: Text(tr("字号"))),
                Text('${options.fontSize.round()}'),
              ],
            ),
            Slider(
              value: options.fontSize,
              min: 18,
              max: 40,
              divisions: 22,
              label: '${options.fontSize.round()}',
              onChanged: (value) =>
                  onChanged(options.copyWith(fontSize: value)),
            ),
            const Divider(),
            const SizedBox(height: 8),
            SegmentedButton<TextAlign>(
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              segments: [
                ButtonSegment(
                  value: TextAlign.left,
                  icon: Icon(Icons.format_align_left),
                  tooltip: tr("左对齐"),
                ),
                ButtonSegment(
                  value: TextAlign.center,
                  icon: Icon(Icons.format_align_center),
                  tooltip: tr("居中"),
                ),
                ButtonSegment(
                  value: TextAlign.right,
                  icon: Icon(Icons.format_align_right),
                  tooltip: tr("右对齐"),
                ),
              ],
              selected: {if (options.alignment != null) options.alignment!},
              onSelectionChanged: (values) {
                if (values.isNotEmpty) {
                  onChanged(options.copyWith(alignment: values.first));
                }
              },
            ),
            const SizedBox(height: 8),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr("翻译")),
              subtitle: hasTranslation ? null : Text(tr("本曲暂无")),
              value: options.translation,
              onChanged: (value) =>
                  onChanged(options.copyWith(translation: value)),
            ),
            const Divider(height: 1),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr("罗马音")),
              subtitle: hasRomaji ? null : Text(tr("本曲暂无")),
              value: options.romaji,
              onChanged: (value) => onChanged(options.copyWith(romaji: value)),
            ),
          ],
        ),
      ),
    );
  }
}
