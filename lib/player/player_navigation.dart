import 'package:flutter/material.dart';

import '../ui/adaptive/adaptive_display_region.dart';
import '../ui/adaptive/adaptive_page_route.dart';
import 'player_page.dart';

Future<void> openPlayerPage(
  BuildContext context, {
  bool localWorkspace = false,
}) => localWorkspace
    ? Navigator.of(context, rootNavigator: true).push(
        AdaptivePageRoute<void>(
          builder: (_) => AdaptiveDisplayRegion(
            builder: (_) => const PlayerPage(localWorkspace: true),
          ),
        ),
      )
    : Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          pageBuilder: (_, _, _) =>
              AdaptiveDisplayRegion(builder: (_) => const PlayerPage()),
          transitionDuration: const Duration(milliseconds: 420),
          reverseTransitionDuration: const Duration(milliseconds: 320),
          transitionsBuilder: (_, animation, _, child) => SlideTransition(
            position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                .animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          ),
        ),
      );
