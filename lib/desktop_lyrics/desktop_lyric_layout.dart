import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/lyric/lyric_line.dart';
import '../lyric/flutter_lyric_text.dart';
import 'desktop_lyric_settings.dart';

const desktopLyricRomanizationScale = .7;
const desktopLyricTranslationScale = .8;

TextStyle desktopLyricStyle(
  DesktopLyricSettings settings, {
  bool background = false,
}) => TextStyle(
  fontSize: settings.fontSize * (background ? .78 : 1),
  height: 1.3,
  fontWeight: FontWeight.w700,
  color: Color(settings.color),
);

/// Measure the document against the screen cap, independent of the active row.
double desktopLyricWidth({
  required Iterable<LyricLine> lines,
  required DesktopLyricSettings settings,
  required double screenWidth,
  required TextScaler textScaler,
  required TextDirection direction,
  required bool expanded,
  required String title,
  required String status,
}) {
  final cap = math.max(1.0, screenWidth * settings.width);
  if (expanded) return math.min(screenWidth, math.max(280.0, screenWidth * .9));
  double width = math.min(96.0, cap);
  void measure(String text, TextStyle style) {
    final size = measureNativeLyric(
      text: text,
      style: style,
      direction: direction,
      textScaler: textScaler,
    );
    width = math.max(width, size.width + 36);
  }

  final visible = lines.toList();
  if (visible.isEmpty) {
    measure(title, desktopLyricStyle(settings));
    measure(status, const TextStyle(fontSize: 12));
  }
  for (final line in visible) {
    measure(line.text, desktopLyricStyle(settings, background: line.isBG));
    if (settings.translation && line.translation != null) {
      measure(
        line.translation!,
        TextStyle(fontSize: settings.fontSize * desktopLyricTranslationScale),
      );
    }
    if (settings.romanization && line.romanization != null) {
      measure(
        line.romanization!,
        TextStyle(fontSize: settings.fontSize * desktopLyricRomanizationScale),
      );
    }
  }
  return width.ceilToDouble().clamp(1.0, cap);
}

/// Reserve the largest native-selected vocal stack for the entire document.
double desktopLyricHeight({
  required List<LyricLine> lines,
  required List<Set<int>> groups,
  required DesktopLyricSettings settings,
  required double width,
  required TextScaler textScaler,
  required TextDirection direction,
}) {
  double measure(String text, TextStyle style) {
    return measureNativeLyric(
      text: text,
      style: style,
      direction: direction,
      textScaler: textScaler,
      width: math.max(1, width - 32),
    ).height;
  }

  final heights = [
    for (final line in lines)
      () {
        var style = desktopLyricStyle(settings, background: line.isBG);
        if (line.words?.any((word) => word.ruby.isNotEmpty) ?? false) {
          style = style.copyWith(height: 1.95);
        }
        var height = 8 + measure(line.text, style);
        if (line.words?.any((word) => word.ruby.isNotEmpty) ?? false) {
          height += textScaler.scale(style.fontSize ?? 28) * .55;
        }
        if (settings.translation && (line.translation?.isNotEmpty ?? false)) {
          height += measure(
            line.translation!,
            TextStyle(
              fontSize: settings.fontSize * desktopLyricTranslationScale,
            ),
          );
        }
        if (settings.romanization && (line.romanization?.isNotEmpty ?? false)) {
          height += measure(
            line.romanization!,
            TextStyle(
              fontSize: settings.fontSize * desktopLyricRomanizationScale,
            ),
          );
        }
        return height;
      }(),
  ];
  var height = heights.fold(0.0, math.max);
  for (final group in groups) {
    height = math.max(
      height,
      group.fold(0.0, (sum, index) => sum + heights[index]),
    );
  }
  return (height + 24).ceilToDouble();
}
