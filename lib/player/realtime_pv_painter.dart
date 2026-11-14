import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'realtime_pv_model.dart';

// Palettes adapted from JIZURA v0.13.0 src/04_styles.js (MIT; see notices).
const _palettes = [
  (Color(0xff060607), Color(0xfff5eeea), Color(0xfff5a50c)),
  (Color(0xffece9e3), Color(0xff1b2350), Color(0xffc2185b)),
  (Color(0xfff4d21f), Color(0xff141414), Color(0xffe0231c)),
  (Color(0xff150509), Color(0xffff9db6), Color(0xffff3d6e)),
];

/// TextPainter performs shaping/bidi/line breaks. Rust's UTF-16 grapheme ranges
/// select the shaped boxes, so emoji and combining sequences remain intact.
class RealtimePvPainter extends CustomPainter {
  RealtimePvPainter({
    required this.model,
    required this.position,
    this.audioPosition,
    required this.title,
    required this.direction,
    required this.reduced,
    required this.translation,
    required this.romanization,
    this.fontFamily,
  }) : super(repaint: position);

  final RealtimePvModel model;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration>? audioPosition;
  final String title;
  final TextDirection direction;
  final bool reduced, translation, romanization;
  final String? fontFamily;
  final _cache = <int, _SceneText>{};
  int? _paletteIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = model.frame(
      position.value,
      reduced: reduced,
      audioPosition: audioPosition?.value,
    );
    final primary = frame[0].toInt();
    final paletteIndex = primary < 0 ? 0 : model.cuts[primary].palette;
    final palette = _palettes[paletteIndex];
    if (_paletteIndex != paletteIndex) {
      dispose();
      _paletteIndex = paletteIndex;
    }
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.$1);
    // Fit the complete designed frame even when Android denies orientation
    // requests (large-screen multi-window); never crop lyrics or controls.
    final scale = (size.width / 1600).clamp(0.0, size.height / 900);
    if (scale <= 0) return;
    canvas.save();
    canvas.translate(
      (size.width - 1600 * scale) / 2,
      (size.height - 900 * scale) / 2,
    );
    canvas.scale(scale);
    canvas.clipRect(const Rect.fromLTWH(0, 0, 1600, 900));
    _background(
      canvas,
      palette,
      primary < 0 ? 0 : frame[10].round(),
      primary < 0 ? 0 : frame[8],
      primary < 0 ? 0 : frame[9],
    );
    final visible = <int>{};
    final count = [
      for (var s = 0; s < 4; s++)
        if (frame[s * model.stride] >= 0) s,
    ].length;
    for (var slot = 0; slot < 4; slot++) {
      final offset = slot * model.stride;
      final index = frame[offset].toInt();
      if (index < 0) continue;
      visible.add(index);
      final cut = model.cuts[index];
      if (!reduced && frame[offset + 14] < 1 && cut.previous != null) {
        final previous = cut.previous!;
        visible.add(previous);
        _cache.putIfAbsent(
          previous,
          () => _SceneText(
            model.cuts[previous],
            palette.$2,
            direction,
            fontFamily,
          ),
        );
      }
      final text = _cache.putIfAbsent(
        index,
        () => _SceneText(cut, palette.$2, direction, fontFamily),
      );
      _scene(canvas, frame, offset, cut, text, slot, count, palette);
    }
    for (final index in _cache.keys.toList()) {
      if (!visible.contains(index)) _cache.remove(index)!.dispose();
    }
    if (primary < 0) {
      _label(
        canvas,
        title,
        const Offset(800, 430),
        58,
        palette.$2,
        centered: true,
      );
    }
    canvas.restore();
  }

  void _background(
    Canvas canvas,
    (Color, Color, Color) palette,
    int layout,
    double x,
    double y,
  ) {
    final ink = Paint()
      ..color = palette.$2.withValues(alpha: .10)
      ..strokeWidth = 2;
    canvas.save();
    canvas.translate(x * 1600, y * 900);
    if (layout.isEven) {
      ink.style = PaintingStyle.stroke;
      canvas.drawCircle(const Offset(1320, 360), 250, ink);
      canvas.drawCircle(const Offset(1320, 360), 310, ink);
      canvas.drawCircle(const Offset(1320, 360), 370, ink);
    } else {
      for (var i = -4; i < 14; i++) {
        canvas.drawLine(Offset(i * 160, 0), Offset(i * 160 + 600, 900), ink);
      }
    }
    // Fixed paper rules, no random flicker or full-screen flashes.
    ink.color = palette.$2.withValues(alpha: .035);
    for (var y = 0.0; y < 900; y += 12) {
      canvas.drawLine(Offset(0, y), Offset(1600, y), ink);
    }
    canvas.restore();
    final accent = Paint()..color = palette.$3;
    canvas.drawRect(const Rect.fromLTWH(88, 164, 100, 8), accent);
    canvas.drawRect(const Rect.fromLTWH(1480, 660, 8, 78), accent);
  }

  void _scene(
    Canvas canvas,
    List<double> frame,
    int offset,
    RealtimePvCut cut,
    _SceneText text,
    int slot,
    int count,
    (Color, Color, Color) palette,
  ) {
    final background = cut.line.isBG;
    final layout = frame[offset + 10].round();
    final multiple = count > 1;
    var scale =
        frame[offset + 4] *
        (background
            ? .52
            : multiple
            ? .68
            : 1.0);
    final baseX = multiple
        ? (cut.line.isDuet ? 960.0 : 640.0)
        : switch (layout) {
            2 => 690.0,
            3 => 910.0,
            _ => 800.0,
          };
    var baseY = 420.0;
    if (multiple) {
      final notesHeight =
          (translation ? text.translation?.height ?? 0 : 0) +
          (romanization ? text.romanization?.height ?? 0 : 0) +
          50;
      final rowHeight = 480 / count;
      scale = scale.clamp(
        0.0,
        (rowHeight - 24) / (text.main.height + notesHeight),
      );
      baseY = 220 + slot * rowHeight + text.main.height * scale / 2;
    }
    canvas.save();
    canvas.translate(
      baseX + frame[offset + 2] * 1600,
      baseY + frame[offset + 3] * 900,
    );
    canvas.rotate(frame[offset + 5]);
    canvas.scale(scale);
    final origin = Offset(-text.main.width / 2, -text.main.height / 2);
    final alpha = frame[offset + 1] * (background ? .7 : 1.0);
    // Color filters only modulate opacity; masks below use shaped glyph boxes.
    canvas.saveLayer(
      const Rect.fromLTWH(-850, -480, 1700, 960),
      Paint()..color = Colors.white.withValues(alpha: alpha),
    );
    if (!reduced && layout == 5 && !multiple) {
      canvas.save();
      canvas.scale(1.35);
      text.ghost.paint(canvas, origin + const Offset(0, -100));
      canvas.restore();
    }
    if (layout == 4) {
      canvas.drawRect(
        (origin & text.main.size).inflate(36),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = palette.$3,
      );
    }
    final morph = frame[offset + 14];
    final previous = !reduced && morph < 1 && cut.previous != null
        ? _cache[cut.previous]
        : null;
    final animated =
        !reduced &&
        text.shapeBoxes.isNotEmpty &&
        direction != TextDirection.rtl &&
        (morph < 1 ||
            (cut.previous == null &&
                cut.entrance != 0 &&
                frame[offset + 7] > 0));
    if (animated) {
      if (previous != null) {
        final used = cut.shapes.map((s) => s.$3).toSet();
        for (var i = 0; i < previous.shapeBoxes.length; i++) {
          if (used.contains(i)) continue;
          final box = previous.shapeBoxes[i];
          if (box == null) continue;
          final oldOrigin = Offset(
            -previous.main.width / 2,
            -previous.main.height / 2,
          );
          final oldSize = previous.main.text!.style!.fontSize!;
          _glyph(
            canvas,
            previous,
            box,
            oldOrigin,
            box.center + oldOrigin + Offset(0, frame[offset + 18] * oldSize),
            frame[offset + 16],
            frame[offset + 17],
            0,
            frame[offset + 15],
            frame[offset + 19] * oldSize,
          );
        }
      }
      final fontSize = text.main.text!.style!.fontSize!;
      for (var i = 0; i < text.shapeBoxes.length; i++) {
        final box = text.shapeBoxes[i];
        if (box == null) continue;
        final m =
            offset + model.motionOffset + i * RealtimePvModel.glyphMotionWidth;
        var at = box.center + origin;
        var ratio = 1.0;
        final oldIndex = cut.shapes[i].$3;
        if (previous != null &&
            oldIndex >= 0 &&
            oldIndex < previous.shapeBoxes.length) {
          final old = previous.shapeBoxes[oldIndex];
          if (old != null) {
            at = Offset.lerp(
              old.center -
                  Offset(previous.main.width / 2, previous.main.height / 2),
              at,
              morph,
            )!;
            final oldRatio = previous.main.text!.style!.fontSize! / fontSize;
            ratio = ui.lerpDouble(oldRatio, 1, morph)!;
          }
        }
        _glyph(
          canvas,
          text,
          box,
          origin,
          at + Offset(frame[m], frame[m + 1]) * fontSize,
          frame[m + 2] * ratio,
          frame[m + 3] * ratio,
          frame[m + 4],
          frame[m + 5],
          frame[m + 6] * fontSize,
          frame: frame,
          offset: offset,
        );
      }
    } else {
      text.main.paint(canvas, origin);
      _highlight(canvas, text, frame, offset, origin);
    }
    var noteY = origin.dy + text.main.height + 26;
    for (final note in [
      if (romanization) text.romanization,
      if (translation) text.translation,
    ]) {
      if (note == null) continue;
      note.paint(canvas, Offset(-note.width / 2, noteY));
      noteY += note.height + 12;
    }
    canvas.restore();
    canvas.restore();
  }

  void _glyph(
    Canvas canvas,
    _SceneText text,
    Rect box,
    Offset origin,
    Offset at,
    double sx,
    double sy,
    double rotation,
    double alpha,
    double blur, {
    List<double>? frame,
    int offset = 0,
  }) {
    if (alpha <= .001 || sx.abs() < .001 || sy.abs() < .001) return;
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate(rotation);
    canvas.scale(sx, sy);
    canvas.translate(-box.center.dx - origin.dx, -box.center.dy - origin.dy);
    final rect = box.shift(origin);
    // Clip shaped runs before the filtered layer; no per-character reshaping.
    canvas.saveLayer(
      rect.inflate(blur * 3 + 2),
      Paint()
        ..color = Colors.white.withValues(alpha: alpha.clamp(0, 1))
        ..imageFilter = blur > .4
            ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
            : null,
    );
    canvas.clipRect(rect);
    text.main.paint(canvas, origin);
    if (frame != null) {
      _highlight(canvas, text, frame, offset, origin, clip: box);
    }
    canvas.restore();
    canvas.restore();
  }

  void _highlight(
    Canvas canvas,
    _SceneText text,
    List<double> frame,
    int offset,
    Offset origin, {
    Rect? clip,
  }) {
    for (var g = 0; g < text.boxes.length; g++) {
      final fill = frame[offset + RealtimePvModel.frameHeaderSize + g];
      if (fill <= 0) continue;
      for (final box in text.boxes[g]) {
        if (clip != null && !clip.overlaps(box.toRect())) continue;
        final rect = box.toRect().shift(origin);
        final left = box.direction == TextDirection.rtl
            ? rect.right - rect.width * fill
            : rect.left;
        canvas.save();
        canvas.clipRect(
          Rect.fromLTWH(left, rect.top, rect.width * fill, rect.height),
        );
        text.bright.paint(canvas, origin);
        canvas.restore();
      }
    }
  }

  void _label(
    Canvas canvas,
    String text,
    Offset at,
    double size,
    Color color, {
    bool centered = false,
  }) {
    final painter = TextPainter(
      textDirection: direction,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: fontFamily,
          color: color,
          fontSize: size,
          fontWeight: FontWeight.w700,
        ),
      ),
    )..layout(maxWidth: 1250);
    painter.paint(
      canvas,
      centered ? at - Offset(painter.width / 2, painter.height / 2) : at,
    );
    painter.dispose();
  }

  void dispose() {
    for (final text in _cache.values) {
      text.dispose();
    }
    _cache.clear();
  }

  @override
  bool shouldRepaint(RealtimePvPainter oldDelegate) => true;
}

