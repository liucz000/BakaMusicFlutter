import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';

/// Lives inside the shared playback card; no separate floating setting row.
class AudioMixingPreference extends StatefulWidget {
  const AudioMixingPreference({
    super.key,
    required this.enabled,
    required this.onChanged,
    required this.onError,
  });

  final ValueListenable<bool> enabled;
  final Future<void> Function(bool) onChanged;
  final VoidCallback onError;

  @override
  State<AudioMixingPreference> createState() => _AudioMixingPreferenceState();
}

class _AudioMixingPreferenceState extends State<AudioMixingPreference> {
  bool _saving = false;

  Future<void> _change(bool value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onChanged(value);
    } catch (_) {
      if (mounted) widget.onError();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ValueListenableBuilder<bool>(
      valueListenable: widget.enabled,
      builder: (context, value, _) => Semantics(
        container: true,
        excludeSemantics: true,
        label: tr('与其他应用同时播放'),
        hint: tr('播放音乐或 MV 时，保留其他应用的声音'),
        toggled: value,
        enabled: !_saving,
        onTap: _saving ? null : () => _change(!value),
        child: MiuixSwitchPreference(
          title: tr('与其他应用同时播放'),
          summary: tr('播放音乐或 MV 时，保留其他应用的声音'),
          value: value,
          enabled: !_saving,
          onChanged: _change,
        ),
      ),
    );
  }
}
