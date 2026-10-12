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
  ) {
    var ancestorsCurrent = true;
    var navigator = route.navigator;
    while (navigator != null) {
      if (ModalRoute.isCurrentOf(navigator.context) == false) {
        ancestorsCurrent = false;
      }
      navigator = navigator.context.findAncestorStateOfType<NavigatorState>();
    }
    final PageTransitionsBuilder transitions = ancestorsCurrent
        ? const PredictiveBackPageTransitionsBuilder()
        : const FadeForwardsPageTransitionsBuilder();
    return transitions.buildTransitions(
      route,
      context,
      animation,
      kAlwaysDismissedAnimation,
      child,
    );
  }
}
