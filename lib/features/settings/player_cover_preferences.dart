import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_appearance_settings.dart';
import '../../widgets/baka_card.dart';

class PlayerCoverPreferences extends StatefulWidget {
  const PlayerCoverPreferences({
    super.key,
    this.settings,
    this.controlsSettings,
    this.lyricsHeaderSettings,
    this.embedded = false,
  });

  final PlayerCoverSettings? settings;
  final PlayerControlsSettings? controlsSettings;
  final PlayerLyricsHeaderSettings? lyricsHeaderSettings;
  final bool embedded;

  @override
  State<PlayerCoverPreferences> createState() => _PlayerCoverPreferencesState();
}

class _PlayerCoverPreferencesState extends State<PlayerCoverPreferences> {
  PlayerCoverSettings get _settings =>
      widget.settings ?? PlayerCoverSettings.instance;
  PlayerControlsSettings get _controlsSettings =>
      widget.controlsSettings ?? PlayerControlsSettings.instance;
  PlayerLyricsHeaderSettings get _lyricsHeaderSettings =>
      widget.lyricsHeaderSettings ?? PlayerLyricsHeaderSettings.instance;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await Future.wait([
        _settings.initialize(),
        if (!widget.embedded) _lyricsHeaderSettings.initialize(),
        if (!widget.embedded) _controlsSettings.initialize(),
      ]);
    } catch (_) {
      if (mounted) setState(() => _error = '播放页外观读取失败，请重试');
    }
  }

  Future<void> _save(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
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
              onTap: _busy
                  ? null
                  : () => _save(() => _settings.setCover(style)),
            ),
          if (!widget.embedded && selected == PlayerCoverStyle.immersive) ...[
            const Divider(height: 32),
            ValueListenableBuilder<bool>(
              valueListenable: _lyricsHeaderSettings,
              builder: (context, enabled, _) => MiuixSwitchPreference(
                key: const ValueKey('player-immersive-lyrics-header'),
                title: tr('显示歌词顶栏'),
                summary: tr('在沉浸式歌词页显示封面、歌曲信息和操作按钮'),
                value: enabled,
                enabled: !_busy,
                onChanged: (value) =>
                    _save(() => _lyricsHeaderSettings.setEnabled(value)),
              ),
            ),
          ],
          if (!widget.embedded && selected == PlayerCoverStyle.classic) ...[
            const Divider(height: 32),
            ValueListenableBuilder<bool>(
              valueListenable: _controlsSettings,
              builder: (context, enabled, _) => MiuixSwitchPreference(
                key: const ValueKey('player-lyrics-auto-hide-controls'),
                title: tr('歌词页自动隐藏控制栏'),
                summary: tr('播放时，无操作后隐藏控制栏，轻触空白处重新显示。'),
                value: enabled,
                enabled: !_busy,
                onChanged: (value) =>
                    _save(() => _controlsSettings.setEnabled(value)),
              ),
            ),
          ],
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
