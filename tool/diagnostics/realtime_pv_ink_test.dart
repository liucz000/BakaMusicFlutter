// Opt-in raster diagnosis; requires pv.qaFont and pv.qaDirectory.
// See docs/REALTIME_PV.md for scope, reproduction and device-evidence limits.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/player/realtime_pv_model.dart';
import 'package:baka_music/player/realtime_pv_painter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('diagnose PV ink crops and capture complete animated sentences', () async {
    const font = String.fromEnvironment('pv.qaFont');
    const out = String.fromEnvironment('pv.qaDirectory');
    expect(font, isNotEmpty, reason: 'An explicit real font is required');
    expect(out, isNotEmpty);
    await (FontLoader(
      'PvInkProbe',
    )..addFont(File(font).readAsBytes().then(ByteData.sublistView))).load();
    await Directory(out).create(recursive: true);
    Future<ui.Image> image(void Function(Canvas) draw, int w, int h) async {
      final recorder = ui.PictureRecorder();
      draw(Canvas(recorder));
      final picture = recorder.endRecording();
      final result = await picture.toImage(w, h);
      picture.dispose();
      return result;
    }

    Future<void> save(ui.Image im, String name) async {
      final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
      await File('$out/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    }

    final crops = <Map<String, Object?>>[];
    for (final code
        in 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'.codeUnits) {
      final char = String.fromCharCode(code);
      final text = TextPainter(
        textDirection: TextDirection.ltr,
        text: TextSpan(
          text: char,
          style: const TextStyle(
            fontFamily: 'PvInkProbe',
            fontSize: 138,
            height: 1.18,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
      )..layout(maxWidth: 1230);
      final rect = text
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1),
          )
          .single
          .toRect();
      final full = await image(
        (c) => text.paint(c, const Offset(30, 30)),
        250,
        250,
      );
      final crop = await image(
        (c) {
          c.clipRect(rect.shift(const Offset(30, 30)));
          text.paint(c, const Offset(30, 30));
        },
        250,
        250,
      );
      final a = (await full.toByteData())!.buffer.asUint8List();
      final b = (await crop.toByteData())!.buffer.asUint8List();
      var lost = 0;
      var x0 = 250, y0 = 250, x1 = 0, y1 = 0;
      for (var i = 3; i < a.length; i += 4) {
        if (a[i] > b[i] + 4) {
          lost++;
          final x = (i ~/ 4) % 250, y = (i ~/ 4) ~/ 250;
          x0 = x < x0 ? x : x0;
          x1 = x > x1 ? x : x1;
          y0 = y < y0 ? y : y0;
          y1 = y > y1 ? y : y1;
        }
      }
      if (lost > 0) {
        crops.add({
          'letter': char,
          'affectedPixels': lost,
          'differenceBounds': [x0, y0, x1 + 1, y1 + 1],
          'selection': [rect.left, rect.top, rect.right, rect.bottom],
        });
        await save(full, 'glyph-$code-$char-full');
        await save(crop, 'glyph-$code-$char-cropped');
      }
      full.dispose();
      crop.dispose();
      text.dispose();
    }
    // Attribute ink to source letters without introducing transparent spans.
    // These Latin probes contain no ligature sequences. Compare reconstructed
    // outlines with the whole shaped run before trusting their ownership data.
    Future<Map<String, Object?>> attribute(String phrase) async {
      var fontSize = 138.0;
      TextPainter shape(String value) => TextPainter(
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontFamily: 'PvInkProbe',
            fontSize: fontSize,
            height: 1.18,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
      )..layout(maxWidth: 1230);
      var paragraph = shape(phrase);
      if (paragraph.height > 390) {
        fontSize = 138 * 390 / paragraph.height;
        paragraph.dispose();
        paragraph = shape(phrase);
      }
      final lineStarts = <int>[];
      final rects = <Rect>[];
      for (var i = 0; i < phrase.length; i++) {
        rects.add(
          paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: i, extentOffset: i + 1),
              )
              .single
              .toRect(),
        );
        lineStarts.add(
          paragraph.getLineBoundary(TextPosition(offset: i)).start,
        );
      }
      final uniqueStarts = lineStarts.toSet().toList()..sort();
      final metrics = paragraph.computeLineMetrics();
      final owners = <Map<String, Object?>>[];
      final overlap = <Map<String, Object?>>[];
      const width = 1400, height = 600;
      final union = List<int>.filled(width * height, 0);
      for (var i = 0; i < phrase.length; i++) {
        if (phrase[i] == ' ') continue;
        final single = shape(phrase[i]);
        final baseline = single.computeDistanceToActualBaseline(
          TextBaseline.alphabetic,
        );
        final origin = Offset(
          rects[i].left + 40,
          metrics[uniqueStarts.indexOf(lineStarts[i])].baseline - baseline + 40,
        );
        final im = await image((c) => single.paint(c, origin), width, height);
        final bytes = (await im.toByteData())!.buffer.asUint8List();
        var outside = 0;
        final foreign = List<int>.filled(phrase.length, 0);
        for (var pixel = 0; pixel < union.length; pixel++) {
          final alpha = bytes[pixel * 4 + 3];
          if (alpha > union[pixel]) union[pixel] = alpha;
          if (alpha < 16) continue;
          final point = Offset(
            (pixel % width) + .5 - 40,
            (pixel ~/ width) + .5 - 40,
          );
          if (!rects[i].contains(point)) outside++;
          for (var j = 0; j < rects.length; j++) {
            if (j != i && rects[j].contains(point)) foreign[j]++;
          }
        }
        if (outside > 0) {
          owners.add({
            'sourceIndex': i,
            'source': phrase[i],
            'inkOutsideOwnBox': outside,
          });
        }
        for (var j = 0; j < foreign.length; j++) {
          if (foreign[j] > 0) {
            overlap.add({
              'sourceIndex': i,
              'source': phrase[i],
              'capturedByIndex': j,
              'capturedBy': phrase[j],
              'pixels': foreign[j],
              'crossLine': lineStarts[i] != lineStarts[j],
            });
          }
        }
        im.dispose();
        single.dispose();
      }
      final whole = await image(
        (c) => paragraph.paint(c, const Offset(40, 40)),
        width,
        height,
      );
      final bytes = (await whole.toByteData())!.buffer.asUint8List();
      var mismatch = 0;
      for (var i = 0; i < union.length; i++) {
        if ((union[i] - bytes[i * 4 + 3]).abs() > 4) mismatch++;
      }
      whole.dispose();
      paragraph.dispose();
      expect(mismatch, 0, reason: 'Validate unchanged Latin outlines: $phrase');
      return {
        'phrase': phrase,
        'fontSize': fontSize,
        'standaloneReconstructionMismatchPixels': mismatch,
        'lineHeight': metrics.map((m) => m.height).toList(),
        'selectionHeight': rects.first.height,
        'owners': owners,
        'capturedByOtherBoxes': overlap,
      };
    }

    final ownership = [
      for (final phrase in [
        "Neon and beyond that's what we on and beyond yup",
        'We go higher higher higher',
        'Feel the energy and follow the "LITE"',
      ])
        await attribute(phrase),
    ];
    await File('$out/ownership.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(ownership));
    final scenes = <Map<String, Object?>>[];
    for (final phrase in [
      "Neon and beyond that's what we on and beyond yup",
      'We go higher higher higher',
      'Feel the energy and follow the "LITE"',
    ]) {
      final lines = [
        LyricLine(
          text: phrase,
          startTime: Duration.zero,
          lineDuration: const Duration(seconds: 6),
          words: [
            LyricWord(
              text: phrase,
              startTime: Duration.zero,
              duration: const Duration(seconds: 6),
            ),
          ],
        ),
      ];
      RealtimePvModel? model;
      for (var seed = 0; seed < 1000; seed++) {
        final candidate = RealtimePvModel(
          lines: lines,
          seed: 'ink-$seed',
          duration: const Duration(seconds: 6),
        );
        if (candidate.cuts.first.hold == 4) {
          model = candidate;
          break;
        }
        candidate.dispose();
      }
      final m = model!;
      final position = ValueNotifier(Duration.zero);
      RealtimePvPainter create() => RealtimePvPainter(
        model: m,
        position: position,
        title: 'NEON',
        fontFamily: 'PvInkProbe',
        direction: TextDirection.ltr,
        reduced: false,
        translation: false,
        romanization: false,
      );
      var painter = create();
      final cut = m.cuts.first;
      scenes.add({
        'phrase': phrase,
        'hold': cut.hold,
        'entrance': cut.entrance,
        'camera': cut.camera,
      });
      for (var i = 0; i < 30; i++) {
        position.value = Duration(milliseconds: 1200 + i * 16);
        if (const bool.fromEnvironment('pv.recreatePainter')) {
          painter.dispose();
          painter = create();
        }
        final im = await image(
          (c) => painter.paint(c, const Size(1280, 720)),
          1280,
          720,
        );
        await save(im, 'scene-${scenes.length}-$i');
        im.dispose();
      }
      painter.dispose();
      position.dispose();
      m.dispose();
    }
    await File('$out/report.json').writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert({'font': font, 'cropLoss': crops, 'scenes': scenes}),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
