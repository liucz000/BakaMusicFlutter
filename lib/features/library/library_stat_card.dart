import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../widgets/baka_card.dart';

/// Gives statistics the full card width and grows for long/localized values.
class LibraryStatCard extends StatelessWidget {
  const LibraryStatCard({
    super.key,
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return BakaCard(
      insideMargin: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: theme.colors.secondaryContainer,
              borderRadius: BorderRadius.circular(13),
            ),
            alignment: Alignment.center,
            child: Icon(icon, color: theme.colors.primary, size: 22),
          ),
          const SizedBox(height: 12),
          Text(value, style: theme.textStyles.subtitle),
          Text(
            label,
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ],
      ),
    );
  }
}
