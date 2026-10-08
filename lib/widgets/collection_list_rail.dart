import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'alphabetic_rail.dart';

/// Align the index with the painted song sliver, inside its bounded content.
/// The header, toolbar, footer and player never become part of the index area.
class CollectionListRail extends StatefulWidget {
  const CollectionListRail({
    super.key,
    required this.child,
    required this.sliverKey,
    required this.enabled,
    required this.sections,
    required this.onSelect,
    required this.right,
    required this.minimumTop,
    required this.bottomClearance,
  });

  final Widget child;
  final GlobalKey sliverKey;
  final bool enabled;
  final Map<String, int> sections;
  final ValueChanged<int> onSelect;
  final double right, minimumTop, bottomClearance;

  @override
  State<CollectionListRail> createState() => _CollectionListRailState();
}

class _CollectionListRailState extends State<CollectionListRail> {
  final _boundsKey = GlobalKey();
  Rect? _painted;
  Size? _measuredSize;
  bool _queued = false;

  void _scheduleMeasure() {
    if (_queued || !widget.enabled) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted || !widget.enabled) return;
      final sliver = widget.sliverKey.currentContext?.findRenderObject();
      final bounds = _boundsKey.currentContext?.findRenderObject();
      Rect? painted;
      if (sliver is RenderSliver && bounds is RenderBox && bounds.hasSize) {
        final geometry = sliver.geometry;
        if (geometry != null && geometry.paintExtent > 0) {
          final origin = MatrixUtils.transformPoint(
            sliver.getTransformTo(bounds),
            Offset.zero,
          );
          final top = math.max(
            widget.minimumTop,
            origin.dy + geometry.paintOrigin,
          );
          final bottom = math.min(
            bounds.size.height - widget.bottomClearance,
            origin.dy + geometry.paintOrigin + geometry.paintExtent,
          );
          if (bottom - top >= 24) {
            painted = Rect.fromLTRB(0, top, bounds.size.width, bottom);
          }
        }
      }
      final size = bounds is RenderBox && bounds.hasSize ? bounds.size : null;
      if (_painted != painted || _measuredSize != size) {
        setState(() {
          _painted = painted;
          _measuredSize = size;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMeasure();
    return LayoutBuilder(
      builder: (context, constraints) {
        final painted = widget.enabled && _measuredSize == constraints.biggest
            ? _painted
            : null;
        return SizedBox(
          key: _boundsKey,
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth == 0) _scheduleMeasure();
              return false;
            },
            child: AlphabeticRail(
              reserveSpace: false,
              sections: painted == null ? const {} : widget.sections,
              onSelect: widget.onSelect,
              right: widget.right,
              top: painted?.top ?? 0,
              bottom: painted == null
                  ? 0
                  : constraints.maxHeight - painted.bottom,
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
