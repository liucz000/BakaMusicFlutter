import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'native_lyric_timeline.dart';

class LyricViewportEdgeBlur extends SingleChildRenderObjectWidget {
  const LyricViewportEdgeBlur({
    super.key,
    required super.child,
    this.enabled = true,
  });
  final bool enabled;

  @override
  RenderLyricEdgeViewport createRenderObject(BuildContext context) =>
      RenderLyricEdgeViewport(enabled && !MediaQuery.highContrastOf(context));

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLyricEdgeViewport renderObject,
  ) {
    renderObject.enabled = enabled && !MediaQuery.highContrastOf(context);
  }
}

class RenderLyricEdgeViewport extends RenderProxyBox {
  RenderLyricEdgeViewport(this._enabled);
  bool _enabled;
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    void invalidate(RenderObject object) {
      if (object is RenderLyricEdgeBlurLine) object.markNeedsPaint();
      object.visitChildren(invalidate);
    }

    visitChildren(invalidate);
    markNeedsPaint();
  }
}

class LyricEdgeBlurLine extends SingleChildRenderObjectWidget {
  const LyricEdgeBlurLine({
    super.key,
    required super.child,
    this.active = false,
  });
  final bool active;

  @override
  RenderLyricEdgeBlurLine createRenderObject(BuildContext context) =>
      RenderLyricEdgeBlurLine(active);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderLyricEdgeBlurLine renderObject,
  ) {
    renderObject.active = active;
  }
}

class RenderLyricEdgeBlurLine extends RenderProxyBox {
  RenderLyricEdgeBlurLine(this._active);
  bool _active;
  double _blur = 0;
  double get blur => _blur;
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    RenderObject? ancestor = parent;
    while (ancestor != null && ancestor is! RenderLyricEdgeViewport) {
      ancestor = ancestor.parent;
    }
    _blur = 0;
    if (!_active &&
        ancestor is RenderLyricEdgeViewport &&
        ancestor.enabled &&
        ancestor.hasSize) {
      final bounds = MatrixUtils.transformRect(
        getTransformTo(ancestor),
        Offset.zero & size,
      );
      _blur = NativeLyricMath.edgeBlur(
        bounds.center.dy,
        ancestor.size.height,
        0,
      );
    }
    if (_blur <= 0 || child == null) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    final filter = ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur);
    final filterLayer = layer is ImageFilterLayer
        ? layer! as ImageFilterLayer
        : ImageFilterLayer();
    filterLayer.imageFilter = filter;
    filterLayer.offset = offset;
    layer = filterLayer;
    context.pushLayer(
      filterLayer,
      super.paint,
      Offset.zero,
      childPaintBounds: paintBounds,
    );
  }
}
