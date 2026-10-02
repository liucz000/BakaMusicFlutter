import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../widgets/baka_card.dart';
import 'library_icon_badge.dart';

/// Gives statistics the full card width and grows for long/localized values.
class LibraryStatCard extends StatelessWidget {
  const LibraryStatCard({
    super.key,
    required this.icon,
    this.value,
    required this.label,
    this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String? value;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return Semantics(
      selected: selected,
      child: BakaCard(
        colors: selected
            ? MiuixCardColors(
                color: theme.colors.secondaryContainer,
                contentColor: theme.colors.onSurface,
              )
            : null,
        onPressed: onPressed,
        feedbackType: onPressed == null
            ? MiuixPressFeedbackType.none
            : MiuixPressFeedbackType.sink,
        insideMargin: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                LibraryIconBadge(icon: icon),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    style: theme.textStyles.body2.copyWith(
                      color: theme.colors.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            if (value != null) ...[
              const SizedBox(height: 8),
              Text(
                value!,
                style: theme.textStyles.title3.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
