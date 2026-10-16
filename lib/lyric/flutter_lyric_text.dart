import 'dart:ffi' hide Size;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../data/lyric/lyric_line.dart';
import 'native_lyric_timeline.dart';

Size measureNativeLyric({
  required String text,
  required TextStyle style,
  required TextScaler textScaler,
  required TextDirection direction,
  double width = 8192,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textScaler: textScaler,
    textDirection: direction,
  )..layout(maxWidth: width);
  final size = painter.size;
  painter.dispose();
  return size;
}

// Keep the shared row API while the archived native tools remain available.
class NativePlainLyric extends StatelessWidget {
  const NativePlainLyric(
    this.text, {
    super.key,
    required this.style,
    this.textAlign = TextAlign.left,
    this.paintInk,
  });
  final String text;
  final TextStyle style;
  TextStyle get effectiveStyle => paintInk == null
      ? style
      : style.copyWith(color: paintInk!.value.brightColor);
  final ValueListenable<LyricTextInk>? paintInk;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    return paintInk == null
        ? Text(text, style: style, textAlign: textAlign)
        : _LyricPlainInk(
            ink: paintInk!,
            child: _LyricLivePlainText(
              text,
              style: style,
              textAlign: textAlign,
              ink: paintInk!,
            ),
          );
  }
}

class _LyricLivePlainText extends Text {
  const _LyricLivePlainText(
    super.data, {
    required super.style,
    required super.textAlign,
    required this.ink,
  });
  final ValueListenable<LyricTextInk> ink;

  @override
  TextStyle? get style => super.style?.copyWith(color: ink.value.brightColor);
}

class LyricTextInk {
  const LyricTextInk({
    required this.dimColor,
    required this.brightColor,
    required this.activity,
  });
  final Color dimColor, brightColor;
  final double activity;
}

class _LyricPlainInk extends SingleChildRenderObjectWidget {
  const _LyricPlainInk({required this.ink, required super.child});
  final ValueListenable<LyricTextInk> ink;

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderLyricPlainInk(ink);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLyricPlainInk renderObject,
  ) => renderObject.updateInk(ink);
}

class _RenderLyricPlainInk extends RenderProxyBox {
  _RenderLyricPlainInk(this._ink);
  ValueListenable<LyricTextInk> _ink;

  void updateInk(ValueListenable<LyricTextInk> ink) {
    if (_ink != ink) {
      if (attached) _ink.removeListener(_syncInk);
      _ink = ink;
      if (attached) _ink.addListener(_syncInk);
    }
    _syncInk();
  }

  void _syncInk() {
    void tint(RenderObject object) {
      if (object is RenderParagraph) {
        final source = object.text as TextSpan;
        final color = _ink.value.brightColor;
        if (source.style?.color == color) return;
        object.text = TextSpan(
          text: source.text,
          style: source.style?.copyWith(color: color),
          children: source.children,
          locale: source.locale,
          semanticsLabel: source.semanticsLabel,
          semanticsIdentifier: source.semanticsIdentifier,
          spellOut: source.spellOut,
        );
      } else {
        object.visitChildren(tint);
      }
    }

    visitChildren(tint);
  }

  @override
  void performLayout() {
    super.performLayout();
    _syncInk();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _ink.addListener(_syncInk);
    _syncInk();
  }

  @override
  void detach() {
    _ink.removeListener(_syncInk);
    super.detach();
  }
}

class FlutterLyricText extends StatefulWidget {
  const FlutterLyricText({
    super.key,
    required this.line,
    required this.position,
    required this.style,
    required this.dimColor,
    required this.brightColor,
    this.textAlign = TextAlign.left,
    this.activity = 1,
    this.frozenPosition,
    this.paintInk,
    this.maxLines,
  });
  final LyricLine line;
  final ValueNotifier<Duration> position;
  final TextStyle style;
  final Color dimColor, brightColor;
  Color get effectiveDimColor => paintInk?.value.dimColor ?? dimColor;
  Color get effectiveBrightColor => paintInk?.value.brightColor ?? brightColor;
  final TextAlign textAlign;
  final double activity;
  double get effectiveActivity => paintInk?.value.activity ?? activity;
  final ValueListenable<LyricTextInk>? paintInk;
  final Duration? frozenPosition;
  final int? maxLines;

  @override
  State<FlutterLyricText> createState() => _FlutterLyricTextState();
}

class _FlutterLyricTextState extends State<FlutterLyricText> {
  _LyricLayout? _layout;
  Object? _signature;
  late final _repaint = _LyricTextRepaint(() => widget);
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _repaint.update(_reduceMotion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _repaint.update(_reduceMotion);
  }

