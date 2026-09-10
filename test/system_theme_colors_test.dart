import 'dart:typed_data';

import 'package:baka_music/ui/appearance.dart';
import 'package:baka_music/ui/system_theme_colors.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const green = Color(0xFF36D167);
  tearDown(() {
    messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, null);
    AppearanceSettings.instance.value = const AppearanceOptions();
  });

  testWidgets(
    'Android core palette reaches both themes and refreshes on resume',
    (tester) async {
      var seed = green;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'getCorePalette') {
          return Int32List.fromList(List<int>.filled(65, seed.toARGB32()));
        }
        throw MissingPluginException(); // Android does not implement getAccentColor.
      });
      AppearanceSettings.instance.value = const AppearanceOptions(
        mode: MiuixColorSchemeMode.monetLight,
      );
      MiuixThemeData? theme;
      await tester.pumpWidget(
        BakaAppearance(
          child: Builder(
            builder: (context) {
              theme = MiuixTheme.of(context);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        theme!.colors.primary,
        miuixColorsFromSeed(seed: seed, dark: false).primary,
      );
      expect(calls, ['getCorePalette']);

      AppearanceSettings.instance.value = const AppearanceOptions(
        mode: MiuixColorSchemeMode.monetDark,
      );
      await tester.pumpAndSettle();
      expect(
        theme!.colors.primary,
        miuixColorsFromSeed(seed: seed, dark: true).primary,
      );

      seed = const Color(0xFFFF5722);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(
        theme!.colors.primary,
        miuixColorsFromSeed(seed: seed, dark: true).primary,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('desktop accent works when core palette is unsupported', () async {
    messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, (
      call,
    ) async {
      if (call.method == 'getAccentColor') return green.toARGB32();
      throw MissingPluginException();
    });
    final colors = await loadSystemThemeColors();
    expect(
      colors.light.primary,
      miuixColorsFromSeed(seed: green, dark: false).primary,
    );
    expect(
      colors.dark.primary,
      miuixColorsFromSeed(seed: green, dark: true).primary,
    );
  });

  test('platform errors retain the default fallback', () async {
    messenger.setMockMethodCallHandler(DynamicColorPlugin.channel, (
      call,
    ) async {
      throw PlatformException(code: 'unavailable');
    });
    final colors = await loadSystemThemeColors();
    expect(colors.light.primary, miuixMonetSystemColors(dark: false).primary);
    expect(colors.dark.primary, miuixMonetSystemColors(dark: true).primary);
  });
}
