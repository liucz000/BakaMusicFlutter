import 'dart:async';

import 'package:baka_music/features/settings/player_status_bar_preference.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/player/player_page_route.dart';
import 'package:baka_music/player/player_screen_awake.dart';
import 'package:baka_music/player/player_status_bar.dart';
import 'package:baka_music/ui/system_bars.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingSettings extends PlayerStatusBarSettings {
  bool fail = true;

  @override
  Future<void> setEnabled(bool enabled) async {
    if (fail) throw StateError('save failed');
    await super.setEnabled(enabled);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const screen = MethodChannel('cc.baka.music/screen');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<bool> hidden;
  late List<MethodCall> platformCalls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    hidden = [];
    platformCalls = [];
    messenger.setMockMethodCallHandler(screen, (call) async {
      if (call.method == 'setStatusBarHidden') {
        hidden.add(call.arguments as bool);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      if (call.method == 'SystemChrome.setEnabledSystemUIOverlays') {
        final overlays = call.arguments as List<dynamic>;
        expectSync(overlays, contains('SystemUiOverlay.bottom'));
        hidden.add(!overlays.contains('SystemUiOverlay.top'));
      } else if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
        expectSync(call.arguments, 'SystemUiMode.edgeToEdge');
        hidden.add(false);
      }
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(screen, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<GlobalKey<NavigatorState>> mount(WidgetTester tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (_, child) =>
            BakaSystemBars(brightness: Brightness.dark, child: child!),
        home: const SizedBox(),
      ),
    );
    return navigator;
  }

  test(
    'defaults off, persists independently, and serializes changes',
    () async {
      final settings = PlayerStatusBarSettings();
      await settings.initialize();
      expect(settings.value, isFalse);
      await Future.wait([
        settings.setEnabled(true),
        settings.setEnabled(false),
        settings.setEnabled(true),
      ]);
      final restored = PlayerStatusBarSettings();
      await restored.initialize();
      expect(restored.value, isTrue);
      final awake = PlayerScreenAwakeSettings();
      await awake.initialize();
      expect(awake.value, isFalse);
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getBool(PlayerStatusBarSettings.preferenceKey),
        isTrue,
      );
      settings.dispose();
      restored.dispose();
      awake.dispose();
    },
  );

  test('invalid stored values remain disabled', () async {
    SharedPreferences.setMockInitialValues({
      PlayerStatusBarSettings.preferenceKey: 'true',
    });
    final settings = PlayerStatusBarSettings();
    await settings.initialize();
    expect(settings.value, isFalse);
    settings.dispose();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('route, popup and resume restore only status bar $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final settings = PlayerStatusBarSettings();
      await settings.setEnabled(true);
      final navigator = await mount(tester);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerStatusBar(settings: settings, child: const SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      expect(hidden.last, isTrue);
      showDialog<void>(
        context: navigator.currentContext!,
        builder: (_) => const AlertDialog(content: Text('dialog')),
      );
      await tester.pumpAndSettle();
      expect(hidden.last, isFalse);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(hidden.last, isTrue);
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(hidden.last, isFalse);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(hidden.last, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(hidden.last, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(hidden.last, isTrue);
      await enableBakaEdgeToEdge();
      await tester.pump();
      expect(hidden.last, isTrue);
      await settings.setEnabled(false);
      await tester.pump();
      expect(hidden.last, isFalse);
      await settings.setEnabled(true);
      await tester.pump();
      expect(hidden.last, isTrue);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(hidden.last, isFalse);
      if (platform == TargetPlatform.android) {
        expect(
          platformCalls.where(
            (call) => call.method == 'SystemChrome.setEnabledSystemUIOverlays',
          ),
          isEmpty,
        );
      }
      await tester.pumpWidget(const SizedBox());
      settings.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('stacked shared player routes preserve visibility ownership', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await PlayerStatusBarSettings.instance.setEnabled(true);
    final navigator = await mount(tester);
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(hidden.last, isTrue);
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(hidden.last, isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(hidden.last, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(hidden.last, isFalse);
    await PlayerStatusBarSettings.instance.setEnabled(false);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('disabled shared route never hides status bar', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final navigator = await mount(tester);
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(hidden, isNot(contains(true)));
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('metrics reapply is delayed and cancelled after leaving', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = PlayerStatusBarSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerStatusBar(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pump();
    final count = hidden.length;
    tester.binding.handleMetricsChanged();
    await tester.pump(const Duration(seconds: 1));
    expect(hidden.length, count);
    await tester.pump(const Duration(milliseconds: 100));
    expect(hidden.length, count + 1);
    tester.binding.handleMetricsChanged();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final releasedCount = hidden.length;
    await tester.pump(const Duration(seconds: 2));
    expect(hidden.length, releasedCount);
    expect(hidden.last, isFalse);
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('disposal releases after pending native hide', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final pending = Completer<void>();
    messenger.setMockMethodCallHandler(screen, (call) async {
      if (call.method != 'setStatusBarHidden') return null;
      final value = call.arguments as bool;
      hidden.add(value);
      if (value) await pending.future;
      return null;
    });
    final settings = PlayerStatusBarSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerStatusBar(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pump();
    expect(hidden.last, isTrue);
    await tester.pumpWidget(const SizedBox());
    pending.complete();
    await tester.pump();
    expect(hidden.last, isFalse);
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('native failure permits reapply and cleanup', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    bool fail = true;
    messenger.setMockMethodCallHandler(screen, (call) async {
      if (call.method != 'setStatusBarHidden') return null;
      hidden.add(call.arguments as bool);
      if (fail) {
        fail = false;
        throw PlatformException(code: 'temporary');
      }
      return null;
    });
    final settings = PlayerStatusBarSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerStatusBar(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pump();
    await BakaStatusBarVisibility.reapply();
    expect(hidden, [true, true]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(hidden.last, isFalse);
    expect(tester.takeException(), isNull);
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unsupported platforms do not change system bars', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = PlayerStatusBarSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerStatusBar(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    expect(hidden, isEmpty);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final brightness in Brightness.values) {
      testWidgets('preference fits narrow large text $language $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        activeLanguage = language;
        final settings = PlayerStatusBarSettings();
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: PlayerStatusBarPreference(
                        settings: settings,
                        onError: (_) => fail('Unexpected error'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final preference = tester.widget<MiuixSwitchPreference>(
          find.byType(MiuixSwitchPreference),
        );
        expect(preference.value, isFalse);
        preference.onChanged(true);
        await tester.pumpAndSettle();
        expect(settings.value, isTrue);
        expect(
          find.ancestor(
            of: find.byType(MiuixSwitchPreference),
            matching: find.byType(BakaCard),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        settings.dispose();
      });
    }
  }

  testWidgets('failed saves keep previous value and allow retry', (
    tester,
  ) async {
    final settings = _FailingSettings();
    final errors = <String>[];
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: PlayerStatusBarPreference(
              settings: settings,
              onError: errors.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<MiuixSwitchPreference>(find.byType(MiuixSwitchPreference))
        .onChanged(true);
    await tester.pumpAndSettle();
    expect(settings.value, isFalse);
    expect(errors, ['状态栏设置未保存，请重试']);
    settings.fail = false;
    tester
        .widget<MiuixSwitchPreference>(find.byType(MiuixSwitchPreference))
        .onChanged(true);
    await tester.pumpAndSettle();
    expect(settings.value, isTrue);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
  });
}
