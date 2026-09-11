import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;

// Run from the repository root; reuse the existing brand, not Flutter's icon.
void main() {
  final logo = img.decodePng(
    File('assets/branding/logo.png').readAsBytesSync(),
  )!;
  const root = 'ios/Runner/Assets.xcassets';
  final catalog = jsonDecode(
    File('$root/AppIcon.appiconset/Contents.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  void render(String path, int size, {bool opaque = false}) {
    final canvas = img.Image(
      width: size,
      height: size,
      numChannels: opaque ? 3 : 4,
    );
    if (opaque) img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
    final mark = img.copyResize(
      logo,
      width: size,
      height: size,
      interpolation: img.Interpolation.cubic,
    );
    img.compositeImage(canvas, mark);
    File(path).writeAsBytesSync(img.encodePng(canvas));
  }

  for (final entry in catalog['images'] as List<dynamic>) {
    final size = double.parse((entry['size'] as String).split('x').first);
    final scale = double.parse((entry['scale'] as String).replaceAll('x', ''));
    render(
      '$root/AppIcon.appiconset/${entry['filename']}',
      (size * scale).round(),
      opaque: true,
    );
  }
  for (var scale = 1; scale <= 3; scale++) {
    final suffix = scale == 1 ? '' : '@${scale}x';
    render('$root/LaunchImage.imageset/LaunchImage$suffix.png', 120 * scale);
  }
}
