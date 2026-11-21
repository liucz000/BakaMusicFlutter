import 'package:flutter/widgets.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/hpx_settings.dart';
import 'compact_dropdown_preference.dart';

/// Shared rows inside the playback card in both workspaces.
class HpxPreferences extends StatefulWidget {
  const HpxPreferences({super.key, required this.onError});
  final void Function(String) onError;

  @override
  State<HpxPreferences> createState() => _HpxPreferencesState();
}

class _HpxPreferencesState extends State<HpxPreferences> {
  bool _saving = false;
  Future<void> _change(String key, Object value) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await HpxSettings.instance.change(key, value);
    } catch (_) {
      if (mounted) widget.onError(tr('音效设置未完成，请重试'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ValueListenableBuilder(
      valueListenable: HpxSettings.instance.available,
      builder: (context, available, _) => ValueListenableBuilder(
        valueListenable: HpxSettings.instance.preferences,
        builder: (context, prefs, _) {
          final enabled = prefs['enabled'] == true;
          final modes = {
            'default': tr('自然声场'),
            'front': tr('前方声场'),
            'wide': tr('宽广声场'),
            'upmix': tr('环绕扩展'),
          };
          final headphones = {
            'earbuds': tr('入耳式'),
            'onEar': tr('贴耳式'),
            'overEar': tr('包耳式'),
          };
          Widget choices(
            String title,
            String summary,
            String key,
            Map<String, String> labels,
          ) => CompactDropdownPreference(
            title: title,
            summary: summary,
            valueLabel: labels[prefs[key]] ?? labels.values.first,
            enabled: available && enabled && !_saving,
            items: [
              for (final entry in labels.entries)
                MiuixDropdownItem(
                  text: entry.value,
                  selected: prefs[key] == entry.key,
                  onClick: () => _change(key, entry.key),
                ),
            ],
          );
          return Column(
            children: [
              MiuixSwitchPreference(
                title: tr('耳机空间音效'),
                summary: tr('为普通歌曲和多声道音乐营造耳机空间感'),
                value: enabled,
                enabled: available && !_saving,
                onChanged: (value) => _change('enabled', value),
              ),
              if (enabled) ...[
                choices(tr('双声道模式'), tr('选择普通歌曲的声场效果'), 'mode', modes),
                choices(tr('耳机类型'), tr('根据佩戴方式调整声音'), 'headphones', headphones),
              ],
            ],
          );
        },
      ),
    );
  }
}
