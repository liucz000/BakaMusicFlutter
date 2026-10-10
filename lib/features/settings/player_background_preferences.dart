import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_appearance_settings.dart';
import '../../widgets/baka_card.dart';

String playerBackgroundLabel(PlayerBackgroundStyle style) => tr(switch (style) {
  PlayerBackgroundStyle.coverSoft => '封面柔光',
  PlayerBackgroundStyle.flowing => '动态流光',
});

class PlayerBackgroundPreferences extends StatefulWidget {
  const PlayerBackgroundPreferences({
    super.key,
    this.settings,
    this.embedded = false,
  });
  final PlayerAppearanceSettings? settings;
  final bool embedded;

  @override
  State<PlayerBackgroundPreferences> createState() =>
      _PlayerBackgroundPreferencesState();
}

class _PlayerBackgroundPreferencesState
    extends State<PlayerBackgroundPreferences> {
  PlayerAppearanceSettings get _settings =>
      widget.settings ?? PlayerAppearanceSettings.instance;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _settings.initialize();
    } catch (_) {
      if (mounted) setState(() => _error = '播放页外观读取失败，请重试');
    }
  }

  Future<void> _select(PlayerBackgroundStyle style) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _settings.setBackground(style);
    } catch (_) {
      if (mounted) setState(() => _error = '播放页外观保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    if (widget.embedded) {
      return ValueListenableBuilder<PlayerBackgroundStyle>(
        valueListenable: _settings,
        builder: (context, selected, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('播放页背景'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            SegmentedButton<PlayerBackgroundStyle>(
              showSelectedIcon: false,
              segments: [
                for (final style in PlayerBackgroundStyle.values)
                  ButtonSegment(
                    value: style,
                    label: Text(
                      playerBackgroundLabel(style),
                      key: ValueKey('player-background-${style.name}'),
                    ),
                  ),
              ],
              selected: {selected},
              onSelectionChanged: _busy
                  ? null
                  : (values) => _select(values.first),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                tr(_error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      );
    }
    final theme = MiuixTheme.of(context);
    return BakaCard(
      insideMargin: const EdgeInsets.all(16),
      child: ValueListenableBuilder<PlayerBackgroundStyle>(
        valueListenable: _settings,
        builder: (context, selected, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('播放页背景'), style: theme.textStyles.title4),
            const SizedBox(height: 6),
            Text(
              tr('跟随封面配色，切换不会影响播放'),
              style: theme.textStyles.body2.copyWith(
                color: theme.colors.onSurfaceVariantSummary,
              ),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final stacked =
                    constraints.maxWidth < 260 ||
                    MediaQuery.textScalerOf(context).scale(14) > 19;
                final width = stacked
                    ? constraints.maxWidth
                    : (constraints.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final style in PlayerBackgroundStyle.values)
                      SizedBox(
                        width: width,
                        child: _BackgroundChoice(
                          style: style,
                          selected: selected == style,
                          onTap: _busy ? null : () => _select(style),
                        ),
                      ),
                  ],
                );
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                tr(_error!),
                style: theme.textStyles.body2.copyWith(
                  color: theme.colors.primary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BackgroundChoice extends StatelessWidget {
  const _BackgroundChoice({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final PlayerBackgroundStyle style;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final flowing = style == PlayerBackgroundStyle.flowing;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('player-background-${style.name}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? theme.colors.primary : theme.colors.outline,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(
                  child: Container(
                    height: 76,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: flowing
                            ? Alignment.bottomLeft
                            : Alignment.bottomRight,
                        colors: const [
                          Color(0xffb47a64),
                          Color(0xff656b89),
                          Color(0xff293c4a),
                        ],
                        stops: flowing ? const [0, .35, 1] : const [0, .7, 1],
                      ),
                    ),
                    child: Icon(
                      flowing ? Icons.waves_rounded : Icons.blur_on_rounded,
                      size: 30,
                      color: Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        playerBackgroundLabel(style),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.circle_outlined,
                      size: 20,
                      color: selected
                          ? theme.colors.primary
                          : theme.colors.onSurfaceVariantSummary,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
