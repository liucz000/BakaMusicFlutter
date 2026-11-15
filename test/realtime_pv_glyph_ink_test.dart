import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/player/realtime_pv_glyph_ink.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const explicit = String.fromEnvironment('pv.qaFont');
    final file = explicit.isNotEmpty
        ? File(explicit)
        : File(
            '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts/roboto-black.ttf',
          );
    expect(file.existsSync(), true, reason: 'Use an actual font, never Ahem');
    await (FontLoader(
      'PvInkTest',
    )..addFont(file.readAsBytes().then(ByteData.sublistView))).load();
  });
  for (final phrase in [
    "Neon and beyond that's what we on and beyond yup",
    'We go higher higher higher',
    'Feel the energy and follow the "LITE"',
    'Flashing neon yeah',
    'Wyg\n\nygW',
  ]) {
    test('owned outlines reconstruct complete paragraph: $phrase', () async {
      final main = TextPainter(
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        text: TextSpan(
          text: phrase,
          style: const TextStyle(
            fontFamily: 'PvInkTest',
            fontSize: 110,
            height: 1.18,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
      )..layout(maxWidth: 900);
      final ranges = [
        for (var i = 0; i < phrase.length; i++)
          if (phrase[i] != '\n') (i, i + 1, -1),
      ];
      final ink = RealtimePvGlyphInk(main, main, ranges);
      addTearDown(() {
        ink.dispose();
        main.dispose();
      });
      expect(ink.supported, true);
      Future<List<int>> pixels(bool owned) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        if (owned) {
          for (var i = 0; i < ranges.length; i++) {
            ink.paint(canvas, i, const Offset(40, 40));
          }
        } else {
          main.paint(canvas, const Offset(40, 40));
        }
        final pic = recorder.endRecording();
        final im = await pic.toImage(1000, 700);
        pic.dispose();
        final data = (await im.toByteData())!.buffer.asUint8List().toList();
        im.dispose();
        return data;
      }

      final original = await pixels(false), reconstructed = await pixels(true);
      var different = 0;
      for (var i = 0; i < original.length; i++) {
        if ((original[i] - reconstructed[i]).abs() > 4) different++;
      }
      expect(
        different,
        0,
        reason: 'Preserve original outlines, kerning positions, wraps and baselines',
      );
      final recorded = TestRecordingCanvas();
      for (var i = 0; i < ranges.length; i++) {
        ink.paint(recorded, i, Offset(i.isEven ? 15 : -15, 20));
      }
      for (final call in recorded.invocations) {
        if (call.invocation.memberName == #drawParagraph) {
          final paragraph =
              call.invocation.positionalArguments.first as ui.Paragraph;
          expect(
            paragraph.longestLine,
            lessThan(200),
            reason: 'Each moving cell owns only its outline',
          );
        }
      }
      expect(
        recorded.invocations.where((c) => c.invocation.memberName == #clipRect),
        isEmpty,
      );
    });
  }
  test('contextual shaping and ligatures keep their complete runs', () {
    for (final value in [
      'office',
      'flower',
      '\u0633\u0644\u0627\u0645',
      '\u0928\u092e\u0938\u094d\u0924\u0947',
    ]) {
      expect(RealtimePvGlyphInk.supports(value), false);
    }
  });
}
