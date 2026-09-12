import 'dart:io';

import 'package:flutter/services.dart';

/// Optional host visual QA, not production fonts or device typography proof.
/// Ordinary regression tests retain Flutter's deterministic default test font.
const _fontPath = String.fromEnvironment('wallpaper.font');
const _iconsPath = String.fromEnvironment('wallpaper.icons');
String? get wallpaperQaFontFamily => _fontPath.isEmpty ? null : 'WallpaperQA';

Future<void> loadWallpaperQaFonts() async {
  for (final entry in {
    'WallpaperQA': _fontPath,
    'MaterialIcons': _iconsPath,
  }.entries) {
    if (entry.value.isEmpty) continue;
    final loader = FontLoader(entry.key)
      ..addFont(File(entry.value).readAsBytes().then(ByteData.sublistView));
    await loader.load();
  }
}
