import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'adaptive_display_region.dart';
import 'adaptive_layout.dart';

@immutable
class AdaptiveWorkspaceLayout {
  factory AdaptiveWorkspaceLayout(
    AdaptiveDisplayRegions display,
    TextDirection direction,
  ) {
    final primary = display.primary(direction);
    var master = primary, detail = primary;
    var navigation = AdaptiveLayout.from(display.mediaFor(primary));
    // A real hinge is the divider. Never subtract its width and then lay out
    // across it; two physical regions own their own insets and popup hosts.
    final candidates =
        display.regions.where((r) {
          final size = display.usableSize(r);
          return size.width >= 360 && size.height >= 320;
        }).toList()..sort((a, b) {
          final top = a.top.compareTo(b.top);
          if (top != 0) return top;
          return direction == TextDirection.ltr
              ? a.left.compareTo(b.left)
              : b.right.compareTo(a.right);
        });
    if (candidates.length >= 2) {
      master = candidates[0];
      detail = candidates[1];
      navigation = AdaptiveLayout.from(display.mediaFor(master));
      return AdaptiveWorkspaceLayout._(
        primary,
        master,
        detail,
        navigation,
        true,
      );
    }
    final available = display.usableSize(primary);
    if (!navigation.isLandscape ||
        navigation.safeSize.width < 1000 ||
        navigation.safeSize.height < 600 ||
        available.height < 280) {
      return AdaptiveWorkspaceLayout._(
        primary,
        master,
        detail,
        navigation,
        false,
      );
    }
    final rail = navigation.navigation == AppNavigationLayout.expandedRail
        ? 240.0
        : 80.0;
    final safe = display.mediaFor(primary).viewPadding;
    final width =
        rail + 360 + (direction == TextDirection.ltr ? safe.left : safe.right);
    if (direction == TextDirection.ltr) {
      master = Rect.fromLTWH(primary.left, primary.top, width, primary.height);
      detail = Rect.fromLTRB(
        master.right + 1,
        primary.top,
        primary.right,
        primary.bottom,
      );
    } else {
      master = Rect.fromLTWH(
        primary.right - width,
        primary.top,
        width,
        primary.height,
      );
      detail = Rect.fromLTRB(
        primary.left,
        primary.top,
        master.left - 1,
        primary.bottom,
      );
    }
    return AdaptiveWorkspaceLayout._(primary, master, detail, navigation, true);
  }

  const AdaptiveWorkspaceLayout._(
    this.primary,
    this.master,
    this.detail,
    this.navigation,
    this.split,
  );
  final Rect primary, master, detail;
  final AdaptiveLayout navigation;
  final bool split;
}

/// UI navigation contract. Collection data and playback remain in services.
class DetailWorkspaceScope extends InheritedWidget {
  const DetailWorkspaceScope({
    super.key,
    required this.selection,
    required this.open,
    required this.update,
    required this.close,
    required super.child,
  });
  final Object? selection;
  final Future<void> Function(Object identity, WidgetBuilder builder) open;
  final void Function(Object identity, WidgetBuilder builder) update;
  final ValueChanged<Object> close;
  static DetailWorkspaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailWorkspaceScope>();
  @override
  bool updateShouldNotify(DetailWorkspaceScope oldWidget) =>
      selection != oldWidget.selection;
}

class DetailPaneScope extends InheritedWidget {
  const DetailPaneScope({
    super.key,
    required this.embedded,
    required super.child,
  });
  final bool embedded;
  static bool embeddedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DetailPaneScope>()?.embedded ??
      false;
  @override
  bool updateShouldNotify(DetailPaneScope oldWidget) =>
      embedded != oldWidget.embedded;
}

class AdaptiveDetailWorkspace extends StatefulWidget {
  const AdaptiveDetailWorkspace({
    super.key,
    required this.active,
    required this.masterBuilder,
    required this.emptyBuilder,
  });
  final bool active;
  final WidgetBuilder masterBuilder, emptyBuilder;
  @override
  State<AdaptiveDetailWorkspace> createState() =>
      _AdaptiveDetailWorkspaceState();
}

