import 'package:baka_music/player/artwork_palette.dart';
import 'package:baka_music/player/lyric_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('dominant artwork bucket wins over a smaller accent region', () {
    final image = img.Image(width: 40, height: 20);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        image.setPixelRgba(x, y, x < 30 ? 230 : 20, 20, x < 30 ? 30 : 230, 255);
      }
    }

    final argb = extractArtworkAccentFromImage(image);
    final red = (argb >> 16) & 0xff;
    final blue = argb & 0xff;
    expect(red, greaterThan(180));
    expect(blue, lessThan(80));
  });

  test('transparent pixels do not displace an opaque cover color', () {
    final image = img.Image(width: 20, height: 20, numChannels: 4);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (x < 15) {
          image.setPixelRgba(x, y, 0, 255, 0, 0);
        } else {
          image.setPixelRgba(x, y, 245, 130, 20, 255);
        }
      }
    }

    final argb = extractArtworkAccentFromImage(image);
    expect((argb >> 16) & 0xff, greaterThan(200));
    expect((argb >> 8) & 0xff, inInclusiveRange(90, 170));
  });

  test('artwork accent is corrected to readable contrast on light surface', () {
    final theme = ThemeData(
      colorScheme: const ColorScheme.light(surface: Color(0xfffafafa)),
    );
    final palette = LyricPalette.fromTheme(
      theme,
      artworkAccent: const Color(0xffffdf40),
    );

    expect(
      _contrast(palette.current, theme.colorScheme.surface),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('artwork accent is corrected to readable contrast on dark surface', () {
    final theme = ThemeData(
      colorScheme: const ColorScheme.dark(surface: Color(0xff101010)),
    );
    final palette = LyricPalette.fromTheme(
      theme,
      artworkAccent: const Color(0xff172070),
    );

    expect(
      _contrast(palette.current, theme.colorScheme.surface),
      greaterThanOrEqualTo(4.5),
    );
  });
}

double _contrast(Color a, Color b) {
  final al = a.computeLuminance();
  final bl = b.computeLuminance();
  final high = al > bl ? al : bl;
  final low = al > bl ? bl : al;
  return (high + 0.05) / (low + 0.05);
}
