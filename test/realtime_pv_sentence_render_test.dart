import 'dart:ui' as ui;

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/player/realtime_pv_model.dart';
import 'package:baka_music/player/realtime_pv_painter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('complete NEON phrases reuse shaped runs throughout animated word fills', () {
    const phrases = [
      "Neon and beyond that's what we on and beyond yup",
      'Feel the energy and follow the "LITE"',
    ];
    final lines = [
      for (var i = 0; i < phrases.length; i++)
        LyricLine(
          text: phrases[i],
          startTime: Duration(seconds: i * 6),
          lineDuration: const Duration(seconds: 6),
          words: [
            LyricWord(
              text: phrases[i],
              startTime: Duration(seconds: i * 6),
              duration: const Duration(seconds: 6),
            ),
          ],
        ),
    ];
    RealtimePvModel? selected;
    for (var seed = 0; seed < 1000; seed++) {
      final candidate = RealtimePvModel(
        lines: lines,
        seed: 'sentence-$seed',
        duration: const Duration(seconds: 12),
      );
      if (candidate.cuts.first.hold == 4) {
        selected = candidate; // per-glyph wave, not just whole-run painting
        break;
      }
      candidate.dispose();
    }
    expect(selected, isNotNull);
    final model = selected!;
    final position = ValueNotifier(Duration.zero);
    final painter = RealtimePvPainter(
      model: model,
      position: position,
      title: 'NEON',
      direction: TextDirection.ltr,
      reduced: false,
      translation: false,
      romanization: false,
    );
    addTearDown(() {
      painter.dispose();
      position.dispose();
      model.dispose();
    });
    for (final ms in [1200, 2200, 5999, 6000, 6016, 6200, 7400, 2200]) {
      position.value = Duration(milliseconds: ms);
      final canvas = TestRecordingCanvas();
      painter.paint(canvas, const Size(1280, 589));
      final paragraphs = Set<ui.Paragraph>.identity();
      var draws = 0;
      for (final call in canvas.invocations) {
        if (call.invocation.memberName == #drawParagraph) {
          paragraphs.add(
            call.invocation.positionalArguments.first as ui.Paragraph,
          );
          draws++;
        }
      }
      expect(draws, greaterThan(0));
      // Permit cached short glyph runs; bound full-width scene paragraphs.
      // Reject a separately reshaped transparent-span paragraph per character:
      // isolated-letter snapshots missed that regression in complete sentences.
      expect(
        paragraphs.where((p) => p.longestLine > 600).length,
        lessThanOrEqualTo(8),
        reason: 'No hidden full-paragraph variants at $ms ms',
      );
      for (final call in canvas.invocations) {
        if (call.invocation.memberName == #clipRect) {
          final rect = call.invocation.positionalArguments.first as Rect;
          expect(
            [
              rect.left,
              rect.top,
              rect.right,
              rect.bottom,
            ].every((v) => v.isFinite && v.abs() < 10000),
            true,
            reason: 'No unbounded native sentinels in GPU clips at $ms ms',
          );
        }
      }
      expect(canvas.getSaveCount(), 0);
      expect(
        model.frame(position.value, reduced: false).every((v) => v.isFinite),
        true,
      );
    }
  });
}
