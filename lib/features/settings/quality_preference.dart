import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/quality_resolver.dart';

/// Short value on the settings row, full quality names in the Miuix popup.
class QualityPreference extends StatefulWidget {
  const QualityPreference({
    super.key,
    required this.quality,
    required this.onChanged,
  });

  final String quality;
  final ValueChanged<String> onChanged;

  static const shortLabels = {
    'master': 'Master',
    'atmos_plus': 'Atmos 2.0',
    'atmos': 'Atmos',
    'dolby': 'Dolby',
    'vinyl': 'Vinyl',
    'hires': 'Hires',
    'flac24bit': 'FLAC Hires',
    'flac': 'FLAC',
    '320k': '320K',
    '192k': '192K',
    '128k': '128K',
    '96k': '96K',
  };

  @override
  State<QualityPreference> createState() => _QualityPreferenceState();
}

class _QualityPreferenceState extends State<QualityPreference> {
  final _anchor = GlobalKey();
  var _expanded = false;
  var _holdDown = false;
  var _bounds = Rect.zero;

  void _open() {
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    setState(() {
      _bounds = box.localToGlobal(Offset.zero) & box.size;
      _expanded = !_expanded;
      if (_expanded) _holdDown = true;
    });
    if (_expanded) HapticFeedback.selectionClick();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    final choices = QualityResolver.qualityChoices;
    final selected = choices.containsKey(widget.quality)
        ? widget.quality
        : choices.keys.first;
    final color = theme.colors.onSurfaceVariantActions;
    return MiuixBasicComponent(
      key: _anchor,
      title: tr('音质偏好'),
      summary: tr('不可用时自动降级'),
      role: MiuixBasicComponentRole.dropdownList,
      holdDownState: _holdDown,
      onClick: _open,
      endActions: [
        Flexible(
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Text(
              QualityPreference.shortLabels[selected]!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textStyles.body2.copyWith(color: color),
            ),
          ),
        ),
        MiuixDropdownArrowEndAction(actionColor: color),
        MiuixOverlayDropdownPopup.entries(
          dropdownColors: MiuixDropdownDefaults.dropdownColors(context),
          show: _expanded,
          anchorBounds: _bounds,
          onDismiss: () => setState(() => _expanded = false),
          onDismissFinished: () {
            if (mounted) setState(() => _holdDown = false);
          },
          collapseOnSelection: true,
          entries: [
            MiuixDropdownEntry(
              items: [
                for (final entry in choices.entries)
                  MiuixDropdownItem(
                    text: entry.value,
                    selected: entry.key == selected,
                    onClick: () => widget.onChanged(entry.key),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
