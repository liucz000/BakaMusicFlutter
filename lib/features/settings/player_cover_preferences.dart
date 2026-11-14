import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_appearance_settings.dart';
import '../../widgets/baka_card.dart';

class PlayerCoverPreferences extends StatefulWidget {
  const PlayerCoverPreferences({
    super.key,
    this.settings,
    this.embedded = false,
  });

  final PlayerCoverSettings? settings;
  final bool embedded;

  @override
  State<PlayerCoverPreferences> createState() => _PlayerCoverPreferencesState();
}

class _PlayerCoverPreferencesState extends State<PlayerCoverPreferences> {
  PlayerCoverSettings get _settings =>
      widget.settings ?? PlayerCoverSettings.instance;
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

  Future<void> _select(PlayerCoverStyle style) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _settings.setCover(style);
    } catch (_) {
      if (mounted) setState(() => _error = '播放页外观保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final content = ValueListenableBuilder<PlayerCoverStyle>(
      valueListenable: _settings,
      builder: (context, selected, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('播放页样式'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          for (final style in PlayerCoverStyle.values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              key: ValueKey('player-cover-${style.name}'),
              title: Text(
                tr(switch (style) {
                  PlayerCoverStyle.classic => '经典封面',
                  PlayerCoverStyle.immersive => '沉浸式封面',
                  PlayerCoverStyle.realtimePv => '实时 PV',
                }),
              ),
              trailing: Icon(
                selected == style
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              selected: selected == style,
              enabled: !_busy,
              onTap: _busy ? null : () => _select(style),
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
