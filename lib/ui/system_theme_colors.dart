import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

/// Read once for both brightness variants. Android exposes a core palette,
/// whereas desktop platforms expose an accent color (not an Android API).
Future<({MiuixColors light, MiuixColors dark})> loadSystemThemeColors() async {
  Color? seed;
  try {
    final palette = await DynamicColorPlugin.getCorePalette();
    if (palette != null) seed = Color(palette.primary.get(50));
  } catch (error) {
    debugPrint('System theme palette read failed: $error');
  }
  if (seed == null) {
    try {
      seed = await DynamicColorPlugin.getAccentColor();
    } catch (error) {
      debugPrint('System theme accent read failed: $error');
    }
  }
  MiuixColors colors(bool dark) => seed == null
      ? miuixMonetSystemColors(dark: dark)
      : miuixColorsFromSeed(
          seed: seed,
          dark: dark,
          paletteStyle: MiuixThemePaletteStyle.tonalSpot,
          colorSpec: MiuixThemeColorSpec.spec2021,
        );
  return (light: colors(false), dark: colors(true));
}
