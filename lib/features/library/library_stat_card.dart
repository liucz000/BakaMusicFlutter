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
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(icon, color: theme.colors.onSurfaceVariantSummary, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: theme.textStyles.body2.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: theme.textStyles.title3.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