  @override
  void didUpdateWidget(covariant FlutterLyricText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _repaint.update(_reduceMotion);
  }

  @override
  void dispose() {
    _repaint.dispose();
    _layout?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final width = constraints.hasBoundedWidth ? constraints.maxWidth : 8192.0;
      final signature = (
        widget.line,
        widget.style.copyWith(color: Colors.white, shadows: const []),
        widget.textAlign,
        scaler,
        direction,
        width,
        ratio,
        widget.maxLines,
      );
      if (_signature != signature) {
        _layout?.dispose();
        _layout = _LyricLayout(
          widget.line,
          widget.style,
          widget.textAlign,
          scaler,
          direction,
          width,
          ratio,
          maxLines: widget.maxLines,
        );
        _signature = signature;
      }
      final layout = _layout!;
      return Semantics(
        label: widget.line.text,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size(
              constraints.hasBoundedWidth ? width : layout.text.width,
              layout.height,
            ),
            painter: _LyricPainter(
              layout,
              widget,
              MediaQuery.disableAnimationsOf(context),
              _repaint,
            ),
          ),
        ),
      );
    },
  );
}

class _LyricTextRepaint extends ChangeNotifier {
  _LyricTextRepaint(this._widget);
  final ValueGetter<FlutterLyricText> _widget;
  ValueListenable<LyricTextInk>? _ink;
  ValueNotifier<Duration>? _position;
  bool _reduceMotion = false;

  void update(bool reduceMotion) {
    _reduceMotion = reduceMotion;
    final widget = _widget();
    if (_ink != widget.paintInk) {
      _ink?.removeListener(_onInk);
      _ink = widget.paintInk;
      _ink?.addListener(_onInk);
    }
    final position =
        widget.frozenPosition == null &&
            widget.effectiveActivity > 0 &&
            !(widget.effectiveDimColor == widget.effectiveBrightColor &&
                reduceMotion)
        ? widget.position
        : null;
    if (_position != position) {
      _position?.removeListener(notifyListeners);
      _position = position;
      _position?.addListener(notifyListeners);
    }
  }

  void _onInk() {
    update(_reduceMotion);
    notifyListeners();
  }

  @override
  void dispose() {
    _ink?.removeListener(_onInk);
    _position?.removeListener(notifyListeners);
    super.dispose();
  }
}

class _LyricPiece {
  _LyricPiece(this.rect, this.word);
  final Rect rect;
  final int word;
}

class _RubyLabel {
  _RubyLabel(this.layout, this.offset);
  final _LyricLayout layout;
  final Offset offset;
}

