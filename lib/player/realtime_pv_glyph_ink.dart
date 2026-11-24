import 'package:flutter/material.dart';

/// Independent outlines placed on the original paragraph's advances/baselines.
/// Context-shaped scripts and Latin ligature sequences retain whole-run painting.
class RealtimePvGlyphInk {
  RealtimePvGlyphInk(
    TextPainter paragraph,
    TextPainter bright,
    List<(int, int, int)> ranges,
  ) {
    final source = paragraph.text!.toPlainText();
    supported = supports(source);
    if (!supported) return;
    final metrics = paragraph.computeLineMetrics();
    final boundaries = <int>{};
    for (var offset = 0; offset <= source.length;) {
      final boundary = paragraph.getLineBoundary(TextPosition(offset: offset));
      boundaries.add(boundary.start);
      // Soft wraps continue at end; hard breaks may leave end on the newline.
      // Advancing at least one code unit also handles empty lines and EOF.
      offset = boundary.end > offset ? boundary.end : offset + 1;
    }
    final starts = boundaries.toList()..sort();
    for (final range in ranges) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: range.$1, extentOffset: range.$2),
      );
      if (boxes.isEmpty) {
        offsets.add(Offset.zero);
        letters.add(null);
        continue;
      }
      final value = source.substring(range.$1, range.$2);
      final pair = _cache.putIfAbsent(value, () {
        TextPainter make(TextPainter from) => TextPainter(
          textDirection: from.textDirection,
          text: TextSpan(text: value, style: from.text!.style),
        )..layout();
        return (make(paragraph), make(bright));
      });
      final line = starts.indexOf(
        paragraph.getLineBoundary(TextPosition(offset: range.$1)).start,
      );
      offsets.add(
        Offset(
          boxes.first.left,
          metrics[line].baseline -
              pair.$1.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        ),
      );
      letters.add(pair);
    }
  }

  static bool supports(String text) =>
      !RegExp(r'ff|fi|fl').hasMatch(text) &&
      text.runes.every(
        (r) =>
            r <= 0x052f ||
            (r >= 0x1e00 && r <= 0x1eff) ||
            (r >= 0x2000 && r <= 0x206f) ||
            (r >= 0x2e80 && r <= 0x9fff) ||
            (r >= 0xac00 && r <= 0xd7af) ||
            (r >= 0xf900 && r <= 0xfaff) ||
            (r >= 0xfe00 && r <= 0xfe0f) ||
            (r >= 0xff00 && r <= 0xffef) ||
            (r >= 0x1f000 && r <= 0x1faff),
      );

  late final bool supported;
  final _cache = <String, (TextPainter, TextPainter)>{};
  final letters = <(TextPainter, TextPainter)?>[];
  final offsets = <Offset>[];

  Rect bounds(int index) {
    final painter = letters[index]!.$1;
    // Layout bounds remain distinct from ink ownership. This is layer padding,
    // never a crop of the original paragraph; neighbours cannot leak into it.
    return (offsets[index] & painter.size).inflate(
      painter.text!.style!.fontSize! * .5,
    );
  }

  void paint(Canvas canvas, int index, Offset origin, {bool bright = false}) {
    final pair = letters[index];
    if (pair != null) {
      (bright ? pair.$2 : pair.$1).paint(canvas, origin + offsets[index]);
    }
  }

  void dispose() {
    for (final pair in _cache.values) {
      pair.$1.dispose();
      pair.$2.dispose();
    }
    _cache.clear();
  }
}
