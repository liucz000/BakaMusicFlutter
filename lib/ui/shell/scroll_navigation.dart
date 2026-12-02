import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../widgets/glass_dock.dart';
import '../appearance.dart';

class ScrollNavigationController extends ValueNotifier<bool> {
  ScrollNavigationController() : super(true);

  void reveal() {
    value = true;
  }

  bool onNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical || notification.depth != 0) {
      return false;
    }
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        notification.overscroll < 0 &&
        notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      reveal();
      return false;
    }
    if (notification is! ScrollUpdateNotification ||
        notification.dragDetails == null) {
      return false;
    }
    if (notification.metrics.pixels <= notification.metrics.minScrollExtent) {
      reveal();
      return false;
    }
    final delta =
        (notification.scrollDelta ?? 0) * notification.metrics.devicePixelRatio;
    if (delta == 0) return false;
    // Halcyon tests individual user-input deltas, not accumulated travel.
    if (delta > 12) value = false;
    if (delta < -16) value = true;
    return false;
  }
}

class ScrollNavigationDock extends StatefulWidget {
  const ScrollNavigationDock({
    super.key,
    required this.controller,
    required this.navigation,
    required this.player,
    required this.icon,
    required this.label,
    required this.hasPlayer,
  });

  final ScrollNavigationController controller;
  final Widget navigation;
  final Widget player;
  final IconData icon;
  final String label;
  final bool hasPlayer;

  @override
  State<ScrollNavigationDock> createState() => _ScrollNavigationDockState();
}

