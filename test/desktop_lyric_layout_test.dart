import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_layout.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final direction in TextDirection.values) {
    test('centered glyphs and highlight mask share full width: $direction', () {
      final layout = TextPainter(
        text: const TextSpan(text: 'AAA', style: TextStyle(fontSize: 24)),
        textScaler: TextScaler.noScaling,
        textDirection: direction,
        textAlign: TextAlign.center,
      )..layout(minWidth: 300, maxWidth: 300);
      addTearDown(layout.dispose);
      final boxes = layout.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 3),
      );
      expect(boxes, isNotEmpty);
      expect((boxes.first.left + boxes.last.right) / 2, closeTo(150, 2));
    });
  }
  test(
    'compact hugs lyrics, toolbar expands, next long line grows independently',
    () {
      double width(
        String text, {
        bool expanded = false,
        String? translation,
        DesktopLyricSettings settings = const DesktopLyricSettings(),
      }) => desktopLyricWidth(
        lines: [
          LyricLine(
            startTime: Duration.zero,
            text: text,
            translation: translation,
          ),
        ],
        settings: settings,
        screenWidth: 400,
        textScaler: TextScaler.noScaling,
        direction: TextDirection.ltr,
        expanded: expanded,
        title: '',
        status: '',
      );
      final compact = width('AAA');
      expect(compact, lessThan(200));
      expect(width('AAA', expanded: true), 360);
      expect(
        width(
          'AAA',
          expanded: true,
          settings: const DesktopLyricSettings(width: .25),
        ),
        360,
      );
      expect(width('A' * 40), 360);
      expect(width('AAA'), compact);
      expect(width('AAA', translation: 'A' * 20), greaterThan(compact));
      expect(
        width('A' * 40, settings: const DesktopLyricSettings(width: .25)),
        100,
      );
    },
  );
  test('font scaling and narrow screen never exceed width cap', () {
    final width = desktopLyricWidth(
      lines: [LyricLine(startTime: Duration.zero, text: 'AAA')],
      settings: const DesktopLyricSettings(fontSize: 44),
      screenWidth: 200,
      textScaler: const TextScaler.linear(2),
      direction: TextDirection.ltr,
      expanded: false,
      title: '',
      status: '',
    );
    expect(width, 180);
  });
}
