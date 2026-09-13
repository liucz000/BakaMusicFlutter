import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';

/// A row inside the shared playback settings card, not a separate section.
class BluetoothLyricPreference extends StatelessWidget {
  const BluetoothLyricPreference({
    super.key,
    required this.enabled,
    required this.onChanged,
    required this.onError,
  });

  final ValueListenable<bool> enabled;
  final Future<void> Function(bool) onChanged;
  final void Function(Object) onError;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: enabled,
    builder: (context, value, _) => MiuixSwitchPreference(
      title: tr('蓝牙歌词'),
      summary: tr('在支持的车载屏幕上显示逐行歌词，同时更新手机锁屏标题'),
      value: value,
      onChanged: (next) async {
        try {
          await onChanged(next);
        } catch (error) {
          if (context.mounted) onError(error);
        }
      },
    ),
  );
}