class _SceneText {
  _SceneText(
    RealtimePvCut cut,
    Color color,
    TextDirection direction,
    this.fontFamily,
  ) {
    final timed = cut.glyphs.isNotEmpty;
    main = _make(
      cut.line.text,
      timed ? color.withValues(alpha: .30) : color,
      138,
      direction,
    );
    if (main.height > 390) {
      final fontSize = 138 * 390 / main.height;
      main.dispose();
      main = _make(
        cut.line.text,
        timed ? color.withValues(alpha: .30) : color,
        fontSize,
        direction,
      );
    }
    bright = _make(
      cut.line.text,
      color,
      main.text!.style!.fontSize!,
      direction,
    );
    ghost = _make(
      cut.line.text,
      color.withValues(alpha: .055),
      main.text!.style!.fontSize!,
      direction,
    );
    boxes = [
      for (final range in cut.glyphs)
        main.getBoxesForSelection(
          TextSelection(baseOffset: range.$1, extentOffset: range.$2),
        ),
    ];
    shapeBoxes = [
      for (final range in cut.shapes)
        _bounds(
          main.getBoxesForSelection(
            TextSelection(baseOffset: range.$1, extentOffset: range.$2),
          ),
        ),
    ];
    translation = _note(cut.line.translation, color, direction);
    romanization = _note(
      cut.line.romanization,
      color.withValues(alpha: .7),
      direction,
    );
  }

  late TextPainter main, bright, ghost;
  final String? fontFamily;
  late final List<List<TextBox>> boxes;
  late final List<Rect?> shapeBoxes;

  Rect? _bounds(List<TextBox> boxes) => boxes.isEmpty
      ? null
      : boxes.map((b) => b.toRect()).reduce((a, b) => a.expandToInclude(b));
  TextPainter? translation, romanization;

  TextPainter _make(
    String text,
    Color color,
    double size,
    TextDirection direction,
  ) => TextPainter(
    textDirection: direction,
    textAlign: TextAlign.center,
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        height: 1.18,
        fontWeight: FontWeight.w900,
        color: color,
      ),
    ),
  )..layout(maxWidth: 1230);

  TextPainter? _note(String? text, Color color, TextDirection direction) =>
      text == null || text.isEmpty ? null : _make(text, color, 32, direction);

  void dispose() {
    main.dispose();
    bright.dispose();
    ghost.dispose();
    translation?.dispose();
    romanization?.dispose();
  }
}
