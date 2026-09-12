import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// Shared Monet color treatment for library summaries and the top track.
class LibraryIconBadge extends StatelessWidget {
  const LibraryIconBadge({super.key, required this.icon, this.size = 26});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(size * 14 / 48),
      ),
      alignment: Alignment.center,
      child: Icon(
        icon,
        color: colors.onPrimaryContainer,
        size: size <= 26 ? 18 : 24,
      ),
    );
  }
}
