import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:baka_music/ui/appearance.dart';
import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/widgets/baka_card.dart';

class _HeldAppearanceStore extends InMemorySharedPreferencesStore {
  _HeldAppearanceStore(super.data) : super.withData();

  final entered = Completer<void>();
  final release = Completer<bool>();

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.${AppearanceSettings.optionsKey}') {
      entered.complete();
      if (!await release.future) return false;
    }
    return super.setValue(type, key, value);
  }
}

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

  test('display modes persist independently of theme and navigation', () async {
    const seed = Color(0xFF36D167);
    final settings = AppearanceSettings();
    addTearDown(settings.dispose);
    await settings.update(
      (old) => old.copyWith(
        mode: MiuixColorSchemeMode.monetDark,
        seed: seed,
        palette: MiuixThemePaletteStyle.vibrant,
        autoCollapseNavigation: false,
      ),
    );
    for (final mode in AppDisplayMode.values) {
      await settings.update((old) => old.copyWith(displayMode: mode));
      final restored = AppearanceSettings();
      await restored.restore();
      expect(restored.value.displayMode, mode);
      expect(restored.value.mode, MiuixColorSchemeMode.monetDark);
      expect(restored.value.seed, seed);
      expect(restored.value.palette, MiuixThemePaletteStyle.vibrant);
      expect(restored.value.autoCollapseNavigation, isFalse);
      restored.dispose();
    }
    await settings.update(
      (old) => old.copyWith(displayMode: AppDisplayMode.car),
    );
    await settings.setMonetEnabled(false);
    await settings.update((old) => old.copyWith(autoCollapseNavigation: true));
    await settings.restore();
    expect(settings.value.displayMode, AppDisplayMode.car);
  });

  for (final invalid in <Object?>[
    null,
    'unknown',
    'CAR',
    true,
    2,
    ['car'],
  ]) {
    test(
      'missing or invalid display mode safely restores automatic: $invalid',
      () async {
        SharedPreferences.setMockInitialValues({
          AppearanceSettings.optionsKey: jsonEncode({
            'displayMode': ?invalid,
            'mode': 'dark',
            'autoCollapseNavigation': false,
          }),
        });
        final settings = AppearanceSettings();
        addTearDown(settings.dispose);
        await settings.restore();
        expect(settings.value.displayMode, AppDisplayMode.automatic);
        expect(settings.value.mode, MiuixColorSchemeMode.dark);
        expect(settings.value.autoCollapseNavigation, isFalse);
      },
    );
  }

  test('failed display write never publishes a pending choice', () async {
    await SharedPreferences.getInstance();
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _HeldAppearanceStore(await previous.getAll());
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    final settings = AppearanceSettings();
    addTearDown(settings.dispose);
    var notifications = 0;
    settings.addListener(() => notifications++);
    final saving = settings.update(
      (old) => old.copyWith(displayMode: AppDisplayMode.car),
    );
    final rejected = expectLater(saving, throwsStateError);
    await store.entered.future;
    expect(settings.value.displayMode, AppDisplayMode.automatic);
    expect(notifications, 0);
    store.release.complete(false);
    await rejected;
    expect(settings.value.displayMode, AppDisplayMode.automatic);
    expect(notifications, 0);
    expect(await store.getAll(), isEmpty);
  });

  test(
    'navigation auto-collapse defaults on and persists independently',
    () async {
      expect(AppearanceOptions.fromJson({}).autoCollapseNavigation, isTrue);
      expect(
        AppearanceOptions.fromJson({'autoCollapseNavigation': 'false'})
            .autoCollapseNavigation,
        isTrue,
      );
      await AppearanceSettings.instance.update(
        (old) => old.copyWith(autoCollapseNavigation: false),
      );
      await AppearanceSettings.instance.setMonetEnabled(true);
      final restored = AppearanceSettings();
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.value.autoCollapseNavigation, isFalse);
      expect(restored.value.monet, isTrue);
      await restored.update(
        (old) => old.copyWith(autoCollapseNavigation: true),
      );
      await restored.restore();
      expect(restored.value.autoCollapseNavigation, isTrue);
    },
  );

  test(
    'legacy preference migrates and unsupported spec restores as 2021',
    () async {
      SharedPreferences.setMockInitialValues({
        AppearanceSettings.preferenceKey: true,
      });
      final settings = AppearanceSettings();
      await settings.restore();
      expect(settings.value.mode, MiuixColorSchemeMode.monetSystem);
      expect(settings.value.displayMode, AppDisplayMode.automatic);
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

  for (final invalid in <Object>[
    true,
    1,
    1.5,
    <String>['broken'],
  ]) {
    test(
      'mistyped appearance options retain valid legacy choice: $invalid',
      () async {
        SharedPreferences.setMockInitialValues({
          AppearanceSettings.optionsKey: invalid,
          AppearanceSettings.preferenceKey: true,
        });
        final settings = AppearanceSettings();
        addTearDown(settings.dispose);
        await settings.restore();
        expect(settings.value.mode, MiuixColorSchemeMode.monetSystem);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(AppearanceSettings.optionsKey), invalid);
        expect(prefs.get(AppearanceSettings.preferenceKey), true);
      },
    );
  }

  for (final invalid in <Object>[
    'true',
    1,
    1.5,
    <String>['true'],
  ]) {
    test(
      'mistyped legacy appearance restores system without rewriting: $invalid',
      () async {
        SharedPreferences.setMockInitialValues({
          AppearanceSettings.optionsKey: true,
          AppearanceSettings.preferenceKey: invalid,
        });
        final settings = AppearanceSettings();
        addTearDown(settings.dispose);
        await settings.restore();
        expect(settings.value.mode, MiuixColorSchemeMode.system);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.get(AppearanceSettings.optionsKey), true);
        expect(prefs.get(AppearanceSettings.preferenceKey), invalid);
        await settings.setMonetEnabled(true);
        final restored = AppearanceSettings();
        addTearDown(restored.dispose);
        await restored.restore();
        expect(restored.value.monet, isTrue);
        expect(prefs.get(AppearanceSettings.preferenceKey), invalid);
      },
    );
  }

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
    final displaySelector = find.byKey(const ValueKey('app-display-mode'));
    expect(
      find.ancestor(of: displaySelector, matching: find.byType(BakaCard)),
      findsOneWidget,
    );
    final selector = tester.widget<MiuixOverlayDropdownPreference>(
      displaySelector,
    );
    expect(selector.title, '显示布局');
    expect(selector.items, ['自动', '标准', '车载']);
    expect(selector.selectedIndex, AppDisplayMode.automatic.index);
    await tester.runAsync(() async {
      selector.onSelectedIndexChange!(AppDisplayMode.car.index);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MiuixOverlayDropdownPreference>(displaySelector)
          .selectedIndex,
      AppDisplayMode.car.index,
    );
    final restored = AppearanceSettings();
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.value.displayMode, AppDisplayMode.car);
    expect(find.textContaining('2025'), findsNothing);
    final preferences = tester.widget<Column>(
      find
          .descendant(of: find.byType(MiuixCard), matching: find.byType(Column))
          .first,
    );
    expect(
      preferences.children.last.key,
      const ValueKey('auto-collapse-navigation'),
    );
    for (final title in [
      '自动收起底栏',
      '主题模式',
      '主题种子色',
      '调色板风格',
      '配色规范',
      '图标与壁纸',
      '播放页外观',
    ]) {
      expect(
        find.ancestor(of: find.text(title), matching: find.byType(MiuixCard)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom seed hex input validates, syncs, saves and cancels', (
    tester,
  ) async {
    const original = Color(0xFF3482FF);
    AppearanceSettings.instance.value = const AppearanceOptions(
      mode: MiuixColorSchemeMode.monetLight,
      seed: original,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MiuixSystemTheme(
          child: Scaffold(
            body: SingleChildScrollView(
              child: AppearancePreferences(onError: () => fail('Save failed')),
            ),
          ),
        ),
      ),
    );
    Future<void> openEditor() async {
      final dropdown = tester
          .widgetList<MiuixOverlayDropdownPreference>(
            find.byType(MiuixOverlayDropdownPreference),
          )
          .firstWhere((widget) => widget.title == '主题种子色');
      dropdown.onSelectedIndexChange!(appearanceSeedColors.length + 1);
      await tester.pumpAndSettle();
    }

    final input = find.byKey(const ValueKey('seed-color-hex-input'));
    MiuixButton apply() => tester.widget<MiuixButton>(
      find.ancestor(of: find.text('应用颜色'), matching: find.byType(MiuixButton)),
    );
    await openEditor();
    expect(tester.widget<MiuixTextField>(input).controller!.text, '#3482FF');
    expect(
      find.ancestor(of: input, matching: find.byType(MiuixCard)),
      findsOneWidget,
    );
    for (final value in ['', '#123', '#GG0000', '#FF123456']) {
      await tester.enterText(input, value);
      await tester.pump();
      expect(apply().onPressed, isNull);
      expect(find.text('请输入 6 位十六进制颜色值，例如 #6750A4'), findsOneWidget);
      expect(AppearanceSettings.instance.value.seed, original);
    }
    for (final value in ['a1b2c3', ' #a1B2c3 ']) {
      await tester.enterText(input, value);
      await tester.pump();
      expect(apply().onPressed, isNotNull);
      expect(
        tester.widget<MiuixColorPicker>(find.byType(MiuixColorPicker)).color,
        const Color(0xFFA1B2C3),
      );
    }
    tester
        .widget<MiuixColorPicker>(find.byType(MiuixColorPicker))
        .onColorChanged(const Color(0xFF112233));
    await tester.pump();
    expect(tester.widget<MiuixTextField>(input).controller!.text, '#112233');
    await tester.enterText(input, '#a1b2c3');
    await tester.pump();
    await tester.runAsync(() async {
      await (apply().onPressed! as Future<void> Function())();
    });
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    final restored = AppearanceSettings();
    await restored.restore();
    expect(restored.value.seed, const Color(0xFFA1B2C3));
    restored.dispose();
    await openEditor();
    await tester.enterText(input, 'invalid');
    await tester.pump();
    tester.widget<MiuixTextButton>(find.byType(MiuixTextButton)).onPressed!();
    await tester.pumpAndSettle();
    await openEditor();
    expect(tester.widget<MiuixTextField>(input).controller!.text, '#A1B2C3');
    expect(apply().onPressed, isNotNull);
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
