import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/workspace_service.dart';
import '../../ui/adaptive/adaptive_display_region.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import 'player_queue_page.dart';

/// One modal route at every size, including calls from a nested detail pane.
/// The framework owns back/Esc, the modal focus loop and origin focus restore.
Future<void> openPlayerQueue(
  BuildContext context, {
  bool localWorkspace = false,
  WorkspaceMode? initialWorkspace,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    _PlayerQueueRoute(
      localWorkspace: localWorkspace,
      initialWorkspace: initialWorkspace,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      dismissLabel: tr('关闭'),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    ),
  );
}

@immutable
class QueuePanelLayout {
  factory QueuePanelLayout(
    AdaptiveDisplayRegions display,
    TextDirection direction,
  ) {
    final candidates =
        display.regions.where((region) {
          final size = display.usableSize(region);
          return size.width >= 320 && size.height >= 280;
        }).toList()..sort((a, b) {
          final top = a.top.compareTo(b.top);
          if (top != 0) return top;
          return direction == TextDirection.ltr
              ? a.left.compareTo(b.left)
              : b.right.compareTo(a.right);
        });
    // A book opens on the trailing screen; a tabletop uses the lower screen.
    // If the IME consumes it, choose a usable continuous screen instead.
    final separatePane = candidates.length >= 2;
    final region = separatePane ? candidates.last : display.primary(direction);
    final usable = display.usableSize(region);
    final media = display.mediaFor(region);
    if (!separatePane &&
        (!AdaptiveLayout.from(media).isLandscape ||
            usable.width < 840 ||
            usable.height < 280)) {
      return QueuePanelLayout._(region, false);
    }
    final trailing = direction == TextDirection.ltr
        ? math.max(media.viewPadding.right, media.viewInsets.right)
        : math.max(media.viewPadding.left, media.viewInsets.left);
    final width = math.min(
      region.width,
      (usable.width * .4).clamp(360.0, 420.0) + trailing,
    );
    return QueuePanelLayout._(
      Rect.fromLTWH(
        direction == TextDirection.ltr ? region.right - width : region.left,
        region.top,
        width,
        region.height,
      ),
      true,
    );
  }

  const QueuePanelLayout._(this.region, this.sidePanel);
  final Rect region;
  final bool sidePanel;
}

class _PlayerQueueRoute extends PopupRoute<void> {
  _PlayerQueueRoute({
    required this.themes,
    required this.dismissLabel,
    required this.localWorkspace,
    required this.initialWorkspace,
    required this.reduceMotion,
  }) : super(
         settings: const RouteSettings(name: 'player-queue'),
         requestFocus: true,
         traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
         directionalTraversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
       );

  final bool localWorkspace;
  final WorkspaceMode? initialWorkspace;
  final CapturedThemes themes;
  final String dismissLabel;
  final bool reduceMotion;

  @override
  Color get barrierColor => Colors.black38;
  @override
  bool get barrierDismissible => true;
  @override
  String get barrierLabel => dismissLabel;
  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 280);
  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => themes.wrap(
    LayoutBuilder(
      builder: (context, bounds) {
        final display = AdaptiveDisplayRegions(
          MediaQuery.of(context),
          size: bounds.biggest,
        );
        final direction = Directionality.of(context);
        final layout = QueuePanelLayout(display, direction);
        final begin = layout.sidePanel
            ? Offset(direction == TextDirection.ltr ? 1 : -1, 0)
            : const Offset(0, 1);
        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              key: const ValueKey('player-queue-panel'),
              rect: layout.region,
              child: AdaptivePane(
                display: display,
                region: layout.region,
                builder: (context) => SlideTransition(
                  position: MediaQuery.disableAnimationsOf(context)
                      ? const AlwaysStoppedAnimation(Offset.zero)
                      : animation
                            .drive(CurveTween(curve: Curves.easeOutCubic))
                            .drive(Tween(begin: begin, end: Offset.zero)),
                  child: Material(
                    color: MiuixTheme.of(context).colors.surface,
                    shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadiusDirectional.horizontal(
                        start: Radius.circular(layout.sidePanel ? 24 : 0),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Semantics(
                      scopesRoute: true,
                      namesRoute: true,
                      label: tr('播放队列'),
                      explicitChildNodes: true,
                      child: PlayerQueuePage(
                        sidePanel: layout.sidePanel,
                        localWorkspace: localWorkspace,
                        initialWorkspace: initialWorkspace,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
