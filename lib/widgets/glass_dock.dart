import 'package:baka_music/l10n/app_locale.dart';

// Copyright 2026 compose-miuix-ui contributors. SPDX-License-Identifier: Apache-2.0
// Interaction port: LiquidGlassNavigationBar.kt / DampedDragAnimation.kt, 91301e89.
// Live compositor backdrop, not captured images: scrolling never waits on toImage.
import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

/// Fades glass chrome without placing its backdrop capture in an opacity layer.
/// Each overlapping layer must also own a separate [BackdropGroup].
class GlassDockLayer extends InheritedWidget {
  const GlassDockLayer({
    super.key,
    required this.opacity,
    required super.child,
  });
  final double opacity;

  static double opacityOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassDockLayer>()?.opacity ??
      1;

  @override
  bool updateShouldNotify(GlassDockLayer oldWidget) =>
      opacity != oldWidget.opacity;
}

class GlassDockSurface extends StatelessWidget {
  const GlassDockSurface({
    super.key,
    required this.child,
    this.surfaceColor,
    this.highlightBrightness,
    this.castShadow = true,
    this.fadeContent = true,
  });
  final Widget child;
  // Optional presentation overrides; home navigation keeps its existing tint.
  final Color? surfaceColor;
  final Brightness? highlightBrightness;
  final bool castShadow;
  final bool fadeContent;
  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final opacity = GlassDockLayer.opacityOf(context);
    final theme = MiuixTheme.of(context);
    final dark = theme.brightness == Brightness.dark;
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(32)),
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: [
          if (castShadow)
            BoxShadow(
              color: Colors.black.withValues(
                alpha: (dark ? .16 : .055) * opacity,
              ),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter.grouped(
          // Capture the live scene outside the fading chrome's saveLayer.
          // A zero-strength filter makes entrance/retirement continuous too.
          enabled: opacity > 0,
          filter: ImageFilter.blur(sigmaX: 16 * opacity, sigmaY: 16 * opacity),
          child: MiuixHighlight(
            shape: shape,
            highlight: Highlight(
              alpha: .32 * opacity,
              width: .65,
              style:
                  (highlightBrightness ?? theme.brightness) == Brightness.dark
                  ? BloomStroke.glassStrokeMiddleDark
                  : BloomStroke.glassStrokeMiddleLight,
            ),
            child: ColoredBox(
              color:
                  (surfaceColor ??
                          theme.colors.surfaceContainer.withValues(
                            alpha: dark ? .62 : .66,
                          ))
                      .withValues(
                        alpha:
                            (surfaceColor?.a ?? (dark ? .62 : .66)) * opacity,
                      ),
              child: RepaintBoundary(
                child: fadeContent
                    ? Opacity(opacity: opacity, child: child)
                    : child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassNavigationBar extends StatefulWidget {
  const GlassNavigationBar({
    super.key,
    required this.index,
    required this.onSelected,
    this.itemLabels = labels,
    this.itemIcons = icons,
    this.itemKeyPrefix,
    this.collapseProgress = 0,
    this.expandedWidth,
  });
  final List<String> itemLabels;
  final List<IconData> itemIcons;
  final String? itemKeyPrefix;
  final double collapseProgress;
  final double? expandedWidth;
  final int index;
  final ValueChanged<int> onSelected;
  static const labels = ['首页', '搜索', '音乐库', '设置'];
  static const icons = [
    Icons.home_rounded,
    Icons.search_rounded,
    Icons.library_music_rounded,
    Icons.settings_rounded,
  ];
  @override
  State<GlassNavigationBar> createState() => _GlassNavigationBarState();
}

class _GlassNavigationBarState extends State<GlassNavigationBar>
    with TickerProviderStateMixin {
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  )..addListener(_maybeRelease);
  late final _scaleX = AnimationController.unbounded(vsync: this, value: 1);
  late final _scaleY = AnimationController.unbounded(vsync: this, value: 1);
  double _target = 0, _width = 0;
  int? _pointer;
  bool _releaseReady = false, _reduced = false;
  Timer? _releaseTimer;
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  @override
  void initState() {
    super.initState();
    _target = widget.index.toDouble();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(GlassNavigationBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && _pointer == null) {
      _move(widget.index.toDouble());
    }
  }

  void _spring(
    AnimationController controller,
    double target,
    double stiffness,
    double ratio,
  ) {
    if (_reduced) {
      controller.value = target;
      return;
    }
    controller.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: stiffness,
          ratio: ratio,
        ),
        controller.value,
        target,
        controller.velocity,
        tolerance: const Tolerance(distance: .001, velocity: .001),
      ),
    );
  }

  void _move(double target) {
    _target = target.clamp(0.0, 3.0);
    _spring(_position, _target, 1000, 1);
  }

  void _press() {
    if (_reduced) return;
    _releaseTimer?.cancel();
    _releaseReady = false;
    _spring(_scaleX, 78 / 56, 250, .6);
    _spring(_scaleY, 78 / 56, 250, .7);
  }

  void _release() {
    _releaseTimer?.cancel();
    _releaseTimer = Timer(const Duration(milliseconds: 120), () {
      _releaseReady = true;
      _maybeRelease();
    });
  }

  void _maybeRelease() {
    if (!_releaseReady ||
        _pointer != null ||
        (_position.value - _target).abs() > .075) {
      return;
    }
    _releaseReady = false;
    _spring(_scaleX, 1, 250, .6);
    _spring(_scaleY, 1, 250, .7);
  }

  double _logical(double x) => _rtl ? _width - x : x;
  void _activate(int index) {
    _press();
    _move(index.toDouble());
    widget.onSelected(index);
    _release();
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null || _width <= 8) return;
    _pointer = event.pointer;
    _press();
    _move(
      ((_logical(event.localPosition.dx) - 4) / ((_width - 8) / 4))
          .floor()
          .clamp(0, 3)
          .toDouble(),
    );
  }

  void _drag(PointerMoveEvent event) {
    if (event.pointer != _pointer || _width <= 8) return;
    // Direct manipulation must follow the pointer, not chase a restarted spring.
    // Keep springs for press/release and snapping only.
    _target = (_target + event.delta.dx / ((_width - 8) / 4) * (_rtl ? -1 : 1))
        .clamp(0.0, 3.0);
    _position.value = _target;
  }

  void _up(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    final index = _target.round().clamp(0, 3);
    _move(index.toDouble());
    widget.onSelected(index);
    _release();
  }

  void _cancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _move(widget.index.toDouble());
    _release();
  }

  @override
  void dispose() {
    _releaseTimer?.cancel();
    _position.dispose();
    _scaleX.dispose();
    _scaleY.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final colors = MiuixTheme.of(context).colors;
    final dark = MiuixTheme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 64,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _width = constraints.maxWidth;
          final tabWidth = ((widget.expandedWidth ?? _width) - 8) / 4;
          final opacity = GlassDockLayer.opacityOf(context);
          final collapse = widget.collapseProgress;
          final otherOpacity = 1 - (collapse / .45).clamp(0.0, 1.0);
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _down,
            onPointerMove: _drag,
            onPointerUp: _up,
            onPointerCancel: _cancel,
            child: AnimatedBuilder(
              animation: Listenable.merge([_position, _scaleX, _scaleY]),
              builder: (context, _) {
                final logical = _position.value.clamp(0.0, 3.0);
                final x = 4 + (_rtl ? 3 - logical : logical) * tabWidth;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Positioned.fill(
                      child: RepaintBoundary(
                        child: GlassDockSurface(
                          fadeContent: false,
                          child: SizedBox.expand(),
                        ),
                      ),
                    ),
                    Positioned(
                      left: x * (1 - collapse) + 4 * collapse,
                      top: 4,
                      width: tabWidth * (1 - collapse) + 56 * collapse,
                      height: 56,
                      child: IgnorePointer(
                        child: Transform(
                          key: const ValueKey('dock-indicator-transform'),
                          alignment: Alignment.center,
                          transform: Matrix4.diagonal3Values(
                            _scaleX.value,
                            _scaleY.value,
                            1,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(40),
                              color: (dark ? Colors.white : Colors.black)
                                  .withValues(alpha: .07 * opacity),
                              border: Border.all(
                                color: Colors.white.withValues(
                                  alpha: .24 * opacity,
                                ),
                                width: .7,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(
                                    alpha:
                                        ((_scaleY.value - 1).clamp(0, .4)) *
                                        .12 *
                                        opacity,
                                  ),
                                  blurRadius: 9,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Stack(
                        children: List.generate(
                          4,
                          (i) => Positioned(
                            left:
                                (4 + (_rtl ? 3 - i : i) * tabWidth) *
                                    (1 - collapse) +
                                4 * collapse,
                            top: 4,
                            width: tabWidth * (1 - collapse) + 56 * collapse,
                            height: 56,
                            child: Opacity(
                              opacity: i == widget.index ? 1 : otherOpacity,
                              child: Focus(
                                canRequestFocus:
                                    i == widget.index || collapse == 0,
                                skipTraversal:
                                    i != widget.index && collapse > 0,
                                onKeyEvent: (_, event) {
                                  if (event is KeyDownEvent &&
                                      (event.logicalKey ==
                                              LogicalKeyboardKey.enter ||
                                          event.logicalKey ==
                                              LogicalKeyboardKey.space ||
                                          event.logicalKey ==
                                              LogicalKeyboardKey.select ||
                                          event.logicalKey ==
                                              LogicalKeyboardKey.gameButtonA ||
                                          event.logicalKey ==
                                              LogicalKeyboardKey.numpadEnter)) {
                                    _activate(i);
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                child: Semantics(
                                  key: widget.itemKeyPrefix == null
                                      ? null
                                      : ValueKey('${widget.itemKeyPrefix}$i'),
                                  button: true,
                                  selected: widget.index == i,
                                  label: tr(widget.itemLabels[i]),
                                  onTap: () => _activate(i),
                                  child: Tooltip(
                                    message: tr(widget.itemLabels[i]),
                                    child: SizedBox(
                                      height: 56,
                                      child: Center(
                                        child: ExcludeSemantics(
                                          child: Transform.scale(
                                            scale:
                                                1 +
                                                ((_scaleY.value - 1).clamp(
                                                      0.0,
                                                      .4,
                                                    )) *
                                                    .5 *
                                                    (1 - (logical - i).abs())
                                                        .clamp(0.0, 1.0),
                                            child: Icon(
                                              widget.itemIcons[i],
                                              size: 26,
                                              color: _fadeDockColor(
                                                logical.round() == i
                                                    ? colors.primary
                                                    : colors
                                                          .onSurfaceVariantSummary,
                                                opacity,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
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
        },
      ),
    );
  }
}

Color _fadeDockColor(Color color, double opacity) =>
    color.withValues(alpha: color.a * opacity);
