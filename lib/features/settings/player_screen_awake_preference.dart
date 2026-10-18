import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_screen_awake.dart';

class PlayerScreenAwakePreference extends StatefulWidget {
  const PlayerScreenAwakePreference({
    super.key,
    required this.onError,
    this.settings,
  });
  final ValueChanged<String> onError;
  final PlayerScreenAwakeSettings? settings;

  @override
  State<PlayerScreenAwakePreference> createState() =>
      _PlayerScreenAwakePreferenceState();
}

class _PlayerScreenAwakePreferenceState
    extends State<PlayerScreenAwakePreference> {
  PlayerScreenAwakeSettings get _settings =>
      widget.settings ?? PlayerScreenAwakeSettings.instance;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await _settings.initialize();
    } catch (_) {
      if (mounted) widget.onError(tr('亮屏设置读取失败，请重试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setEnabled(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _settings.setEnabled(enabled);
    } catch (_) {
      if (mounted) widget.onError(tr('亮屏设置未保存，请重试'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ValueListenableBuilder<bool>(
      valueListenable: _settings,
      builder: (context, enabled, _) => MiuixSwitchPreference(
        title: tr('播放页保持亮屏'),
        summary: tr('停留在播放页时不自动息屏，离开后恢复。开启会增加耗电'),
        value: enabled,
        enabled: !_busy,
        onChanged: _setEnabled,
      ),
    );
  }
}
