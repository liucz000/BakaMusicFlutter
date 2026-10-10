import 'dart:math' as math;

import 'package:flutter/widgets.dart';

enum AppNavigationLayout { bottom, rail, expandedRail, menu }

/// Window policy, evaluated before the shell consumes system/IME insets.
/// These are presentation rules only; no playback or lyric state lives here.
@immutable
class AdaptiveLayout {
  const AdaptiveLayout._({
    required this.safeSize,
    required this.visibleHeight,
    required this.bodyInsets,
    required this.keyboardVisible,
    required this.navigation,
  });

  factory AdaptiveLayout.from(MediaQueryData media, {Size? windowSize}) {
    final size = windowSize ?? media.size;
    final safe = media.viewPadding;
    final ime = media.viewInsets;
    final width = math.max(0.0, size.width - safe.horizontal);
    final height = math.max(0.0, size.height - safe.vertical);
    return AdaptiveLayout._(
      safeSize: Size(width, height),
      visibleHeight: math.max(
        0.0,
        size.height - safe.top - math.max(safe.bottom, ime.bottom),
      ),
      // Top belongs to each page's scaffold (and the rail's SafeArea).
      bodyInsets: EdgeInsets.fromLTRB(
        math.max(safe.left, ime.left),
        0,
        math.max(safe.right, ime.right),
        math.max(safe.bottom, ime.bottom),
      ),
      keyboardVisible: ime.bottom > 0,
      // A wide portrait tablet still uses the bottom dock. Evaluate orientation
      // before width breakpoints, using the safe window before IME resizing.
      navigation: width <= height
          ? AppNavigationLayout.bottom
          : width >= 1200 && height >= 600
          ? AppNavigationLayout.expandedRail
          : width >= 600 || (width >= 520 && height < 480)
          ? AppNavigationLayout.rail
          : width < 520 && height < 480
          ? AppNavigationLayout.menu
          : AppNavigationLayout.bottom,
    );
  }

  final Size safeSize;
  final double visibleHeight;
  final EdgeInsets bodyInsets;
  final bool keyboardVisible;
  final AppNavigationLayout navigation;

  /// Keep the continuous window's navigation/header policy when a master pane
  /// gets narrower, but consume only the insets actually owned by that pane.
  AdaptiveLayout withPaneInsets(MediaQueryData media) {
    final pane = AdaptiveLayout.from(media);
    return AdaptiveLayout._(
      safeSize: safeSize,
      visibleHeight: pane.visibleHeight,
      bodyInsets: pane.bodyInsets,
      keyboardVisible: pane.keyboardVisible,
      navigation: navigation,
    );
  }

  // Use the safe window before IME resizing, not the page's remaining height.
  bool get isLandscape => safeSize.width > safeSize.height;
  bool get compactHeight => safeSize.height < 480;
  bool get inputFocused =>
      keyboardVisible && (compactHeight || visibleHeight < 280);
  bool get compactHeader =>
      keyboardVisible ||
      safeSize.height < 600 ||
      navigation != AppNavigationLayout.bottom;
  bool get searchCompactHeader =>
      safeSize.height < 600 || navigation != AppNavigationLayout.bottom;
  bool get showRail =>
      !inputFocused &&
      (navigation == AppNavigationLayout.rail ||
          navigation == AppNavigationLayout.expandedRail);
  bool get showBottomNavigation => navigation == AppNavigationLayout.bottom;
  bool get showNavigationMenu =>
      inputFocused || navigation == AppNavigationLayout.menu;

  static AdaptiveLayout of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AdaptiveLayoutScope>()
          ?.layout ??
      AdaptiveLayout.from(MediaQuery.of(context));
}

class AdaptiveLayoutScope extends InheritedWidget {
  const AdaptiveLayoutScope({
    super.key,
    required this.layout,
    required super.child,
  });

  final AdaptiveLayout layout;

  @override
  bool updateShouldNotify(AdaptiveLayoutScope oldWidget) =>
      layout.safeSize != oldWidget.layout.safeSize ||
      layout.visibleHeight != oldWidget.layout.visibleHeight ||
      layout.bodyInsets != oldWidget.layout.bodyInsets ||
      layout.keyboardVisible != oldWidget.layout.keyboardVisible;
}

/// Add a page gutter without discarding insets supplied by a scaffold.
EdgeInsets boundedContentPadding(
  double width,
  EdgeInsets insets, {
  double maxWidth = 960,
  double gutter = 16,
}) {
  final extra = math.max(gutter, (width - insets.horizontal - maxWidth) / 2);
  return insets + EdgeInsets.symmetric(horizontal: extra);
}
