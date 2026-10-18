import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../player/player_status_bar.dart';

class PlayerStatusBarPreference extends StatefulWidget {
  const PlayerStatusBarPreference({
    super.key,
    required this.onError,
    this.settings,
  });

  final ValueChanged<String> onError;
  final PlayerStatusBarSettings? settings;

  @override
  State<PlayerStatusBarPreference> createState() =>
      _PlayerStatusBarPreferenceState();
}

class _PlayerStatusBarPreferenceState extends State<PlayerStatusBarPreference> {
  PlayerStatusBarSettings get _settings =>
      widget.settings ?? PlayerStatusBarSettings.instance;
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
      if (mounted) widget.onError(tr('状态栏设置读取失败，请重试'));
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
      if (mounted) widget.onError(tr('状态栏设置未保存，请重试'));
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
        title: tr('播放页隐藏状态栏'),
        summary: tr('隐藏顶部时间、电量等信息，离开播放页后恢复'),
        value: enabled,
        enabled: !_busy,
        onChanged: _setEnabled,
      ),
    );
  }
}
