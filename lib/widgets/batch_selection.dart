import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Identity lookup for one frozen selection list. Duplicate identities retain
/// their first position, matching List.indexOf; keys keep visible range order.
/// Replace the index whenever membership/order changes and release it on exit.
class BatchSelectionIndex<K> {
  BatchSelectionIndex(Iterable<K> identities)
    : keys = List<K>.unmodifiable(identities) {
    for (var i = 0; i < keys.length; i++) {
      _firstIndices.putIfAbsent(keys[i], () => i);
    }
  }

  final List<K> keys;
  final Map<K, int> _firstIndices = {};

  int get uniqueCount => _firstIndices.length;
  int indexOf(K key) => _firstIndices[key] ?? -1;
}

/// Adds selection gestures without moving the row or taking over its tap.
class BatchSelectionGesture extends StatefulWidget {
  const BatchSelectionGesture({
    super.key,
    required this.child,
    this.onRangeSelect,
    this.enabled = true,
  });

  static const swipeThreshold = 32.0;

  final Widget child;
  final VoidCallback? onRangeSelect;
  final bool enabled;

  @override
  State<BatchSelectionGesture> createState() => _BatchSelectionGestureState();
}

class _BatchSelectionGestureState extends State<BatchSelectionGesture> {
  double _startX = 0;
  bool _rangeSelected = false;

  @override
  Widget build(BuildContext context) {
    final canSwipe = widget.enabled && widget.onRangeSelect != null;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: canSwipe
          ? (details) {
              _startX = details.globalPosition.dx;
              _rangeSelected = false;
            }
          : null,
      onHorizontalDragUpdate: canSwipe
          ? (details) {
              if (!widget.enabled || _rangeSelected) return;
              if (details.globalPosition.dx - _startX <=
                  -BatchSelectionGesture.swipeThreshold) {
                _rangeSelected = true;
                HapticFeedback.selectionClick();
                widget.onRangeSelect?.call();
              }
            }
          : null,
      child: widget.child,
    );
  }
}
