import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// Background-free Monet icon with a stable alignment slot.
class LibraryIconBadge extends StatelessWidget {
  const LibraryIconBadge({super.key, required this.icon, this.size = 26});

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return SizedBox(
      width: size,
      height: size,
      child: Icon(icon, color: colors.primary, size: size <= 26 ? 18 : 24),
    );
  }
}