// Timing and geometry ported from Halcyon MainBottomDock.kt, 8aaca37f.
// Content is a stable animation child: no per-frame inherited scope updates.
class _ScrollNavigationDockState extends State<ScrollNavigationDock>
    with TickerProviderStateMixin {
  late final _transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  )..addStatusListener(_settled);
  late final _size = AnimationController.unbounded(vsync: this, value: 0)
    ..addStatusListener(_settled);
  late final _compact = AnimationController.unbounded(vsync: this, value: 0)
    ..addStatusListener(_settled);
  bool _autoCollapse = AppearanceSettings.instance.value.autoCollapseNavigation;
  bool _expanded = true;
  bool _reduced = false;
  // Snapshot both layers on interruption so a reversal never jumps.
  double _expandedAlpha = 1, _expandedScale = 1;
  double _compactAlpha = 0, _compactScale = .84;

  bool get _moving =>
      _transition.isAnimating || _size.isAnimating || _compact.isAnimating;

  double _phase(int duration, [int delay = 0]) =>
      Curves.fastOutSlowIn.transform(
        ((_transition.value * 300 - delay) / duration).clamp(0.0, 1.0),
      );

  double get _expandedOpacity => lerpDouble(
    _expandedAlpha,
    _expanded ? 1 : 0,
    _phase(_expanded ? 260 : 120),
  )!;
  double get _expandedScaleValue => lerpDouble(
    _expandedScale,
    _expanded ? 1 : .72,
    _phase(_expanded ? 300 : 180),
  )!;
  double get _compactOpacity => lerpDouble(
    _compactAlpha,
    _expanded ? 0 : 1,
    _phase(_expanded ? 130 : 230, _expanded ? 0 : 70),
  )!;
  double get _compactScaleValue => lerpDouble(
    _compactScale,
    _expanded ? .86 : 1,
    _phase(_expanded ? 180 : 280),
  )!;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_targetChanged);
    AppearanceSettings.instance.addListener(_appearanceChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _targetChanged();
  }

  void _settled(AnimationStatus status) {
    if (mounted && !_moving) setState(() {});
  }

  void _targetChanged() {
    final expanded =
        widget.controller.value || !widget.hasPlayer || !_autoCollapse;
    if (expanded == _expanded) {
      if (_reduced && _moving) _snap();
      return;
    }
    final ea = _expandedOpacity,
        es = _expandedScaleValue,
        ca = _compactOpacity,
        cs = _compactScaleValue;
    setState(() {
      _expandedAlpha = ea;
      _expandedScale = _expanded && !_moving ? 1 : es;
      _compactAlpha = ca;
      _compactScale = !_expanded && !_moving ? 1 : cs;
      // A newly mounted incoming layer starts at the reference entrance scale.
      if (!_moving) {
        if (expanded) _expandedScale = .82;
        if (!expanded) _compactScale = .84;
      }
      _expanded = expanded;
      if (_reduced) {
        _snap();
      } else {
        _transition.forward(from: 0);
        final target = expanded ? 0.0 : 1.0;
        _size.animateWith(
          SpringSimulation(
            const SpringDescription(mass: 1, stiffness: 400, damping: 40),
            _size.value,
            target,
            _size.velocity,
            tolerance: const Tolerance(distance: .001, velocity: .05),
          ),
        );
        _compact.animateWith(
          SpringSimulation(
            SpringDescription.withDampingRatio(
              mass: 1,
              stiffness: 520,
              ratio: .88,
            ),
            _compact.value,
            target,
            _compact.velocity,
            tolerance: const Tolerance(distance: .001, velocity: .05),
          ),
        );
      }
    });
  }

  void _snap() {
    _transition.value = 1;
    _size.value = _compact.value = _expanded ? 0 : 1;
  }

  void _appearanceChanged() {
    final enabled = AppearanceSettings.instance.value.autoCollapseNavigation;
    if (enabled == _autoCollapse) return;
    _autoCollapse = enabled;
    widget.controller.reveal();
    _targetChanged();
  }

  @override
  void didUpdateWidget(ScrollNavigationDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_targetChanged);
      widget.controller.addListener(_targetChanged);
    }
    if (widget.hasPlayer != oldWidget.hasPlayer) widget.controller.reveal();
    _targetChanged();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_targetChanged);
    AppearanceSettings.instance.removeListener(_appearanceChanged);
    _transition.dispose();
    _size.dispose();
    _compact.dispose();
    super.dispose();
  }

  Widget _layer({required bool expanded, required Widget child}) =>
      IgnorePointer(
        ignoring: expanded != _expanded,
        child: ExcludeSemantics(
          excluding: expanded != _expanded,
          child: ExcludeFocus(
            excluding: expanded != _expanded,
            child: TickerMode(
              enabled: expanded == _expanded,
              child: AnimatedBuilder(
                animation: _transition,
                child: BackdropGroup(child: child),
                builder: (context, child) => GlassDockLayer(
                  key: ValueKey(
                    expanded ? 'expanded-dock-opacity' : 'compact-dock-opacity',
                  ),
                  opacity: expanded ? _expandedOpacity : _compactOpacity,
                  child: Transform.scale(
                    key: ValueKey(
                      expanded ? 'expanded-dock-scale' : 'compact-dock-scale',
                    ),
                    scale: expanded ? _expandedScaleValue : _compactScaleValue,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => _DockLayout(
    progress: _size,
    expandedOnTop: _expanded,
    children: [
      if (_expanded || _moving)
        _layer(
          expanded: true,
          child: DockCollapseScope(
            progress: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => AnimatedBuilder(
                    animation: _compact,
                    child: widget.player,
                    builder: (context, child) {
                      // Halcyon's glass player moves from 16px to 72px side
                      // insets, independently of the outgoing group's scale.
                      // Keep room for artwork, controls and our progress bar on
                      // small windows. The content widget itself stays stable.
                      final inset = ((constraints.maxWidth - 240) / 2).clamp(
                        0.0,
                        56.0,
                      );
                      return Padding(
                        key: const ValueKey('expanded-player-inset'),
                        padding: EdgeInsets.symmetric(
                          horizontal: inset * _compact.value.clamp(0.0, 1.0),
                        ),
                        child: child,
                      );
                    },
                  ),
                ),
                SizedBox(height: 64, child: widget.navigation),
              ],
            ),
          ),
        )
      else
        const SizedBox.shrink(),
      if (!_expanded || _moving)
        _layer(
          expanded: false,
          child: DockCollapseScope(
            progress: 1,
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  AnimatedBuilder(
                    animation: _compact,
                    child: Icon(
                      widget.icon,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    builder: (context, child) {
                      final dark =
                          MiuixTheme.of(context).brightness == Brightness.dark;
                      final progress = _compact.isAnimating
                          ? _compact.value.clamp(0.0, 1.0)
                          : (_expanded ? 0.0 : 1.0);
                      return SizedBox.square(
                        dimension: 64 - 4 * progress,
                        child: GlassDockSurface(
                          // The selected inset is separate from the outer
                          // glass pill, just like the expanded tab indicator.
                          fadeContent: false,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Positioned.fill(
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: DecoratedBox(
                                    key: const ValueKey(
                                      'collapsed-navigation-inset',
                                    ),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(28),
                                      color:
                                          (dark ? Colors.white : Colors.black)
                                              .withValues(
                                                alpha:
                                                    (dark ? .13 : .08) *
                                                    .72 *
                                                    GlassDockLayer.opacityOf(
                                                      context,
                                                    ),
                                              ),
                                    ),
                                  ),
                                ),
                              ),
                              IconButton(
                                key: const ValueKey('collapsed-navigation'),
                                tooltip: '${tr(widget.label)} · ${tr('展开')}',
                                onPressed: widget.controller.reveal,
                                icon: Opacity(
                                  opacity: GlassDockLayer.opacityOf(context),
                                  child: Transform.scale(
                                    scale: 1 - .14 * progress,
                                    child: child,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: widget.player),
                ],
              ),
            ),
          ),
        )
      else
        const SizedBox.shrink(),
    ],
  );
}

/// Size ticks relayout this wrapper without rebuilding its children. Expanded
/// player's inset animates independently; compact content follows the 4px
/// control shrink. Scale/fade run in compositing layers.
class _DockLayout extends MultiChildRenderObjectWidget {
  const _DockLayout({
    required this.progress,
    required this.expandedOnTop,
    required super.children,
  });
  final Animation<double> progress;
  final bool expandedOnTop;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDockLayout(progress, expandedOnTop);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderDockLayout renderObject,
  ) {
    renderObject
      ..progress = progress
      ..expandedOnTop = expandedOnTop;
  }
}

class _DockParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderDockLayout extends RenderBox
    with
        ContainerRenderObjectMixin<
          RenderBox,
          ContainerBoxParentData<RenderBox>
        >,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          ContainerBoxParentData<RenderBox>
        > {
  _RenderDockLayout(this._progress, this._expandedOnTop);
  Animation<double> _progress;
  bool _expandedOnTop;

  set progress(Animation<double> value) {
    if (_progress == value) return;
    if (attached) _progress.removeListener(markNeedsLayout);
    _progress = value;
    if (attached) _progress.addListener(markNeedsLayout);
    markNeedsLayout();
  }

  set expandedOnTop(bool value) {
    if (_expandedOnTop == value) return;
    _expandedOnTop = value;
    markNeedsPaint();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! ContainerBoxParentData<RenderBox>) {
      child.parentData = _DockParentData();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _progress.removeListener(markNeedsLayout);
    super.detach();
  }

  @override
  void performLayout() {
    final childConstraints = BoxConstraints.tightFor(
      width: constraints.maxWidth,
    );
    final expanded = firstChild!, compact = lastChild!;
    expanded.layout(childConstraints, parentUsesSize: true);
    compact.layout(childConstraints, parentUsesSize: true);
    final p = _progress.isAnimating
        ? _progress.value.clamp(0.0, 1.0)
        : (_expandedOnTop ? 0.0 : 1.0);
    size = constraints.constrain(
      Size(
        constraints.maxWidth,
        lerpDouble(expanded.size.height, compact.size.height, p)!,
      ),
    );
    for (final child in [expanded, compact]) {
      (child.parentData! as ContainerBoxParentData<RenderBox>).offset =
          Offset.zero;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child
        in _expandedOnTop
            ? [lastChild!, firstChild!]
            : [firstChild!, lastChild!]) {
      final data = child.parentData! as ContainerBoxParentData<RenderBox>;
      context.paintChild(child, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class DockCollapseScope extends InheritedWidget {
  const DockCollapseScope({
    super.key,
    required this.progress,
    required super.child,
  });

  final double progress;

  static double of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DockCollapseScope>()
          ?.progress ??
      0;

  @override
  bool updateShouldNotify(DockCollapseScope oldWidget) =>
      progress != oldWidget.progress;
}
