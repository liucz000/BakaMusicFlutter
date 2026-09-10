import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../ui/appearance.dart';

/// All appearance controls live in the same settings card.
class AppearancePreferences extends StatefulWidget {
  const AppearancePreferences({super.key, required this.onError});
  final VoidCallback onError;

  @override
  State<AppearancePreferences> createState() => _AppearancePreferencesState();
}

class _AppearancePreferencesState extends State<AppearancePreferences> {
  Color? _draft;
  MiuixColorSpace _space = MiuixColorSpace.hsv;
  bool _saving = false;

  Future<void> _save(
    AppearanceOptions Function(AppearanceOptions) change,
  ) async {
    try {
      await AppearanceSettings.instance.update(change);
    } catch (_) {
      if (mounted) widget.onError();
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<AppearanceOptions>(
    valueListenable: AppearanceSettings.instance,
    builder: (context, options, _) {
      final seeds = appearanceSeedColors.values.toList();
      final seedIndex = options.seed == null
          ? 0
          : seeds.indexOf(options.seed!) + 1;
      return BakaCard(
        insideMargin: EdgeInsets.zero,
        child: Column(
          children: [
            MiuixOverlayDropdownPreference(
              title: '主题模式',
              items: const [
                '跟随系统',
                '浅色',
                '深色',
                '莫奈 · 跟随系统',
                '莫奈 · 浅色',
                '莫奈 · 深色',
              ],
              selectedIndex: MiuixColorSchemeMode.values.indexOf(options.mode),
              onSelectedIndexChange: (index) => _save(
                (old) => old.copyWith(mode: MiuixColorSchemeMode.values[index]),
              ),
            ),
            if (options.monet) ...[
              MiuixOverlayDropdownPreference(
                title: '主题种子色',
                summary: options.seed == null
                    ? null
                    : '#${options.seed!.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
                items: ['系统取色', ...appearanceSeedColors.keys, '自定义颜色'],
                selectedIndex: options.seed != null && seedIndex == 0
                    ? seeds.length + 1
                    : seedIndex,
                onSelectedIndexChange: (index) {
                  if (index == seeds.length + 1) {
                    setState(
                      () => _draft = options.seed ?? const Color(0xFF6750A4),
                    );
                  } else {
                    setState(() => _draft = null);
                    _save(
                      (old) => old.copyWith(
                        systemSeed: index == 0,
                        seed: index == 0 ? null : seeds[index - 1],
                      ),
                    );
                  }
                },
              ),
              if (_draft != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      MiuixOverlayDropdownPreference(
                        title: '取色空间',
                        items: const ['HSV', 'OkHSV', 'OkLab', 'OkLCH'],
                        selectedIndex: _space.index,
                        onSelectedIndexChange: (index) => setState(
                          () => _space = MiuixColorSpace.values[index],
                        ),
                      ),
                      MiuixColorPicker(
                        color: _draft!,
                        colorSpace: _space,
                        onColorChanged: (color) {
                          if (!_saving) setState(() => _draft = color);
                        },
                      ),
                      Wrap(
                        spacing: 8,
                        children: [
                          MiuixTextButton(
                            '取消',
                            onPressed: _saving
                                ? null
                                : () => setState(() => _draft = null),
                          ),
                          MiuixButton(
                            onPressed: _saving
                                ? null
                                : () async {
                                    final color = _draft!;
                                    setState(() => _saving = true);
                                    try {
                                      await AppearanceSettings.instance.update(
                                        (old) => old.copyWith(seed: color),
                                      );
                                      if (mounted) {
                                        setState(() => _draft = null);
                                      }
                                    } catch (_) {
                                      if (mounted) widget.onError();
                                    } finally {
                                      if (mounted) {
                                        setState(() => _saving = false);
                                      }
                                    }
                                  },
                            child: const Text('应用颜色'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              if (options.seed != null) ...[
                MiuixOverlayDropdownPreference(
                  title: '调色板风格',
                  items: const [
                    '柔和 · Tonal Spot',
                    '中性 · Neutral',
                    '鲜艳 · Vibrant',
                    '表现力 · Expressive',
                    '彩虹 · Rainbow',
                    '水果沙拉 · Fruit Salad',
                    '单色 · Monochrome',
                    '忠实 · Fidelity',
                    '内容 · Content',
                  ],
                  selectedIndex: options.palette.index,
                  onSelectedIndexChange: (index) => _save(
                    (old) => old.copyWith(
                      palette: MiuixThemePaletteStyle.values[index],
                    ),
                  ),
                ),
                const MiuixArrowPreference(
                  title: '配色规范',
                  summary: '2021',
                  enabled: false,
                ),
              ],
            ],
          ],
        ),
      );
    },
  );
}
