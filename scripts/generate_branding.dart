import 'dart:io';

import 'package:image/image.dart' as img;

// Run from the repository root after replacing assets/branding/logo.png.
void main() {
  final logo = img.decodePng(
    File('assets/branding/logo.png').readAsBytesSync(),
  )!;
  const res = 'android/app/src/main/res';
  void writeImage(String path, int size, {int? logoSize}) {
    final resized = img.copyResize(
      logo,
      width: logoSize ?? size,
      height: logoSize ?? size,
      interpolation: img.Interpolation.cubic,
    );
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    img.compositeImage(
      canvas,
      resized,
      dstX: (size - resized.width) ~/ 2,
      dstY: (size - resized.height) ~/ 2,
    );
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(img.encodePng(canvas));
  }

  for (final entry in {
    'mdpi': 1.0,
    'hdpi': 1.5,
    'xhdpi': 2.0,
    'xxhdpi': 3.0,
    'xxxhdpi': 4.0,
  }.entries) {
    final density = entry.key;
    final scale = entry.value;
    writeImage('$res/mipmap-$density/ic_launcher.png', (48 * scale).round());
    writeImage('$res/drawable-$density/launch_logo.png', (192 * scale).round());
    // Keep the complete mark inside Android's circular splash/adaptive masks.
    writeImage(
      '$res/drawable-$density/splash_logo.png',
      (288 * scale).round(),
      logoSize: (192 * scale).round(),
    );
    writeImage(
      '$res/mipmap-$density/ic_launcher_foreground.png',
      (108 * scale).round(),
      logoSize: (66 * scale).round(),
    );
  }
}
