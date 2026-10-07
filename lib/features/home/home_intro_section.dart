import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// The same first-listening introduction in local and online Home.
class HomeIntroSection extends StatelessWidget {
  const HomeIntroSection({
    super.key,
    required this.title,
    required this.summary,
    required this.action,
    this.icon,
  });
  final String title, summary;
  final Widget action;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (icon != null) ...[
          Icon(icon, size: 48, color: theme.colors.onSurfaceVariantSummary),
          const SizedBox(height: 20),
        ],
        Text(
          title,
          style: theme.textStyles.title3.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        Text(
          summary,
          style: theme.textStyles.body2.copyWith(
            color: theme.colors.onSurfaceVariantSummary,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 20),
        action,
      ],
    );
  }
}
