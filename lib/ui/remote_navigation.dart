import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Complements Flutter's directional traversal without replacing control-local
/// shortcuts (text editing, sliders, menus) or Android's system Back dispatch.
class RemoteNavigation extends StatefulWidget {
  const RemoteNavigation({super.key, required this.child});

  final Widget child;

  @override
  State<RemoteNavigation> createState() => _RemoteNavigationState();
}

class _RemoteNavigationState extends State<RemoteNavigation> {
  final _paintKey = GlobalKey();
  final _repaint = ValueNotifier<int>(0);
  bool _visible = false;
  static final _directions = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addListener(_refresh);
  }

  void _refresh() {
    // Painting reads the final render transform; no post-frame repaint is
    // needed, and touch-only navigation must not schedule an extra frame.
    if (_visible && mounted) _repaint.value++;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final key = event.logicalKey;
    if (!_directions.contains(key) &&
        key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.tab &&
        key != LogicalKeyboardKey.gameButtonA) {
      return false;
    }
    _visible = true;
    _refresh();
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    FocusManager.instance.removeListener(_refresh);
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) {
      _visible = false;
      _repaint.value++;
    },
    child: NotificationListener<ScrollNotification>(
      onNotification: (_) {
        if (_visible) _refresh();
        return false;
      },
      child: CustomPaint(
        key: _paintKey,
        foregroundPainter: _RemoteFocusPainter(
          rootKey: _paintKey,
          visible: () => _visible,
          color: Theme.of(context).colorScheme.primary,
          repaint: _repaint,
        ),
        child: Actions(
          actions: {DirectionalFocusIntent: _RemoteDirectionalFocusAction()},
          child: widget.child,
        ),
      ),
    ),
  );
}

class _RemoteDirectionalFocusAction extends DirectionalFocusAction {
  @override
  void invoke(DirectionalFocusIntent intent) {
    final focus = FocusManager.instance.primaryFocus;
    // Handle scope entry exactly once, inside the action dispatch. A global
    // key handler would race Flutter's normal traversal for the same event.
    if (focus is FocusScopeNode) {
      focus.nextFocus();
    } else if (focus != null) {
      super.invoke(intent);
    }
  }
}

class _RemoteFocusPainter extends CustomPainter {
  _RemoteFocusPainter({
    required this.rootKey,
    required this.visible,
    required this.color,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final GlobalKey rootKey;
  final bool Function() visible;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!visible()) return;
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus is FocusScopeNode) return;
    final target = focus.context?.findRenderObject();
    final root = rootKey.currentContext?.findRenderObject();
    if (target is! RenderBox ||
        root is! RenderBox ||
        !target.attached ||
        !target.hasSize) {
      return;
    }
    RenderObject? ancestor = target;
    while (ancestor != null && ancestor != root) {
      ancestor = ancestor.parent;
    }
    if (ancestor != root) return;
    final rect = MatrixUtils.transformRect(
      target.getTransformTo(root),
      Offset.zero & target.size,
    ).intersect(Offset.zero & size);
    if (rect.isEmpty || !rect.isFinite) return;
    final outline = RRect.fromRectAndRadius(
      rect.deflate(2),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = Colors.white,
    );
    canvas.drawRRect(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RemoteFocusPainter oldDelegate) => true;
}
