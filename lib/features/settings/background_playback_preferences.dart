import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/background_playback.dart';

/// Shared system controls; the parent places these inside its playback card.
/// Mounting never requests permission or opens an Android settings screen.
class BackgroundPlaybackPreferences extends StatefulWidget {
  const BackgroundPlaybackPreferences({
    super.key,
    required this.onError,
    this.onOpened,
  });
  final ValueChanged<String> onError;
  final VoidCallback? onOpened;

  @override
  State<BackgroundPlaybackPreferences> createState() =>
      _BackgroundPlaybackPreferencesState();
}

class _BackgroundPlaybackPreferencesState
    extends State<BackgroundPlaybackPreferences> {
  bool _opening = false;

  Future<void> _open({required bool battery}) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final opened = battery
          ? await BackgroundPlayback.openBatterySettings()
          : await BackgroundPlayback.openNotificationSettings();
      if (opened && mounted) widget.onOpened?.call();
      if (!opened && mounted) {
        widget.onError(tr(battery ? '当前系统未提供电池设置入口' : '无法打开通知设置'));
      }
    } catch (_) {
      if (mounted) {
        widget.onError(tr(battery ? '无法打开系统电池设置' : '无法打开通知设置'));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    if (!BackgroundPlayback.supported) return const SizedBox.shrink();
    return Column(
      children: [
        MiuixArrowPreference(
          title: tr('播放通知设置'),
          summary: tr('通知权限与播放通知渠道'),
          onClick: _opening ? null : () => _open(battery: false),
        ),
        MiuixArrowPreference(
          title: tr('后台播放电池设置'),
          summary: tr('系统电池优化与后台运行权限'),
          onClick: _opening ? null : () => _open(battery: true),
        ),
      ],
    );
  }
}
