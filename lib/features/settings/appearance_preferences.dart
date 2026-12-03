import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../ui/appearance.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'language_preference.dart';
import 'appearance_customization_page.dart';
import 'player_appearance_page.dart';
import 'player_background_preferences.dart';
import '../../player/player_appearance_settings.dart';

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
  final _hexController = TextEditingController();
  bool _invalidHex = false;

  void _setDraft(Color color) {
    _draft = color;
    _invalidHex = false;
    _hexController.text =
        '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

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
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ValueListenableBuilder<AppearanceOptions>(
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
              const LanguagePreference(),
              MiuixOverlayDropdownPreference(
                key: const ValueKey('app-display-mode'),
                title: tr('显示布局'),
                summary: tr('自动适配大尺寸横屏；车载布局放大内容，标准布局保持原尺寸'),
                items: [tr('自动'), tr('标准'), tr('车载')],
                selectedIndex: options.displayMode.index,
                onSelectedIndexChange: (index) => _save(
                  (old) =>
                      old.copyWith(displayMode: AppDisplayMode.values[index]),
                ),
              ),
              MiuixOverlayDropdownPreference(
                title: tr("主题模式"),
                items: [
                  tr("跟随系统"),
                  tr("浅色"),
                  tr("深色"),
                  tr("莫奈 · 跟随系统"),
                  tr("莫奈 · 浅色"),
                  tr("莫奈 · 深色"),
                ],
                selectedIndex: MiuixColorSchemeMode.values.indexOf(
                  options.mode,
                ),
                onSelectedIndexChange: (index) => _save(
                  (old) =>
                      old.copyWith(mode: MiuixColorSchemeMode.values[index]),
                ),
              ),
              if (options.monet) ...[
                MiuixOverlayDropdownPreference(
                  title: tr("主题种子色"),
                  summary: options.seed == null
                      ? null
                      : '#${options.seed!.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
                  items: [
                    tr("系统取色"),
                    ...appearanceSeedColors.keys.map(tr),
                    tr("自定义颜色"),
                  ],
                  selectedIndex: options.seed != null && seedIndex == 0
                      ? seeds.length + 1
                      : seedIndex,
                  onSelectedIndexChange: (index) {
                    if (index == seeds.length + 1) {
                      setState(
                        () =>
                            _setDraft(options.seed ?? const Color(0xFF6750A4)),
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
                          title: tr("取色空间"),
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
                            if (!_saving) setState(() => _setDraft(color));
                          },
                        ),
                        const SizedBox(height: 12),
                        MiuixTextField(
                          key: const ValueKey('seed-color-hex-input'),
                          controller: _hexController,
                          label: tr('颜色值（#RRGGBB）'),
                          singleLine: true,
                          enabled: !_saving,
                          keyboardType: TextInputType.text,
                          onChanged: (value) {
                            final hex = value.trim();
                            final valid = RegExp(r'^#?[0-9a-fA-F]{6}$')
                                .hasMatch(hex);
                            setState(() {
                              _invalidHex = !valid;
                              if (valid) {
                                _draft = Color(
                                  0xFF000000 |
                                      int.parse(
                                        hex.replaceFirst('#', ''),
                                        radix: 16,
                                      ),
                                );
                              }
                            });
                          },
                        ),
                        if (_invalidHex)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              tr('请输入 6 位十六进制颜色值，例如 #6750A4'),
                              style: TextStyle(
                                color: MiuixTheme.of(context).colors.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          children: [
                            MiuixTextButton(
                              tr("取消"),
                              onPressed: _saving
                                  ? null
                                  : () => setState(() => _draft = null),
                            ),
                            MiuixButton(
                              onPressed: _saving || _invalidHex
                                  ? null
                                  : () async {
                                      final color = _draft!;
                                      setState(() => _saving = true);
                                      try {
                                        await AppearanceSettings.instance
                                            .update(
                                              (old) =>
                                                  old.copyWith(seed: color),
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
                              child: Text(tr("应用颜色")),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                if (options.seed != null) ...[
                  MiuixOverlayDropdownPreference(
                    title: tr("调色板风格"),
                    items: [
                      tr("柔和 · Tonal Spot"),
                      tr("中性 · Neutral"),
                      tr("鲜艳 · Vibrant"),
                      tr("表现力 · Expressive"),
                      tr("彩虹 · Rainbow"),
                      tr("水果沙拉 · Fruit Salad"),
                      tr("单色 · Monochrome"),
                      tr("忠实 · Fidelity"),
                      tr("内容 · Content"),
                    ],
                    selectedIndex: options.palette.index,
                    onSelectedIndexChange: (index) => _save(
                      (old) => old.copyWith(
                        palette: MiuixThemePaletteStyle.values[index],
                      ),
                    ),
                  ),
                  MiuixArrowPreference(
                    title: tr("配色规范"),
                    summary: '2021',
                    enabled: false,
                  ),
                ],
              ],
              MiuixArrowPreference(
                key: const ValueKey('appearance-customization-entry'),
                title: tr('图标与壁纸'),
                summary: tr('更换桌面图标、启动图案和应用壁纸'),
                onClick: () => Navigator.of(context).push(
                  AdaptivePageRoute<void>(
                    builder: (_) => const AppearanceCustomizationPage(),
                  ),
                ),
              ),
              ValueListenableBuilder<PlayerBackgroundStyle>(
                valueListenable: PlayerAppearanceSettings.instance,
                builder: (context, style, _) => MiuixArrowPreference(
                  key: const ValueKey('player-appearance-entry'),
                  title: tr('播放页外观'),
                  summary: playerBackgroundLabel(style),
                  onClick: () => Navigator.of(context).push(
                    AdaptivePageRoute<void>(
                      builder: (_) => const PlayerAppearancePage(),
                    ),
                  ),
                ),
              ),
              MiuixSwitchPreference(
                key: const ValueKey('auto-collapse-navigation'),
                title: tr('自动收起底栏'),
                summary: tr('播放音乐时，上滑留出更多浏览空间，下滑展开底栏'),
                value: options.autoCollapseNavigation,
                onChanged: (enabled) => _save(
                  (old) => old.copyWith(autoCollapseNavigation: enabled),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
