import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/quality_resolver.dart';
import 'compact_dropdown_preference.dart';

/// Short value on the settings row, full quality names in the Miuix popup.
class QualityPreference extends StatelessWidget {
  const QualityPreference({
    super.key,
    required this.quality,
    required this.onChanged,
  });

  final String quality;
  final ValueChanged<String> onChanged;

  static const shortLabels = {
    'master': 'Master',
    'atmos_ultra': 'Ultra',
    'atmos_pro': 'Pro',
    'atmos_plus': 'Plus',
    'atmos': 'Atmos',
    'dolby': 'Dolby',
    'dts': 'DTS:X',
    'vinyl': 'Vinyl',
    'hires': 'Hires',
    'flac24bit': 'FLAC 24bit',
    'flac': 'FLAC',
    '320k': '320K',
    '192k': '192K',
    '128k': '128K',
    '96k': '96K',
  };

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final choices = QualityResolver.qualityChoices;
    final selected = choices.containsKey(quality)
        ? quality
        : choices.keys.first;
    return CompactDropdownPreference(
      title: tr('音质偏好'),
      summary: tr('不可用时自动降级'),
      valueLabel: shortLabels[selected]!,
      items: [
        for (final entry in choices.entries)
          MiuixDropdownItem(
            text: entry.value,
            selected: entry.key == selected,
            onClick: () => onChanged(entry.key),
          ),
      ],
    );
  }
}