class _LyricLayout {
  _LyricLayout(
    LyricLine line,
    TextStyle style,
    TextAlign align,
    TextScaler scaler,
    TextDirection direction,
    double width,
    double ratio, {
    int? maxLines,
  }) {
    final hasRuby = line.words?.any((w) => w.ruby.isNotEmpty) ?? false;
    rubyHeight = hasRuby ? scaler.scale(style.fontSize ?? 28) * .55 : 0;
    final inkStyle = style.copyWith(
      color: Colors.white,
      shadows: const [],
      height: (style.height ?? 1.4) + (hasRuby ? .55 : 0),
    );
    text = TextPainter(
      text: TextSpan(text: line.text, style: inkStyle),
      textAlign: align,
      textDirection: direction,
      textScaler: scaler,
      maxLines: maxLines,
      ellipsis: maxLines == null ? null : '\u2026',
    )..layout(minWidth: width == 8192 ? 0 : width, maxWidth: width);
    final boxes = <double>[];
    final words = line.words ?? <LyricWord>[];
    haloStrengths = [
      for (final word in words)
        NativeLyricMath.motion(0, word.duration.inMicroseconds / 1000, 5),
    ];
    final timings = <double>[
      for (final w in words) ...[
        w.startTime.inMicroseconds.toDouble(),
        w.duration.inMicroseconds.toDouble(),
      ],
    ];
    for (final dynamic entry in NativeLyricMath.glyphPlan(line)) {
      final word = entry['word'] as int;
      final glyphs = entry['glyphs'] as List;
      for (final dynamic glyph in glyphs) {
        final selections = text.getBoxesForSelection(
          TextSelection(
            baseOffset: glyph[0] as int,
            extentOffset: glyph[1] as int,
          ),
        );
        final total = selections.fold<double>(
          0,
          (sum, b) => sum + b.right - b.left,
        );
        var preceding = 0.0;
        for (final box in selections) {
          final rect = box.toRect();
          if (rect.isEmpty) continue;
          pieces.add(_LyricPiece(rect, word));
          boxes.addAll([
            (glyph[2] as num).toDouble(),
            (glyph[3] as num).toDouble(),
            rect.left,
            rect.top,
            rect.right,
            rect.bottom,
            box.direction == TextDirection.rtl ? 1 : 0,
            total,
            preceding,
          ]);
          preceding += rect.width;
        }
      }
      if (words[word].ruby.isNotEmpty && glyphs.isNotEmpty) {
        final spans = text.getBoxesForSelection(
          TextSelection(
            baseOffset: glyphs.first[0] as int,
            extentOffset: glyphs.last[1] as int,
          ),
        );
        if (spans.isNotEmpty) {
          final label = _LyricLayout(
            LyricLine(
              startTime: words[word].startTime,
              text: words[word].ruby.map((w) => w.text).join(),
              words: words[word].ruby,
            ),
            style.copyWith(fontSize: (style.fontSize ?? 28) * .42, height: 1),
            TextAlign.left,
            scaler,
            direction,
            8192,
            ratio,
          );
          final box = spans.first.toRect();
          ruby.add(
            _RubyLabel(
              label,
              Offset(
                (box.center.dx - label.text.width / 2).clamp(
                  0,
                  (width - label.text.width).clamp(0, width),
                ),
                (box.top + rubyHeight - label.height).clamp(0, double.infinity),
              ),
            ),
          );
        }
      }
    }
    frame = NativeLyricFrame(boxes, timings);
    maskValues = frame.masks.asTypedList(frame.boxCount * 5);
    motionValues = frame.motions.asTypedList(frame.wordCount * 3);
    remainder = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & Size(text.width, height)).inflate(8));
    for (final piece in pieces) {
      remainder.addRect(piece.rect.shift(Offset(0, rubyHeight)));
    }
    texture = LyricTextTexture(text, ratio);
  }
  late final TextPainter text;
  late final LyricTextTexture texture;
  late final NativeLyricFrame frame;
  late final Float64List maskValues, motionValues;
  late final Path remainder;
  late final double rubyHeight;
  final pieces = <_LyricPiece>[];
  late final List<double> haloStrengths;
  final ruby = <_RubyLabel>[];
  double get height => text.height + rubyHeight;

  void dispose() {
    texture.dispose();
    text.dispose();
    frame.dispose();
    for (final label in ruby) {
      label.layout.dispose();
    }
  }
}

class _LyricPainter extends CustomPainter {
  _LyricPainter(this.layout, this.widget, this.reduceMotion, Listenable repaint)
    : positionAtBuild = widget.frozenPosition ?? widget.position.value,
      dimAtBuild = widget.effectiveDimColor,
      brightAtBuild = widget.effectiveBrightColor,
      activityAtBuild = widget.effectiveActivity,
      super(repaint: repaint);
  final _LyricLayout layout;
  final FlutterLyricText widget;
  final bool reduceMotion;
  final Duration positionAtBuild;
  final Color dimAtBuild, brightAtBuild;
  final double activityAtBuild;

  @override
  void paint(Canvas canvas, Size size) => _paintLayout(canvas, size, layout);

