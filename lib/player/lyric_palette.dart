// LyricPalette —— 歌词三档配色（PORTING §5）。
// 当前行从封面主色派生，并针对歌词区 surface 遮罩校正对比度。

import 'package:flutter/material.dart';

class LyricPalette {
  const LyricPalette({
    required this.current,
    required this.normal,
    required this.translation,
  });

  /// 当前行（卡拉OK填充的主色）。
  final Color current;

  /// 非当前行。
  final Color normal;

  /// 翻译行。
  final Color translation;

  factory LyricPalette.fromTheme(ThemeData theme, {Color? artworkAccent}) {
    final accent = _ensureContrast(
      artworkAccent ?? theme.colorScheme.primary,
      theme.colorScheme.surface,
      4.5,
    );
    final onSurface = theme.colorScheme.onSurface;
    return LyricPalette(
      current: accent,
      normal: onSurface.withValues(alpha: 0.55),
      translation: onSurface.withValues(alpha: 0.38),
    );
  }

  static Color _ensureContrast(Color foreground, Color background, double min) {
    if (_contrastRatio(foreground, background) >= min) return foreground;
    final towardWhite = _contrastCandidate(
      foreground,
      background,
      Colors.white,
      min,
    );
    final towardBlack = _contrastCandidate(
      foreground,
      background,
      Colors.black,
      min,
    );
    return towardWhite.$2 <= towardBlack.$2 ? towardWhite.$1 : towardBlack.$1;
  }

  static (Color, double) _contrastCandidate(
    Color source,
    Color background,
    Color target,
    double min,
  ) {
    for (var step = 1; step <= 20; step++) {
      final amount = step / 20;
      final candidate = Color.lerp(source, target, amount)!;
      if (_contrastRatio(candidate, background) >= min) {
        return (candidate, amount);
      }
    }
    return (target, 1);
  }

  static double _contrastRatio(Color a, Color b) {
    final light = a.computeLuminance();
    final dark = b.computeLuminance();
    final high = light >= dark ? light : dark;
    final low = light >= dark ? dark : light;
    return (high + 0.05) / (low + 0.05);
  }
}

/// 字体统一出口（PORTING §5 第 6 项：禁止字面量散落）。
class LyricFont {
  const LyricFont._();

  static const family = 'sans-serif';
  static const horizontalPadding = 8.0;

  // Match desktop lyrics; every role scales from the same original-line size.
  static const romanizationScale = .7;
  static const translationScale = .8;

  static double originalSize(double size, {required bool background}) =>
      size * (background ? 22 / 28 : 1);

  static TextStyle lineStyle(double size, Color color) => TextStyle(
    fontFamily: family,
    fontSize: size,
    fontWeight: FontWeight.w600,
    color: color,
    height: 1.4,
  );

  static TextStyle translationStyle(double size, Color color) => TextStyle(
    fontFamily: family,
    fontSize: size * translationScale,
    fontWeight: FontWeight.w400,
    color: color,
    height: 1.35,
  );

  static TextStyle romanizationStyle(double size, Color color) => TextStyle(
    fontFamily: family,
    fontSize: size * romanizationScale,
    fontWeight: FontWeight.w400,
    color: color,
    height: 1.35,
  );
}
