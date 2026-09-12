import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../ui/wallpaper/theme_wallpaper.dart';

/// App-wide card boundary for both Miuix press overlays and Material ink.
/// A rounded decoration alone does not clip descendant feedback. Keep a local
/// ink host above the card background so ink cannot paint on the page material.
class BakaCard extends StatelessWidget {
  const BakaCard({
    super.key,
    this.cornerRadius = MiuixCardDefaults.cornerRadius,
    this.insideMargin = MiuixCardDefaults.insideMargin,
    this.colors,
    this.onPressed,
    this.onLongPress,
    this.feedbackType = MiuixPressFeedbackType.none,
    this.child,
  });

  final double cornerRadius;
  final EdgeInsetsGeometry insideMargin;
  final MiuixCardColors? colors;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final MiuixPressFeedbackType feedbackType;
  final Widget? child;

  @override
  Widget build(BuildContext context) => ClipPath(
    clipBehavior: Clip.antiAlias,
    clipper: ShapeBorderClipper(
      shape: MiuixSquircleBorder(
        cornerRadius: cornerRadius,
        enabled: cornerRadius > 0,
      ),
      textDirection: Directionality.maybeOf(context),
    ),
    child: MiuixCard(
      cornerRadius: cornerRadius,
      insideMargin: insideMargin,
      colors: MiuixCardColors(
        color: WallpaperScope.surface(
          context,
          colors?.color ?? MiuixTheme.of(context).colors.surfaceContainer,
        ),
        contentColor:
            colors?.contentColor ??
            MiuixTheme.of(context).colors.onSurfaceContainer,
      ),
      onPressed: onPressed,
      onLongPress: onLongPress,
      feedbackType: feedbackType,
      child: Material(type: MaterialType.transparency, child: child),
    ),
  );
}
