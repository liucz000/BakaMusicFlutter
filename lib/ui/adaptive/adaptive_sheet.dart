import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'adaptive_layout.dart';

/// App-colored sheets must not inherit the player's immersive dark Theme.
/// Match the Miuix surface used by action sheets, including foreground colors.
Future<T?> showAppAdaptiveSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final appTheme = MiuixTheme.of(context);
  final theme = ThemeData(
    brightness: appTheme.brightness,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: appTheme.colors.primary,
          brightness: appTheme.brightness,
          surface: appTheme.colors.surface,
          onSurface: appTheme.colors.onSurface,
        ).copyWith(
          surfaceContainer: appTheme.colors.surfaceContainer,
          onSurfaceVariant: appTheme.colors.onSurfaceVariantSummary,
        ),
  );
  return showAdaptiveSheet<T>(
    context,
    backgroundColor: appTheme.colors.surface,
    builder: (_) => Theme(
      data: theme,
      child: Builder(builder: builder),
    ),
  );
}

/// A single inset owner for Material sheets. The route consumes top/side safe
/// areas; this frame consumes the overlapping bottom safe area/IME only once.
/// Keep the route and content ancestry unchanged when the window rotates.
Future<T?> showAdaptiveSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Color? backgroundColor,
  double maxWidth = 560,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  elevation: 0,
  constraints: BoxConstraints(maxWidth: maxWidth),
  builder: (context) => LayoutBuilder(
    builder: (context, bounds) {
      final media = MediaQuery.of(context);
      final bottom = math.max(
        media.viewPadding.bottom,
        media.viewInsets.bottom,
      );
      final height = math.max(0.0, bounds.maxHeight - bottom - 8);
      return Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: AdaptiveLayoutScope(
          layout: AdaptiveLayout.from(media),
          child: MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(bottom: 0),
              viewPadding: media.viewPadding.copyWith(bottom: 0),
              viewInsets: media.viewInsets.copyWith(bottom: 0),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height),
              child: Material(
                color: backgroundColor ?? Theme.of(context).colorScheme.surface,
                shape: const RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      );
    },
  ),
);

/// Body constraints only: the presenter or enclosing Scaffold owns the IME.
/// Short viewports use all remaining height instead of a whole-screen ratio.
class AdaptiveSheetBody extends StatelessWidget {
  const AdaptiveSheetBody({
    super.key,
    required this.child,
    this.heightFraction = .7,
    this.fillHeight = false,
  });

  final Widget child;
  final double heightFraction;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final height = math.max(
        0.0,
        math.min(
          bounds.maxHeight,
          bounds.maxHeight < 480
              ? bounds.maxHeight
              : MediaQuery.sizeOf(context).height * heightFraction,
        ),
      );
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height),
        child: fillHeight ? SizedBox(height: height, child: child) : child,
      );
    },
  );
}
