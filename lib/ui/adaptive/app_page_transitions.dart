import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Keep the actual outgoing page under the incoming route, not a theme-colored
/// fill. Configure the root theme too: its home route is not AdaptivePageRoute.
const appPageTransitionsTheme = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: _RetainedPredictiveBackTransitions(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
    TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
    TargetPlatform.fuchsia: FadeUpwardsPageTransitionsBuilder(),
  },
);

class _RetainedPredictiveBackTransitions
    extends PredictiveBackPageTransitionsBuilder {
  const _RetainedPredictiveBackTransitions();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => super.buildTransitions(
    route,
    context,
    animation,
    // Fade-forwards otherwise fades BOTH pages through an opaque surface.
    // Retain the outgoing content, including wallpaper, for the whole overlap.
    // The SDK detector and incoming predictive-back animation remain intact.
    kAlwaysDismissedAnimation,
    child,
  );
}
