import 'dart:async';

import 'package:flutter/material.dart';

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
    final content = ValueListenableBuilder<PlayerBackgroundStyle>(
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
    return widget.embedded
        ? content
        : BakaCard(insideMargin: const EdgeInsets.all(16), child: content);
  }
}
