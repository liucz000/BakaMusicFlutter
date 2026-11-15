import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/player/realtime_pv_model.dart';
import 'package:baka_music/player/realtime_pv_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Keep the production painter/FFI geometry path, but expose one stationary
// glyph at a time. Fragments from its neighbours must never be painted.
class _OneGlyphModel extends RealtimePvModel {
  _OneGlyphModel(List<LyricLine> lines, int seed)
    : super(
        lines: lines,
        seed: 'ink-$seed',
        duration: const Duration(seconds: 10),
      );
  int? selected;

  @override
  List<double> frame(
    Duration position, {
    required bool reduced,
    Duration? audioPosition,
  }) {
    final out = super.frame(
      position,
      reduced: reduced,
      audioPosition: audioPosition,
    );
    out.fillRange(0, out.length, 0);
    for (var slot = 1; slot < 4; slot++) {
      out[slot * stride] = -1;
    }
    for (final k in [1, 4, 14, 20, 21, 22, 23, 64, 65, 66]) {
      out[k] = 1;
    }
    out[31] = -1;
    if (graphicsSize > 0) {
      out[graphicsOffset + 3] = 1;
      out[graphicsOffset + 4] = 1;
    }
    for (var i = 0; i < cuts.first.shapes.length; i++) {
      final m = motionOffset + i * RealtimePvModel.glyphMotionWidth;
      out[m + 2] = out[m + 3] = 1;
      out[m + 5] = i == selected ? 1 : 0;
      out[m + 8] = out[m + 10] = -1e9;
      out[m + 9] = out[m + 11] = 1e9;
      out[m + 12] = -1;
    }
    return out;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font = String.fromEnvironment('pv.qaFont');
    if (font.isNotEmpty) {
      await (FontLoader(
        'Roboto',
      )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
    }
  });

  testWidgets('W y g ink stays whole and cannot carry adjacent-line fragments', (
    tester,
  ) async {
    const source = 'Wy gy\nWe go higher\nhigher higher';
    final lines = [
      LyricLine(
        text: source,
        startTime: Duration.zero,
        lineDuration: const Duration(seconds: 8),
      ),
    ];
    _OneGlyphModel? chosen;
    for (var seed = 0; seed < 1000; seed++) {
      final candidate = _OneGlyphModel(lines, seed);
      if (candidate.cuts.first.hold == 4) {
        // force the per-glyph wave path
        chosen = candidate;
        break;
      }
      candidate.dispose();
    }
    expect(chosen, isNotNull);
    final model = chosen!;
    final position = ValueNotifier(const Duration(seconds: 4));
    final painter = RealtimePvPainter(
      model: model,
      position: position,
      title: 'Glyph ink',
      direction: TextDirection.ltr,
      reduced: false,
      translation: false,
      romanization: false,
      fontFamily: 'Roboto',
    );
    addTearDown(() {
      painter.dispose();
      model.dispose();
      position.dispose();
    });
    final ink = Color(model.palettes[model.cuts.first.palette][1]);
    TextPainter layout(double size, [int? start, int? end]) => TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      text: TextSpan(
        style: TextStyle(
          fontFamily: 'Roboto',
          fontSize: size,
          height: 1.18,
          fontWeight: FontWeight.w900,
          color: start == null ? ink : Colors.transparent,
        ),
        children: start == null
            ? [const TextSpan(text: source)]
            : [
                TextSpan(text: source.substring(0, start)),
                TextSpan(
                  text: source.substring(start, end),
                  style: TextStyle(color: ink),
                ),
                TextSpan(text: source.substring(end!)),
              ],
      ),
    )..layout(maxWidth: 1230);
    final original = layout(138);
    final fontSize = original.height > 390
        ? 138 * 390 / original.height
        : 138.0;
    original.dispose();
    final reference = layout(fontSize);
    final origin =
        const Offset(800, 420) -
        Offset(reference.width / 2, reference.height / 2);
    reference.dispose();
    for (final unit in [
      0,
      1,
      3,
      source.indexOf('We'),
      source.indexOf('go'),
      source.lastIndexOf('g'),
    ]) {
      final index = model.cuts.first.shapes.indexWhere((s) => s.$1 == unit);
      expect(index, greaterThanOrEqualTo(0));
      final range = model.cuts.first.shapes[index];
      model.selected = index;
      final recorded = TestRecordingCanvas();
      painter.paint(recorded, const Size(1600, 900));
      final draw = recorded.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .last
          .invocation;
      final paragraph = draw.positionalArguments.first as ui.Paragraph;
      final paintOffset =
          (draw.positionalArguments[1] as Offset) + const Offset(800, 420);
      final full = layout(fontSize);
      expect(
        paragraph
            .getBoxesForRange(range.$1, range.$2)
            .map((b) => b.toRect().shift(paintOffset))
            .toList(),
        full
            .getBoxesForSelection(
              TextSelection(baseOffset: range.$1, extentOffset: range.$2),
            )
            .map((b) => b.toRect().shift(origin))
            .toList(),
        reason: 'Paint isolation preserves shaped positions and line wrapping',
      );
      full.dispose();
      await tester.runAsync(() async {
        Future<ui.Image> render(bool expected) async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          model.selected = expected ? null : index;
          painter.paint(canvas, const Size(1600, 900));
          if (expected) {
            final isolated = layout(fontSize, range.$1, range.$2);
            isolated.paint(canvas, origin);
            isolated.dispose();
          }
          final picture = recorder.endRecording();
          final image = await picture.toImage(1600, 900);
          picture.dispose();
          return image;
        }

        final actual = await render(false);
        final expected = await render(true);
        final a = (await actual.toByteData())!.buffer.asUint8List();
        final b = (await expected.toByteData())!.buffer.asUint8List();
        var differing = 0;
        for (var i = 0; i < a.length; i++) {
          if ((a[i] - b[i]).abs() > 1) differing++;
        }
        const directory = String.fromEnvironment('pv.qaDirectory');
        if (directory.isNotEmpty) {
          await Directory(directory).create(recursive: true);
          final png = await actual.toByteData(format: ui.ImageByteFormat.png);
          await File('$directory/glyph-$unit.png')
              .writeAsBytes(png!.buffer.asUint8List());
        }
        actual.dispose();
        expected.dispose();
        expect(
          differing,
          0,
          reason:
              '${source.substring(range.$1, range.$2)} at $unit: ink ownership',
        );
      });
    }
  });
}