class _AdaptiveDetailWorkspaceState extends State<AdaptiveDetailWorkspace> {
  final _navigator = GlobalKey<NavigatorState>();
  final _masterFocus = FocusScopeNode(debugLabel: 'workspace-master');
  final _detailFocus = FocusScopeNode(debugLabel: 'workspace-detail');
  late final _transitions = _DetailTransitionObserver(_transitionChanged);
  bool _transitionRebuildPending = false;
  Object? _selection;
  WidgetBuilder? _detail;
  Completer<void>? _closed;
  ({AdaptiveDisplayRegions display, Rect rect, AdaptiveLayout layout})?
  _masterFrame;
  ({AdaptiveDisplayRegions display, Rect rect, bool embedded})? _detailFrame;

  Future<void> _open(Object identity, WidgetBuilder builder) {
    if (_selection == identity) return _closed!.future;
    _closed?.complete();
    final closed = Completer<void>();
    setState(() {
      _selection = identity;
      _detail = builder;
      _closed = closed;
    });
    return closed.future;
  }

  void _update(Object identity, WidgetBuilder builder) {
    if (_selection == identity) setState(() => _detail = builder);
  }

  void _close(Object identity) {
    if (_selection == identity) {
      _navigator.currentState?.popUntil((route) => route.isFirst);
    }
  }

  void _removed(Page<Object?> page) {
    if (page.key != ValueKey(_selection)) return;
    setState(() {
      _selection = null;
      _detail = null;
      _closed?.complete();
      _closed = null;
    });
    _restoreMasterFocus();
  }

