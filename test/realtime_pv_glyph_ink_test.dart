import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:baka_music/player/realtime_pv_glyph_ink.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _ObservedParagraph extends TextPainter {
  _ObservedParagraph(String text, {TextDirection direction = TextDirection.ltr})
    : super(
        textDirection: direction,
        textAlign: TextAlign.center,
        text: TextSpan(
          text: text,
          style: const TextStyle(fontFamily: 'PvInkTest', fontSize: 32),
        ),
      );

  int boundaryQueries = 0;

  @override
  TextRange getLineBoundary(TextPosition position) {
    boundaryQueries++;
    return super.getLineBoundary(position);
  }
}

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
  for (final phrase in [
    '',
    'A',
    ' A  B ',
    'A\n',
    '\n\nA\n\n',
    'Wyg\r\nygW',
    'A\u2028B\u2029C',
    'A\tB\nC',
    'A\u0301B\u200bC',
    'A\u{1f469}\u200d\u{1f4bb} B',
    'music ' * 100,
    'ABCDEFGHIJKLMNOPQRSTUVWXYZ' * 4,
    '\u4e2d\u6587\u6b4c\u8bcd' * 10,
    'A \u{1f3b5} B \u{1f3b6} C',
  ]) {
    for (final direction in TextDirection.values) {
      for (final width in [60.0, 120.0, 900.0]) {
        test(
          'line lookup preserves legacy offsets: $phrase width=$width $direction',
          () {
            final paragraph = _ObservedParagraph(phrase, direction: direction)
              ..layout(maxWidth: width);
            final starts = {
              for (var i = 0; i <= phrase.length; i++)
                paragraph.getLineBoundary(TextPosition(offset: i)).start,
            }.toList()..sort();
            final metrics = paragraph.computeLineMetrics();
            final ranges = [
              for (var i = 0; i < phrase.length; i++) (i, i + 1, -1),
            ]..shuffle(Random(1947));
            final ink = RealtimePvGlyphInk(paragraph, paragraph, ranges);
            addTearDown(() {
              ink.dispose();
              paragraph.dispose();
            });
            expect(ink.supported, true);
            for (var i = 0; i < ranges.length; i++) {
              final range = ranges[i];
              final boxes = paragraph.getBoxesForSelection(
                TextSelection(baseOffset: range.$1, extentOffset: range.$2),
              );
              if (boxes.isEmpty) {
                expect(ink.offsets[i], Offset.zero);
                continue;
              }
              final line = starts.indexOf(
                paragraph.getLineBoundary(TextPosition(offset: range.$1)).start,
              );
              expect(
                ink.offsets[i],
                Offset(
                  boxes.first.left,
                  metrics[line].baseline -
                      ink.letters[i]!.$1.computeDistanceToActualBaseline(
                        TextBaseline.alphabetic,
                      ),
                ),
              );
            }
          },
        );
      }
    }
  }
  test('paragraph preparation boundary queries and host timing', () {
    final paragraph = _ObservedParagraph('music and melody ' * 100)
      ..layout(maxWidth: 900);
    addTearDown(paragraph.dispose);
    final source = paragraph.text!.toPlainText();
    final ranges = [for (var i = 0; i < source.length; i++) (i, i + 1, -1)];
    final samples = <int>[];
    var queries = 0;
    for (var iteration = 0; iteration < 30; iteration++) {
      paragraph.boundaryQueries = 0;
      final watch = Stopwatch()..start();
      final ink = RealtimePvGlyphInk(paragraph, paragraph, ranges);
      watch.stop();
      queries = paragraph.boundaryQueries;
      ink.dispose();
      if (iteration >= 10) samples.add(watch.elapsedMicroseconds);
    }
    samples.sort();
    debugPrint(
      'PV preparation: chars=${source.length} '
      'lines=${paragraph.computeLineMetrics().length} '
      'boundaryQueries=$queries medianUs=${samples[samples.length ~/ 2]}',
    );
    expect(
      queries,
      lessThanOrEqualTo(paragraph.computeLineMetrics().length * 2 + 1),
      reason: 'Native line-boundary queries must scale with lines, not glyphs',
    );
  });

  test(
    'geometry shares exact physical line ordinals for whole-run scripts',
    () {
      for (final phrase in [
        '',
        'A\n\nB\n',
        'A\r\nB',
        'A\u2028B\u2029C',
        'office\nflower',
        'سلام\nسلام',
        'नमस्ते\n世界',
        'A\u{1f469}\u200d\u{1f4bb} B',
      ]) {
        for (final direction in TextDirection.values) {
          for (final width in [60.0, 900.0]) {
            final paragraph = _ObservedParagraph(phrase, direction: direction)
              ..layout(maxWidth: width);
            final native = [
              for (var offset = 0; offset <= phrase.length; offset++)
                paragraph.getLineBoundary(TextPosition(offset: offset)).start,
            ];
            final starts = native.toSet().toList()..sort();
            final ink = RealtimePvGlyphInk(paragraph, paragraph, const []);
            try {
              for (var offset = 0; offset <= phrase.length; offset++) {
                expect(
                  ink.lineAt(offset),
                  starts.indexOf(native[offset]),
                  reason: '$phrase $direction width=$width offset=$offset',
                );
              }
              paragraph.boundaryQueries = 0;
              for (var offset = phrase.length; offset >= 0; offset--) {
                ink.lineAt(offset);
              }
              expect(
                paragraph.boundaryQueries,
                0,
                reason: 'Geometry must reuse the paragraph boundary table',
              );
            } finally {
              ink.dispose();
              paragraph.dispose();
            }
          }
        }
      }
    },
  );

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
