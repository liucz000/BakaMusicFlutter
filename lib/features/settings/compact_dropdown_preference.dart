import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

/// Miuix preference with an independent compact value and full popup labels.
class CompactDropdownPreference extends StatefulWidget {
  const CompactDropdownPreference({
    super.key,
    required this.title,
    required this.summary,
    required this.valueLabel,
    required this.items,
    this.enabled = true,
  });

  final String title;
  final String summary;
  final String valueLabel;
  final List<MiuixDropdownItem> items;
  final bool enabled;

  @override
  State<CompactDropdownPreference> createState() =>
      _CompactDropdownPreferenceState();
}

class _CompactDropdownPreferenceState extends State<CompactDropdownPreference> {
  final _anchor = GlobalKey();
  var _expanded = false;
  var _holdDown = false;
  var _bounds = Rect.zero;

  void _open() {
    if (!widget.enabled) return;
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
    final theme = MiuixTheme.of(context);
    final color = widget.enabled
        ? theme.colors.onSurfaceVariantActions
        : theme.colors.disabledOnSecondaryVariant;
    // Keep the popup outside the row: its hold-down/disabled visuals change
    // the internal subtree and would dispose an animating popup during saves.
    return Stack(
      children: [
        MiuixBasicComponent(
          key: _anchor,
          title: widget.title,
          summary: widget.summary,
          enabled: widget.enabled,
          role: MiuixBasicComponentRole.dropdownList,
          holdDownState: _holdDown,
          onClick: widget.enabled ? _open : null,
          endActions: [
            Flexible(
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Text(
                  widget.valueLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textStyles.body2.copyWith(color: color),
                ),
              ),
            ),
            MiuixDropdownArrowEndAction(actionColor: color),
          ],
        ),
        MiuixOverlayDropdownPopup.entries(
          dropdownColors: MiuixDropdownDefaults.dropdownColors(context),
          show: _expanded,
          anchorBounds: _bounds,
          onDismiss: () => setState(() => _expanded = false),
          onDismissFinished: () {
            if (mounted) setState(() => _holdDown = false);
          },
          collapseOnSelection: true,
          entries: [MiuixDropdownEntry(items: widget.items)],
        ),
      ],
    );
  }
}
