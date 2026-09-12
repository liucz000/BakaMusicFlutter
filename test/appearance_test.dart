import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:baka_music/ui/appearance.dart';
import 'package:baka_music/features/settings/appearance_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppearanceSettings.instance.value = const AppearanceOptions();
  });

  test('restores the saved Monet preference', () async {
    await AppearanceSettings.instance.setMonetEnabled(true);
    final restored = AppearanceSettings();
    await restored.restore();
    expect(restored.value.monet, isTrue);
    restored.dispose();
  });

  test(
    'legacy preference migrates and unsupported spec restores as 2021',
    () async {
      SharedPreferences.setMockInitialValues({
        AppearanceSettings.preferenceKey: true,
      });
      final settings = AppearanceSettings();
      await settings.restore();
      expect(settings.value.mode, MiuixColorSchemeMode.monetSystem);
      expect(
        AppearanceOptions.fromJson({'spec': 'spec2025'}).spec,
        MiuixThemeColorSpec.spec2021,
      );
      await settings.update(
        (old) => old.copyWith(
          mode: MiuixColorSchemeMode.monetDark,
          seed: const Color(0xFF36D167),
          palette: MiuixThemePaletteStyle.vibrant,
        ),
      );
      final restored = AppearanceSettings();
      await restored.restore();
      expect(restored.value.mode, MiuixColorSchemeMode.monetDark);
      expect(restored.value.seed, const Color(0xFF36D167));
      expect(restored.value.palette, MiuixThemePaletteStyle.vibrant);
      settings.dispose();
      restored.dispose();
    },
  );

  testWidgets('custom palette and forced brightness reach theme', (
    tester,
  ) async {
    MiuixThemeData? theme;
    AppearanceSettings.instance.value = const AppearanceOptions(
      mode: MiuixColorSchemeMode.monetDark,
      seed: Color(0xFF36D167),
      palette: MiuixThemePaletteStyle.vibrant,
    );
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(platformBrightness: Brightness.light),
        child: BakaAppearance(
          child: Builder(
            builder: (context) {
              theme = MiuixTheme.of(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(theme!.brightness, Brightness.dark);
    expect(
      theme!.colors.primary,
      miuixColorsFromSeed(
        seed: const Color(0xFF36D167),
        paletteStyle: MiuixThemePaletteStyle.vibrant,
        dark: true,
      ).primary,
    );
  });

  testWidgets('appearance options stay in a card and show only 2021', (
    tester,
  ) async {
    AppearanceSettings.instance.value = const AppearanceOptions(
      mode: MiuixColorSchemeMode.monetLight,
      seed: Color(0xFF3482FF),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MiuixSystemTheme(
          child: Scaffold(
            body: SingleChildScrollView(
              child: AppearancePreferences(onError: () {}),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2021'), findsOneWidget);
    expect(find.textContaining('2025'), findsNothing);
    for (final title in ['主题模式', '主题种子色', '调色板风格', '配色规范', '自定义主题壁纸']) {
      expect(
        find.ancestor(of: find.text(title), matching: find.byType(MiuixCard)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Monet fallback follows brightness and can be disabled', (
    tester,
  ) async {
    MiuixThemeData? theme;
    Widget app(Brightness brightness) => MediaQuery(
      data: MediaQueryData(platformBrightness: brightness),
      child: BakaAppearance(
        child: Builder(
          builder: (context) {
            theme = MiuixTheme.of(context);
            return const SizedBox();
          },
        ),
      ),
    );

    await tester.pumpWidget(app(Brightness.light));
    expect(theme!.colors.primary, lightColorScheme().primary);
    await tester.runAsync(
      () => AppearanceSettings.instance.setMonetEnabled(true),
    );
    await tester.pumpAndSettle();
    expect(theme!.colors.primary, miuixMonetSystemColors(dark: false).primary);

    await tester.pumpWidget(app(Brightness.dark));
    await tester.pumpAndSettle();
    expect(theme!.brightness, Brightness.dark);
    expect(theme!.colors.primary, miuixMonetSystemColors(dark: true).primary);

    await tester.runAsync(
      () => AppearanceSettings.instance.setMonetEnabled(false),
    );
    await tester.pumpAndSettle();
    expect(theme!.colors.primary, darkColorScheme().primary);
  });
}
