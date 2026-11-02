import 'dart:async';

import 'package:baka_music/features/settings/player_screen_awake_preference.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/player/player_page_route.dart';
import 'package:baka_music/player/player_screen_awake.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingSettings extends PlayerScreenAwakeSettings {
  bool fail = true;

  @override
  Future<void> setEnabled(bool enabled) async {
    if (fail) throw StateError('save failed');
    await super.setEnabled(enabled);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/screen');
  late List<bool> requests;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    requests = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'setKeepScreenOn') {
            requests.add(call.arguments as bool);
          }
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('defaults off and restores persisted preference', () async {
    final settings = PlayerScreenAwakeSettings();
    await settings.initialize();
    expect(settings.value, isFalse);
    await settings.setEnabled(true);
    final restored = PlayerScreenAwakeSettings();
    await restored.initialize();
    expect(restored.value, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        PlayerScreenAwakeSettings.preferenceKey,
      ),
      isTrue,
    );
    settings.dispose();
    restored.dispose();
  });

  test('serializes rapid writes and ignores invalid stored values', () async {
    SharedPreferences.setMockInitialValues({
      PlayerScreenAwakeSettings.preferenceKey: 'true',
    });
    final settings = PlayerScreenAwakeSettings();
    await settings.initialize();
    expect(settings.value, isFalse);
    await Future.wait([
      settings.setEnabled(true),
      settings.setEnabled(false),
      settings.setEnabled(true),
    ]);
    expect(settings.value, isTrue);
    settings.dispose();
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('route and foreground own screen state on $platform', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      final settings = PlayerScreenAwakeSettings();
      await settings.setEnabled(true);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const SizedBox()),
      );
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerScreenAwake(settings: settings, child: const SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests.last, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(requests.last, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(requests.last, isTrue);

      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const SizedBox()),
      );
      await tester.pumpAndSettle();
      expect(requests.last, isFalse);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(requests.last, isTrue);

      await settings.setEnabled(false);
      await tester.pump();
      expect(requests.last, isFalse);
      await settings.setEnabled(true);
      await tester.pump();
      expect(requests.last, isTrue);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(requests.last, isFalse);
      await tester.pumpWidget(const SizedBox());
      settings.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('shared player route releases after dialog and disposal', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await PlayerScreenAwakeSettings.instance.setEnabled(true);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(requests.last, isTrue);
    showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => const AlertDialog(content: Text('dialog')),
    );
    await tester.pumpAndSettle();
    expect(requests.last, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(requests.last, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(requests.last, isFalse);
    await PlayerScreenAwakeSettings.instance.setEnabled(false);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('stacked player routes do not release each other', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await PlayerScreenAwakeSettings.instance.setEnabled(true);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    navigator.currentState!.push(
      PlayerPageRoute(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(requests.last, isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(requests.last, isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(requests.last, isFalse);
    await tester.pumpWidget(const SizedBox());
    await PlayerScreenAwakeSettings.instance.setEnabled(false);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('disposal releases after an in-flight platform request', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final pending = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final enabled = call.arguments as bool;
          requests.add(enabled);
          if (enabled) await pending.future;
          return null;
        });
    final settings = PlayerScreenAwakeSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreenAwake(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pump();
    expect(requests.last, isTrue);
    await tester.pumpWidget(const SizedBox());
    pending.complete();
    await tester.pump();
    expect(requests.last, isFalse);
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('platform failures do not block later lifecycle requests', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    bool fail = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final enabled = call.arguments as bool;
          requests.add(enabled);
          if (enabled && fail) {
            fail = false;
            throw PlatformException(code: 'temporary');
          }
          return null;
        });
    final settings = PlayerScreenAwakeSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreenAwake(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(requests, [true, false, true]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(requests.last, isFalse);
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('video override follows playback, foreground and route disposal', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = PlayerScreenAwakeSettings();
    await settings.initialize();
    final playing = ValueNotifier(false);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const SizedBox()),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => ValueListenableBuilder<bool>(
          valueListenable: playing,
          builder: (_, enabled, _) => PlayerScreenAwake(
            settings: settings,
            enabled: enabled,
            child: const SizedBox(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    playing.value = true;
    await tester.pump();
    expect(requests.last, isTrue);
    expect(settings.value, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(requests.last, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(requests.last, isTrue);

    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const SizedBox()),
    );
    await tester.pumpAndSettle();
    expect(requests.last, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(requests.last, isTrue);

    // A paused/finished video releases even if music-page always-on is enabled.
    await settings.setEnabled(true);
    playing.value = false;
    await tester.pump();
    expect(requests.last, isFalse);
    playing.value = true;
    await tester.pump();
    expect(requests.last, isTrue);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(requests.last, isFalse);
    await tester.pumpWidget(const SizedBox());
    playing.dispose();
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('disabled player never keeps screen on', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final settings = PlayerScreenAwakeSettings();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreenAwake(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, isNot(contains(true)));
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unsupported platforms never request screen changes', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final settings = PlayerScreenAwakeSettings();
    await settings.setEnabled(true);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerScreenAwake(settings: settings, child: const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final brightness in Brightness.values) {
      testWidgets('setting fits narrow large text $language $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        activeLanguage = language;
        final settings = PlayerScreenAwakeSettings();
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
                      child: PlayerScreenAwakePreference(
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

  testWidgets('failed saves keep switch off and allow retry', (tester) async {
    final settings = _FailingSettings();
    final errors = <String>[];
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: PlayerScreenAwakePreference(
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
    expect(errors, ['亮屏设置未保存，请重试']);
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
