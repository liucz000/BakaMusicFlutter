import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'realtime_pv_model.dart';
import 'realtime_pv_glyph_ink.dart';
import 'realtime_pv_graphics_painter.dart';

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
  final _backgrounds = <bool, ui.Picture>{};
  TextPainter? _titlePainter;
  int? _paletteIndex;

  _SceneText _shape(int index, Color ink) {
    final text = _SceneText(model.cuts[index], ink, direction, fontFamily);
    try {
      if (model.cuts[index].shapes.isNotEmpty) {
        model.setGeometry(index, text.geometry(model.cuts[index]));
      }
    } catch (_) {
      text.dispose();
      rethrow;
    }
    return text;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final frame = model.frame(
      position.value,
      reduced: reduced,
      audioPosition: audioPosition?.value,
    );
    final primary = frame[0].toInt();
    final paletteIndex = primary < 0 ? 0 : model.cuts[primary].palette;
    final colors = model.palettes[paletteIndex];
    final palette = (Color(colors[0]), Color(colors[1]), Color(colors[2]));
    if (_paletteIndex != paletteIndex) {
      dispose();
      _paletteIndex = paletteIndex;
    }
    var shaped = false;
    for (var s = 0; s < 4; s++) {
      final index = frame[s * model.stride].toInt();
      if (index < 0) continue;
      final previous = frame[s * model.stride + 14] < 1
          ? model.cuts[index].previous
          : null;
      if (!_cache.containsKey(index)) {
        _cache[index] = _shape(index, palette.$2);
        shaped = true;
      }
      if (previous != null && !_cache.containsKey(previous)) {
        _cache[previous] = _shape(previous, palette.$2);
        shaped = true;
      }
    }
    if (shaped) {
      model.frame(
        position.value,
        reduced: reduced,
        audioPosition: audioPosition?.value,
      );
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
    canvas.save();
    if (primary >= 0) {
      canvas.translate(800 + frame[61], 450 + frame[62]);
      canvas.rotate(frame[63]);
      canvas.scale(frame[64] * frame[65], frame[64] * frame[66]);
      canvas.skew(math.tan(frame[67]), 0);
      canvas.translate(-800, -450);
    }
    final cameraBlur = primary < 0 ? 0.0 : frame[68];
    if (cameraBlur > .4) {
      canvas.saveLayer(
        const Rect.fromLTWH(0, 0, 1600, 900),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: cameraBlur,
            sigmaY: cameraBlur,
          ),
      );
    } else {
      canvas.save();
    }
    _background(
      canvas,
      palette,
      primary < 0 ? 0 : frame[10].round(),
      primary < 0 ? 0 : frame[8],
      primary < 0 ? 0 : frame[9],
    );
    final visible = <int>{};
    var count = 0;
    for (var s = 0; s < 4; s++) {
      if (frame[s * model.stride] >= 0 && frame[s * model.stride + 60] == 0) {
        count++;
      }
    }
    var voiceSlot = 0;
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
      _scene(
        canvas,
        frame,
        offset,
        cut,
        text,
        frame[offset + 60] == 1 ? 0 : voiceSlot++,
        count,
        palette,
      );
    }
    _cache.removeWhere((index, text) {
      if (visible.contains(index)) return false;
      text.dispose();
      return true;
    });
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
    canvas.restore();
    canvas.restore();
  }

  void _background(
    Canvas canvas,
    (Color, Color, Color) palette,
    int layout,
    double x,
    double y,
  ) {
    final picture = _backgrounds.putIfAbsent(layout.isEven, () {
      final recorder = ui.PictureRecorder();
      _paper(Canvas(recorder), palette, layout.isEven);
      return recorder.endRecording();
    });
    canvas.save();
    canvas.translate(x * 1600, y * 900);
    canvas.drawPicture(picture);
    canvas.restore();
    final accent = Paint()..color = palette.$3;
    canvas.drawRect(const Rect.fromLTWH(88, 164, 100, 8), accent);
    canvas.drawRect(const Rect.fromLTWH(1480, 660, 8, 78), accent);
  }

  void _paper(Canvas canvas, (Color, Color, Color) palette, bool circles) {
    final ink = Paint()
      ..color = palette.$2.withValues(alpha: .10)
      ..strokeWidth = 2;
    if (circles) {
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
    _effects(canvas, frame, offset, cut, text, origin, palette.$3);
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

  void _lyric(
    Canvas canvas,
    List<double> frame,
    int offset,
    RealtimePvCut cut,
    _SceneText text,
    Offset origin,
  ) {
    final morph = frame[offset + 14];
    final previous = !reduced && morph < 1 && cut.previous != null
        ? _cache[cut.previous]
        : null;
    final animated =
        !reduced &&
        text.ink.supported &&
        (previous == null || previous.ink.supported) &&
        text.shapeBoxes.isNotEmpty &&
        direction != TextDirection.rtl &&
        (morph < 1 ||
            // Only scatter needs individual exit transforms. Stretch's three
            // trails otherwise replay the whole shaped paragraph per glyph.
            (frame[offset + 60] == 1 && cut.exit == 6) ||
            cut.hold == 1 ||
            cut.hold == 4 ||
            frame[offset + 25].abs() > .00001 ||
            (cut.entrance != 0 && !cut.graphics && frame[offset + 7] > 0));
    if (animated) {
      if (previous != null) {
        for (var i = 0; i < previous.shapeBoxes.length; i++) {
          if (text.matchedPreviousShapes.contains(i)) continue;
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
            highlightIndex: i,
          );
        }
      }
      final fontSize = text.main.text!.style!.fontSize!;
      for (var i = 0; i < text.shapeBoxes.length; i++) {
        final box = text.shapeBoxes[i];
        if (box == null) continue;
        final m =
            offset + model.motionOffset + i * RealtimePvModel.glyphMotionWidth;
        var at =
            box.center +
            origin +
            Offset(
              (i - (text.shapeBoxes.length - 1) / 2) *
                  frame[offset + 25] *
                  fontSize,
              0,
            );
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
          skew: frame[m + 7],
          color: frame[m + 12] < 0 ? null : Color(frame[m + 12].round()),
          replacement: frame[m + 13].round(),
          glyphClip: Rect.fromLTRB(
            frame[m + 8],
            frame[m + 10],
            frame[m + 9],
            frame[m + 11],
          ),
          frame: frame,
          offset: offset,
          highlightIndex: i,
        );
      }
    } else {
      text.main.paint(canvas, origin);
      _highlight(canvas, text, frame, offset, origin);
    }
  }

  void _effects(
    Canvas canvas,
    List<double> frame,
    int offset,
    RealtimePvCut cut,
    _SceneText text,
    Offset origin,
    Color accent,
  ) {
    final font = text.main.text!.style!.fontSize!;
    final graphics = model.graphicsSize == 0
        ? -1
        : offset + model.graphicsOffset;
    final graphicsScale = graphics < 0 ? 1.0 : frame[graphics + 3];
    final opacity =
        frame[offset + 23] * (graphics < 0 ? 1.0 : frame[graphics + 4]);
    canvas.save();
    canvas.scale(
      frame[offset + 20] * frame[offset + 22] * graphicsScale,
      frame[offset + 21] * frame[offset + 22] * graphicsScale,
    );
    final blur = frame[offset + 24];
    if (opacity < .99999 || blur > .4) {
      canvas.saveLayer(
        const Rect.fromLTWH(-850, -480, 1700, 960),
        Paint()
          ..color = Colors.white.withValues(alpha: opacity.clamp(0, 1))
          ..imageFilter = blur > .4
              ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
              : null,
      );
    } else {
      canvas.save();
    }
    final clip = frame[offset + 26].round();
    final progress = frame[offset + 27];
    final x0 = origin.dx - font * .2;
    final x1 = origin.dx + text.main.width + font * .2;
    canvas.save();
    if (graphics >= 0) {
      final path = RealtimePvGraphicsPainter.clipPath(frame, graphics);
      if (path != null) canvas.clipPath(path);
    }
    double? wipeEdge;
    if (clip != 0) {
      final edge = clip == -1
          ? ui.lerpDouble(x1, x0, progress)!
          : ui.lerpDouble(x0, x1, progress)!;
      wipeEdge = edge;
      canvas.clipRect(
        clip == 1
            ? Rect.fromLTRB(-5000, -3000, edge, 3000)
            : Rect.fromLTRB(edge, -3000, 5000, 3000),
      );
    }
    void draw() => _lyric(canvas, frame, offset, cut, text, origin);
    final bandCount = frame[offset + 32].round();
    if (bandCount > 0) {
      final height =
          (text.main.height > font ? text.main.height : font) * 1.25 + 20;
      for (var i = 0; i < bandCount; i++) {
        final b = offset + 33 + i * 3;
        canvas.save();
        canvas.clipRect(
          Rect.fromLTRB(
            -5000,
            -height / 2 + frame[b] * height,
            5000,
            -height / 2 + frame[b + 1] * height,
          ),
        );
        canvas.translate(frame[b + 2], 0);
        draw();
        canvas.restore();
      }
    } else {
      final copies = frame[offset + 28].round();
      final dx = frame[offset + 29] * font;
      final alpha = frame[offset + 30];
      if (alpha > .005 && dx.abs() > .05) {
        for (var i = copies; i > 0; i--) {
          canvas.save();
          canvas.translate(dx * i, 0);
          canvas.saveLayer(
            const Rect.fromLTWH(-850, -480, 1700, 960),
            Paint()
              ..color = Colors.white.withValues(
                alpha: alpha * (1 - i / (copies + 1)),
              ),
          );
          draw();
          canvas.restore();
          canvas.restore();
        }
      }
      draw();
    }
    // Cursor is painted in shaped reading order rather than fixed character widths.
    final cursor = frame[offset + 31].round();
    if (cursor >= 0 && cursor < text.shapeBoxes.length) {
      final box = text.shapeBoxes[cursor];
      if (box != null) {
        canvas.drawRect(
          Rect.fromLTWH(
            box.left + origin.dx,
            box.top + origin.dy,
            3,
            box.height,
          ),
          Paint()..color = accent,
        );
      }
    }
    canvas.restore();
    if (wipeEdge != null && progress < 1 && (clip != 2 || progress > 0)) {
      final width = math.max(8.0, font * .07);
      final height = text.main.height * 1.3 + font * .2;
      canvas.drawRect(
        Rect.fromLTWH(wipeEdge - width / 2, -height / 2, width, height),
        Paint()..color = accent,
      );
    }
    if (graphics >= 0) {
      RealtimePvGraphicsPainter.paintPost(canvas, frame, graphics, accent);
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
    double skew = 0,
    Color? color,
    int replacement = 0,
    Rect? glyphClip,
    List<double>? frame,
    int offset = 0,
    int? highlightIndex,
  }) {
    if (alpha <= .001 || sx.abs() < .001 || sy.abs() < .001) return;
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate(rotation);
    canvas.skew(math.tan(skew), 0);
    canvas.scale(sx, sy);
    canvas.translate(-box.center.dx - origin.dx, -box.center.dy - origin.dy);
    final rect = box.shift(origin);
    final substitute = replacement == 0 ? null : text.replacement(replacement);
    final substituteOrigin = substitute == null
        ? null
        : rect.center - Offset(substitute.width / 2, substitute.height / 2);
    final bounds = substitute == null
        ? text.ink.bounds(highlightIndex!).shift(origin)
        : rect.expandToInclude(substituteOrigin! & substitute.size);
    // Isolate only this cached outline in the filtered layer. Never crop a
    // full paragraph using advance boxes: they can contain neighbouring ink.
    canvas.saveLayer(
      bounds.inflate(blur * 3 + 2),
      Paint()
        ..color = Colors.white.withValues(alpha: alpha.clamp(0, 1))
        ..colorFilter = color == null
            ? null
            : ColorFilter.mode(color, BlendMode.srcIn)
        ..imageFilter = blur > .4
            ? ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur)
            : null,
    );
    // Replacement glyphs use their own advance instead of being cropped to
    // narrow source letters. Both painters remain cached per shaped scene.
    if (glyphClip != null) {
      final font = text.main.text!.style!.fontSize!;
      // Native +/-1e9 means unbounded, not a usable GPU clip coordinate.
      // Clamp before handing the rect to Canvas (float32 backends otherwise
      // lose glyph-sized detail). Padding belongs to this outline only.
      final clip = Rect.fromLTRB(
        (rect.center.dx + glyphClip.left * rect.width).clamp(
          bounds.left,
          bounds.right,
        ),
        (rect.center.dy + glyphClip.top * font).clamp(
          bounds.top,
          bounds.bottom,
        ),
        (rect.center.dx + glyphClip.right * rect.width).clamp(
          bounds.left,
          bounds.right,
        ),
        (rect.center.dy + glyphClip.bottom * font).clamp(
          bounds.top,
          bounds.bottom,
        ),
      );
      if (clip != bounds) canvas.clipRect(clip);
    }
    if (substitute != null) {
      substitute.paint(canvas, substituteOrigin!);
    } else {
      text.ink.paint(canvas, highlightIndex!, origin);
    }
    if (frame != null && substitute == null) {
      _highlight(
        canvas,
        text,
        frame,
        offset,
        origin,
        glyphIndex: highlightIndex,
      );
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
    int? glyphIndex,
  }) {
    if (text.ink.supported) {
      final indices = glyphIndex == null
          ? Iterable<int>.generate(text.shapeBoxes.length)
          : [glyphIndex];
      for (final index in indices) {
        if (text.ink.letters[index] == null) continue;
        for (final box in text.shapeHighlights[index]) {
          final fill =
              frame[offset + RealtimePvModel.frameHeaderSize + box.glyph];
          if (fill <= 0) continue;
          canvas.save();
          if (fill < 1) {
            final rect = box.rect.shift(origin);
            final edge = box.rtl
                ? rect.right - rect.width * fill
                : rect.left + rect.width * fill;
            final bounds = text.ink.bounds(index).shift(origin);
            final boundedEdge = edge.clamp(bounds.left, bounds.right);
            canvas.clipRect(
              box.rtl
                  ? Rect.fromLTRB(
                      boundedEdge,
                      bounds.top,
                      bounds.right,
                      bounds.bottom,
                    )
                  : Rect.fromLTRB(
                      bounds.left,
                      bounds.top,
                      boundedEdge,
                      bounds.bottom,
                    ),
            );
          }
          text.ink.paint(canvas, index, origin, bright: true);
          canvas.restore();
        }
      }
      return;
    }
    final boxes = text.highlights;
    for (final box in boxes) {
      final fill = frame[offset + RealtimePvModel.frameHeaderSize + box.glyph];
      if (fill <= 0) continue;
      final rect = box.rect.shift(origin);
      final left = box.rtl ? rect.right - rect.width * fill : rect.left;
      canvas.save();
      canvas.clipRect(
        Rect.fromLTWH(left, rect.top, rect.width * fill, rect.height),
      );
      text.bright.paint(canvas, origin);
      canvas.restore();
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
    final painter = _titlePainter ??= TextPainter(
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
  }

  void dispose() {
    for (final text in _cache.values) {
      text.dispose();
    }
    _cache.clear();
    for (final picture in _backgrounds.values) {
      picture.dispose();
    }
    _backgrounds.clear();
    _titlePainter?.dispose();
    _titlePainter = null;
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
    // The cut's mapping is fixed for this shaped scene, including duplicate
    // and unmatched (-1) entries. Reuse it across every morph frame/trail.
    matchedPreviousShapes = {for (final shape in cut.shapes) shape.$3};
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
    highlights = [
      for (var i = 0; i < boxes.length; i++)
        for (final box in boxes[i])
          (
            glyph: i,
            rect: box.toRect(),
            rtl: box.direction == TextDirection.rtl,
          ),
    ];
    // The geometry is immutable for a shaped scene. Preserve selection order,
    // but avoid scanning every timed box for every animated glyph each frame.
    shapeHighlights = [
      for (var i = 0; i < shapeBoxes.length; i++)
        [
          if (shapeBoxes[i] != null)
            for (final box in highlights)
              if (cut.shapes[i].$1 < cut.glyphs[box.glyph].$2 &&
                  cut.shapes[i].$2 > cut.glyphs[box.glyph].$1 &&
                  (shapeBoxes[i]!.center.dy - box.rect.center.dy).abs() < 1)
                box,
        ],
    ];
    ink = RealtimePvGlyphInk(main, bright, cut.shapes);
    translation = _note(cut.line.translation, color, direction);
    romanization = _note(
      cut.line.romanization,
      color.withValues(alpha: .7),
      direction,
    );
  }

  late TextPainter main, bright, ghost;
  late final Set<int> matchedPreviousShapes;
  late final RealtimePvGlyphInk ink;
  final _replacements = <int, TextPainter>{};
  TextPainter replacement(int codepoint) => _replacements.putIfAbsent(
    codepoint,
    () => _make(
      String.fromCharCode(codepoint),
      Colors.white,
      main.text!.style!.fontSize!,
      main.textDirection!,
    ),
  );
  final String? fontFamily;
  late final List<List<TextBox>> boxes;
  late final List<Rect?> shapeBoxes;
  late final List<({int glyph, Rect rect, bool rtl})> highlights;
  late final List<List<({int glyph, Rect rect, bool rtl})>> shapeHighlights;
  List<double> geometry(RealtimePvCut cut) {
    final font = main.text!.style!.fontSize!;
    final boundaries = [for (final s in cut.shapes) ink.lineAt(s.$1)];
    final lineIds = boundaries.toSet().toList()..sort();
    final lineIndices = {
      for (var index = 0; index < lineIds.length; index++)
        lineIds[index]: index,
    };
    final counts = <int, int>{};
    final columns = <int, int>{};
    for (final b in boundaries) {
      counts[b] = (counts[b] ?? 0) + 1;
    }
    final result = <double>[font, main.width, main.height];
    for (var i = 0; i < shapeBoxes.length; i++) {
      final box = shapeBoxes[i];
      final line = boundaries[i];
      final column = columns[line] ?? 0;
      columns[line] = column + 1;
      result.addAll([
        box == null ? 0 : box.center.dx - main.width / 2,
        box == null ? 0 : box.center.dy - main.height / 2,
        box?.width ?? 0,
        font,
        lineIndices[line]!.toDouble(),
        column.toDouble(),
        counts[line]!.toDouble(),
        1,
        0,
      ]);
    }
    return result;
  }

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
    ink.dispose();
    main.dispose();
    bright.dispose();
    ghost.dispose();
    for (final painter in _replacements.values) {
      painter.dispose();
    }
    _replacements.clear();
    translation?.dispose();
    romanization?.dispose();
  }
}