  void _paintLayout(Canvas canvas, Size size, _LyricLayout layout) {
    final activity = widget.effectiveActivity.clamp(0.0, 1.0);
    final amplitude = reduceMotion
        ? 0.0
        : (widget.style.fontSize ?? 28) * .05 * activity;
    if (widget.effectiveDimColor == widget.effectiveBrightColor &&
        (reduceMotion || activity == 0)) {
      _ink(
        canvas,
        Offset.zero & size,
        Paint()..color = widget.effectiveDimColor,
        layout.texture,
        Offset(0, layout.rubyHeight),
      );
      for (final label in layout.ruby) {
        canvas.save();
        canvas.translate(label.offset.dx, label.offset.dy);
        _paintLayout(
          canvas,
          Size(label.layout.text.width, label.layout.height),
          label.layout,
        );
        canvas.restore();
      }
      return;
    }
    layout.frame.update(
      widget.frozenPosition ?? widget.position.value,
      amplitude,
      activity,
    );
    final masks = layout.maskValues;
    final motions = layout.motionValues;
    final bounds = Offset.zero & size;
    final inkOffset = Offset(0, layout.rubyHeight);

    // Untimed characters use the dim ink. Timed regions are excluded so each
    // glyph receives one alpha coverage, including partially released tails.
    canvas.save();
    canvas.clipPath(layout.remainder, doAntiAlias: false);
    _ink(
      canvas,
      bounds,
      Paint()..color = widget.effectiveDimColor,
      layout.texture,
      inkOffset,
    );
    canvas.restore();

    for (var i = 0; i < layout.pieces.length; i++) {
      final piece = layout.pieces[i];
      final rect = piece.rect.shift(inkOffset);
      final m = piece.word * 3;
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy + motions[m + 1]);
      final scale = reduceMotion ? 1.0 : motions[m + 2];
      canvas.scale(scale);
      canvas.translate(-rect.center.dx, -rect.center.dy);
      final progress = masks[i * 5];
      final paint = Paint();
      if (progress <= 0 ||
          progress >= 1 ||
          widget.effectiveDimColor == widget.effectiveBrightColor) {
        paint.color = progress >= 1
            ? widget.effectiveBrightColor
            : widget.effectiveDimColor;
      } else {
        paint.shader = ui.Gradient.linear(
          Offset(masks[i * 5 + 1], rect.center.dy),
          Offset(masks[i * 5 + 2], rect.center.dy),
          [widget.effectiveBrightColor, widget.effectiveDimColor],
        );
      }
      final glow =
          ((scale - 1) / .035).clamp(0.0, 1.0) *
          layout.haloStrengths[piece.word];
      if (glow > .001 &&
          widget.effectiveBrightColor != widget.effectiveDimColor) {
        // A restrained halo behind crisp ink, sized with the laid-out glyph
        // rather than a fixed blur at every font size. Use the karaoke mask
        // for the halo too, so unsung portions do not receive full bright ink.
        final sigma = (rect.height * .035).clamp(.5, 2.0);
        canvas.saveLayer(
          rect.inflate(sigma * 3 + 2),
          Paint()
            ..color = Color.fromRGBO(255, 255, 255, glow * .4)
            ..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        );
        canvas.clipRect(rect, doAntiAlias: false);
        _ink(canvas, rect, paint, layout.texture, inkOffset);
        canvas.restore();
      }
      canvas.clipRect(rect, doAntiAlias: false);
      _ink(canvas, rect, paint, layout.texture, inkOffset);
      canvas.restore();
    }
    for (final label in layout.ruby) {
      canvas.save();
      canvas.translate(label.offset.dx, label.offset.dy);
      _paintLayout(
        canvas,
        Size(label.layout.text.width, label.layout.height),
        label.layout,
      );
      canvas.restore();
    }
  }

  void _ink(
    Canvas canvas,
    Rect bounds,
    Paint color,
    LyricTextTexture texture,
    Offset offset,
  ) {
    if (color.shader == null) {
      texture.paint(canvas, offset, color: color.color);
      return;
    }
    assert(() {
      LyricTextTexture.debugInkLayers++;
      return true;
    }());
    canvas.saveLayer(bounds.inflate(2), Paint());
    texture.paint(canvas, offset);
    canvas.drawRect(bounds.inflate(2), color..blendMode = BlendMode.srcIn);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LyricPainter old) =>
      old.layout != layout ||
      old.dimAtBuild != widget.effectiveDimColor ||
      old.brightAtBuild != widget.effectiveBrightColor ||
      old.activityAtBuild != widget.effectiveActivity ||
      old.widget.paintInk != widget.paintInk ||
      old.widget.position != widget.position ||
      old.positionAtBuild != positionAtBuild ||
      old.widget.frozenPosition != widget.frozenPosition ||
      old.reduceMotion != reduceMotion;
}

/// Rasterize at device resolution once; transforms sample the same glyph ink
/// instead of snapping freshly rasterized text to different pixel positions.
class LyricTextTexture {
  static int debugRasterizations = 0;
  static int debugInkLayers = 0;

  LyricTextTexture(TextPainter text, double ratio) {
    assert(() {
      debugRasterizations++;
      return true;
    }());
    final density = ratio.isFinite && ratio > 0 ? ratio : 1.0;
    const padding = 2.0;
    final width = ((text.width + padding * 2) * density).ceil().clamp(1, 32768);
    final height = ((text.height + padding * 2) * density).ceil().clamp(
      1,
      32768,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(density);
    text.paint(canvas, const Offset(padding, padding));
    final picture = recorder.endRecording();
    try {
      _image = picture.toImageSync(width, height);
    } finally {
      picture.dispose();
    }
    _destination = Rect.fromLTWH(
      -padding,
      -padding,
      width / density,
      height / density,
    );
  }

  late final ui.Image _image;
  late final Rect _destination;
  final _paint = Paint()..filterQuality = FilterQuality.low;
  Color? _color;

  void paint(Canvas canvas, Offset offset, {Color? color}) {
    if (_color != color) {
      _color = color;
      _paint.colorFilter = color == null
          ? null
          : ColorFilter.mode(color, BlendMode.srcIn);
    }
    canvas.drawImageRect(
      _image,
      Rect.fromLTWH(0, 0, _image.width.toDouble(), _image.height.toDouble()),
      _destination.shift(offset),
      _paint,
    );
  }

  void dispose() => _image.dispose();
}
