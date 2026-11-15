import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/player/realtime_pv_model.dart';
import 'package:baka_music/player/realtime_pv_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

  testWidgets('timed glyph wave reuses paper commands without losing fills', (
    tester,
  ) async {
    const text = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz';
    final lines = [
      LyricLine(
        text: text,
        startTime: Duration.zero,
        lineDuration: const Duration(seconds: 30),
        words: [
          for (var i = 0; i < text.length; i++)
            LyricWord(
              text: text[i],
              startTime: Duration(milliseconds: i * 250),
              duration: const Duration(milliseconds: 250),
            ),
        ],
      ),
    ];
    RealtimePvModel? selected;
    for (var seed = 0; seed < 1000; seed++) {
      final candidate = RealtimePvModel(
        lines: lines,
        seed: 'perf-$seed',
        duration: const Duration(seconds: 30),
      );
      if (candidate.cuts.first.hold == 4) {
        selected = candidate;
        break;
      }
      candidate.dispose();
    }
    expect(selected, isNotNull);
    final model = selected!;
    final position = ValueNotifier(const Duration(seconds: 8));
    final painter = RealtimePvPainter(
      model: model,
      position: position,
      title: 'PV performance',
      direction: TextDirection.ltr,
      reduced: false,
      translation: false,
      romanization: false,
      fontFamily: 'Roboto',
    );
    addTearDown(() {
      painter.dispose();
      position.dispose();
      model.dispose();
    });
    const size = Size(844, 390);
    ui.Picture record() {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), size);
      return recorder.endRecording();
    }

    for (var i = 0; i < 40; i++) {
      record().dispose();
    }
    final samples = <int>[];
    for (var i = 0; i < 240; i++) {
      position.value = Duration(microseconds: 8000000 + i * 16667);
      final watch = Stopwatch()..start();
      record().dispose();
      samples.add(watch.elapsedMicroseconds);
    }
    position.value = const Duration(seconds: 8);
    final canvas = TestRecordingCanvas();
    painter.paint(canvas, size);
    int calls(Symbol name) => canvas.invocations
        .where((call) => call.invocation.memberName == name)
        .length;
    samples.sort();
    int probe(bool wholeFrame) {
      final watch = Stopwatch()..start();
      for (var i = 0; i < 1000; i++) {
        final at = Duration(microseconds: 8000000 + i * 16667);
        if (wholeFrame) {
          model.frame(at, reduced: true);
        } else {
          model.primaryAt(at);
        }
      }
      return watch.elapsedMicroseconds;
    }

    final metrics = {
      'frames': samples.length,
      'recordMedianUs': samples[samples.length ~/ 2],
      'recordP95Us': samples[(samples.length * .95).floor()],
      'saveLayers': calls(#saveLayer),
      'paragraphs': calls(#drawParagraph),
      'lines': calls(#drawLine),
      'pictures': calls(#drawPicture),
      'fullFrameInkProbe1000Us': probe(true),
      'primaryInkProbe1000Us': probe(false),
    };
    const directory = String.fromEnvironment('pv.qaDirectory');
    if (directory.isNotEmpty) {
      await tester.runAsync(() async {
        await Directory(directory).create(recursive: true);
        await File('$directory/performance.json')
            .writeAsString(jsonEncode(metrics));
        for (final ms in [100, 8000, 8125, 15000, 8000]) {
          position.value = Duration(milliseconds: ms);
          final picture = record();
          final image = await picture.toImage(844, 390);
          picture.dispose();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await File('$directory/wave-$ms.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        }
      });
    }
    // Recording timings are diagnostic, not a flaky device-FPS assertion.
    // Keep isolation: dropping a layer changes anti-aliased clip edges.
    if (!const bool.fromEnvironment('pv.recordBaseline')) {
      expect(
        calls(#saveLayer),
        lessThanOrEqualTo(model.cuts.first.shapes.length + 2),
      );
      expect(
        calls(#drawLine),
        0,
        reason: 'Static paper rules are recorded once',
      );
      expect(calls(#drawPicture), greaterThan(0));
    }
    expect(canvas.getSaveCount(), 0);
    expect(
      model.frame(position.value, reduced: false).every((v) => v.isFinite),
      true,
    );
  });
}