  void _restoreMasterFocus() {
    // The origin button/list remains mounted, including its focus history.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.active &&
          _selection == null &&
          !_transitions.hasVisibleRoute) {
        _masterFocus.requestFocus();
      }
    });
  }

  void _transitionChanged() {
    if (!mounted) return;
    // Navigator can install/remove pages while its ancestor is building.
    // Gesture/animation callbacks outside build should update the underlay in
    // the very next frame, including a cancelled interactive back gesture.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_transitionRebuildPending) return;
      _transitionRebuildPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _transitionRebuildPending = false;
        if (mounted) _transitionChanged();
      });
      return;
    }
    setState(() {});
    if (_selection == null && !_transitions.hasVisibleRoute) {
      _restoreMasterFocus();
    }
  }

  @override
  void dispose() {
    _transitions.dispose();
    _closed?.complete();
    _masterFocus.dispose();
    _detailFocus.dispose();
    super.dispose();
  }

  Widget _visibility({
    required bool visible,
    bool keepPainted = false,
    required Widget child,
  }) => Offstage(
    offstage: !visible && !keepPainted,
    child: TickerMode(
      enabled: visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeFocus(
          excluding: !visible,
          child: ExcludeSemantics(excluding: !visible, child: child),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final display = AdaptiveDisplayRegions(
        MediaQuery.of(context),
        size: bounds.biggest,
      );
      final layout = AdaptiveWorkspaceLayout(
        display,
        Directionality.of(context),
      );
      // A keyboard opening a master-side editor must not hide that editor when
      // a tabletop's other pane becomes too short for a split view.
      final editingMaster =
          display.media.viewInsets.bottom > 0 && _masterFocus.hasFocus;
      final split = widget.active && layout.split;
      final showDetail =
          widget.active &&
          (split ||
              ((_selection != null || _transitions.hasVisibleRoute) &&
                  !editingMaster));
      final showMaster = !showDetail || split;
      // The compact detail animates above the retained library, just like a
      // normal route. Hiding it at selection time exposes the empty pane for
      // the first frame; hiding it only after the route is opaque avoids that.
      final paintMaster = showDetail && !split && !_transitions.coversMaster;
      final masterRect = split ? layout.master : layout.primary;
      final detailRect = split ? layout.detail : layout.primary;
      // Offstage still lays out its child. Freeze hidden panes' media/bounds so
      // rotation or a tab switch does not clamp a retained scroll position to
      // an invisible, temporarily smaller list extent.
      if (showMaster || paintMaster || _masterFrame == null) {
        _masterFrame = (
          display: display,
          rect: masterRect,
          layout: split
              ? layout.navigation.withPaneInsets(display.mediaFor(masterRect))
              : AdaptiveLayout.from(display.mediaFor(masterRect)),
        );
      }
      if (showDetail || _detailFrame == null) {
        _detailFrame = (display: display, rect: detailRect, embedded: split);
      }
      final master = _masterFrame!;
      final detail = _detailFrame!;
      return DetailWorkspaceScope(
        selection: _selection,
        open: _open,
        update: _update,
        close: _close,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fromRect(
              key: const ValueKey('workspace-master'),
              rect: master.rect,
              child: _visibility(
                visible: showMaster,
                keepPainted: paintMaster,
                child: AdaptivePane(
                  display: master.display,
                  region: master.rect,
                  builder: (context) => AdaptiveLayoutScope(
                    layout: master.layout,
                    child: FocusScope(
                      node: _masterFocus,
                      onFocusChange: (_) {
                        if (mounted) setState(() {});
                      },
                      child: Builder(builder: widget.masterBuilder),
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fromRect(
              key: const ValueKey('workspace-detail'),
              rect: detail.rect,
              child: _visibility(
                visible: showDetail,
                child: AdaptivePane(
                  display: detail.display,
                  region: detail.rect,
                  builder: (context) => DetailPaneScope(
                    embedded: detail.embedded,
                    child: FocusScope(
                      node: _detailFocus,
                      child: NavigatorPopHandler<void>(
                        enabled: widget.active && _selection != null,
                        onPopWithResult: (_) {
                          if (widget.active &&
                              _navigator.currentState!.canPop()) {
                            _navigator.currentState!.maybePop();
                          }
                        },
                        child: Navigator(
                          key: _navigator,
                          requestFocus: showDetail,
                          observers: [_transitions],
                          pages: [
                            _WorkspaceBackgroundPage(
                              key: const ValueKey('workspace-empty'),
                              child: split
                                  ? Builder(builder: widget.emptyBuilder)
                                  : const SizedBox.shrink(),
                            ),
                            if (_detail != null)
                              MaterialPage<void>(
                                key: ValueKey(_selection),
                                child: Builder(builder: _detail!),
                              ),
                          ],
                          onDidRemovePage: _removed,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// The real master lives outside the nested Navigator. Its base route must be
/// transparent in compact mode, including Android's delegated transition fill.
class _WorkspaceBackgroundPage extends Page<void> {
  const _WorkspaceBackgroundPage({required super.key, required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) =>
      _WorkspaceBackgroundRoute(this);
}

class _WorkspaceBackgroundRoute extends PageRoute<void> {
  _WorkspaceBackgroundRoute(_WorkspaceBackgroundPage page)
    : super(settings: page, allowSnapshotting: false);

  @override
  bool get opaque => false;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) => false;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => (settings as _WorkspaceBackgroundPage).child;
}

/// Only the declarative selection page covers the master. Imperative nested
/// routes must not expose it while the selected collection is still mounted.
class _DetailTransitionObserver extends NavigatorObserver {
  _DetailTransitionObserver(this.onChanged);

  final VoidCallback onChanged;
  TransitionRoute<dynamic>? _route;

  bool get coversMaster => _route?.animation?.isCompleted ?? false;
  bool get hasVisibleRoute =>
      _route != null && _route!.animation?.status != AnimationStatus.dismissed;

  void _track(Route<dynamic>? route) {
    if (route is! TransitionRoute ||
        route.isFirst ||
        route.settings is! Page ||
        identical(route, _route)) {
      return;
    }
    _route?.animation?.removeStatusListener(_statusChanged);
    _route = route;
    route.animation?.addStatusListener(_statusChanged);
    unawaited(route.completed.then((_) => _clear(route)));
    onChanged();
  }

  void _statusChanged(AnimationStatus status) => onChanged();

  void _clear(Route<dynamic> route) {
    if (!identical(route, _route)) return;
    _route?.animation?.removeStatusListener(_statusChanged);
    _route = null;
    onChanged();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _track(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _clear(oldRoute);
    _track(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _clear(route);

  void dispose() {
    _route?.animation?.removeStatusListener(_statusChanged);
    _route = null;
  }
}
