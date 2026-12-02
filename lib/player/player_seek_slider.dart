import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'player_seek_glow.dart';

/// Halcyon's full-width glow track. Input stays local; only release commits seek.
class PlayerSeekSlider extends StatefulWidget {
  const PlayerSeekSlider({
    super.key,
    required this.value,
    this.onChanged,
    this.onChangeEnd,
    this.onChangeCancel,
    this.color,
  });
  final double value;
  final ValueChanged<double>? onChanged, onChangeEnd;
  final VoidCallback? onChangeCancel;
  final Color? color;

  @override
  State<PlayerSeekSlider> createState() => _PlayerSeekSliderState();
}

class _PlayerSeekSliderState extends State<PlayerSeekSlider>
    with SingleTickerProviderStateMixin {
  late final _height = AnimationController.unbounded(vsync: this, value: 4.5);
  bool _pressed = false, _dragging = false, _interacting = false;
  bool _reduced = false;
  int? _pointer;
  final _contacts = <int>{};
  int _gesture = 0;
  double? _preview;
  bool get _enabled => widget.onChanged != null;
  bool get _rtl => Directionality.of(context) == TextDirection.rtl;
  double get _shown => (_preview ?? widget.value).isFinite
      ? (_preview ?? widget.value).clamp(0.0, 1.0)
      : 0;

  void _animateHeight() {
    final target = _enabled && (_pressed || _dragging) ? 9.5 : 4.5;
    if (_reduced) {
      _height.value = target;
    } else {
      _height.animateWith(
        SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: 400,
            ratio: .85,
          ),
          _height.value,
          target,
          _height.velocity,
          tolerance: const Tolerance(distance: .001, velocity: .001),
        ),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _animateHeight();
  }

  @override
  void didUpdateWidget(PlayerSeekSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onChanged != null && !_enabled) {
      final notifyCancel = _interacting;
      final onCancel = oldWidget.onChangeCancel;
      _pressed = _dragging = _interacting = false;
      _preview = null;
      _pointer = null;
      _animateHeight();
      if (notifyCancel) {
        scheduleMicrotask(() {
          if (mounted && !_enabled) onCancel?.call();
        });
      }
    }
  }

  double _at(Offset point) {
    final width = context.size?.width ?? 0;
    final value = width <= 0 ? 0.0 : (point.dx / width).clamp(0.0, 1.0);
    return _rtl ? 1 - value : value;
  }

  void _down(PointerDownEvent event) {
    if (!_enabled) return;
    _contacts.add(event.pointer);
    if (_contacts.length > 1) {
      // The drag recognizer can track multiple pointers; retire this entire
      // seek rather than allow a secondary contact to move or commit it.
      _cancel();
      return;
    }
    _pointer = event.pointer;
    _gesture++;
    _interacting = _pressed = true;
    _animateHeight();
  }

  void _up(PointerUpEvent event) {
    _contacts.remove(event.pointer);
    if (!mounted || event.pointer != _pointer) return;
    _pointer = null;
    _pressed = false;
    _animateHeight();
  }

  void _dragStart(DragStartDetails details) {
    if (!_enabled || !_interacting) return;
    _dragging = true;
    _update(_at(details.localPosition));
    _animateHeight();
  }

  void _update(double value) {
    if (!_enabled || !_interacting) return;
    setState(() => _preview = value);
    widget.onChanged?.call(value);
  }

  void _finish(double value) {
    if (!_enabled || !_interacting) return;
    _interacting = _pressed = _dragging = false;
    setState(() => _preview = null);
    _animateHeight();
    widget.onChanged?.call(value);
    widget.onChangeEnd?.call(value);
  }

  void _cancel() {
    if (!mounted || !_interacting) return;
    _interacting = _pressed = _dragging = false;
    _pointer = null;
    setState(() => _preview = null);
    _animateHeight();
    widget.onChangeCancel?.call();
  }

  void _tapCancel() {
    // Tap and horizontal drag recognizers compete in the same arena. Let our
    // horizontal recognizer start before treating a parent win as cancellation.
    final gesture = _gesture;
    scheduleMicrotask(() {
      if (mounted && gesture == _gesture && !_dragging) _cancel();
    });
  }

  void _adjust(double value) {
    if (!_enabled) return;
    final next = value.clamp(0.0, 1.0);
    widget.onChanged?.call(next);
    widget.onChangeEnd?.call(next);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_enabled || (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.home) {
      _adjust(0);
    } else if (key == LogicalKeyboardKey.end) {
      _adjust(1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _adjust(_shown + (_rtl ? -.05 : .05));
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      _adjust(_shown + (_rtl ? .05 : -.05));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _adjust(_shown + .05);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _adjust(_shown - .05);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _contacts.clear();
    _pointer = null;
    _interacting = _pressed = _dragging = false;
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    slider: true,
    enabled: _enabled,
    value: '${(_shown * 100).round()}%',
    increasedValue: '${((_shown + .05).clamp(0.0, 1.0) * 100).round()}%',
    decreasedValue: '${((_shown - .05).clamp(0.0, 1.0) * 100).round()}%',
    onIncrease: _enabled ? () => _adjust(_shown + .05) : null,
    onDecrease: _enabled ? () => _adjust(_shown - .05) : null,
    child: Focus(
      canRequestFocus: _enabled,
      onKeyEvent: _key,
      child: MouseRegion(
        cursor: _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Listener(
          onPointerDown: _down,
          onPointerUp: _up,
          onPointerCancel: (event) {
            _contacts.remove(event.pointer);
            if (event.pointer == _pointer) _cancel();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: _enabled
                ? (details) => _finish(_at(details.localPosition))
                : null,
            onTapCancel: _enabled ? _tapCancel : null,
            onHorizontalDragStart: _enabled ? _dragStart : null,
            onHorizontalDragUpdate: _enabled
                ? (details) => _update(_at(details.localPosition))
                : null,
            onHorizontalDragEnd: _enabled ? (_) => _finish(_shown) : null,
            onHorizontalDragCancel: _enabled ? _tapCancel : null,
            child: SizedBox(
              height: 36,
              child: AnimatedBuilder(
                animation: _height,
                builder: (context, _) => PlayerSeekGlow(
                  value: _shown,
                  trackHeight: _height.value.clamp(1.0, 36.0),
                  color:
                      widget.color ??
                      SliderTheme.of(context).thumbColor ??
                      Theme.of(context).colorScheme.onSurface,
                  enabled: _enabled,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
