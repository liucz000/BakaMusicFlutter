import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:baka_music/ui/adaptive/adaptive_display.dart';
import 'package:baka_music/ui/appearance.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';

void main() {
  setUp(() {
    AppearanceSettings.instance.value = const AppearanceOptions();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AppearanceSettings.instance.value = const AppearanceOptions();
  });

  Future<void> window(WidgetTester tester, Size size, {double dpr = 1}) async {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = size * dpr;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }

  Widget host(Widget child, {MediaQueryData? media}) => BakaAppearance(
    child: Builder(
      builder: (context) => MaterialApp(
        theme: ThemeData(brightness: MiuixTheme.of(context).brightness),
        builder: (context, navigator) => MediaQuery(
          data: media ?? MediaQuery.of(context),
          child: AdaptiveDisplay(child: navigator!),
        ),
        home: child,
      ),
    ),
  );

  for (final profile in [
    (TargetPlatform.android, const Size(2560, 1440), 1.0, true, 2.0),
    (TargetPlatform.android, const Size(2560, 1600), 1.0, true, 2.0),
    (TargetPlatform.android, const Size(3840, 2160), 1.0, true, 2.0),
    (TargetPlatform.android, const Size(2560, 1440), 1.25, true, 2.0),
    (TargetPlatform.android, const Size(2560, 1440), 1.5, false, 1.0),
    (TargetPlatform.android, const Size(1999, 1200), 1.0, false, 1.0),
    (TargetPlatform.android, const Size(2560, 999), 1.0, false, 1.0),
    (
      TargetPlatform.android,
      const Size(2560 / 1.5, 1440 / 1.5),
      1.5,
      false,
      1.0,
    ),
    (TargetPlatform.android, const Size(1280, 720), 2.0, false, 1.0),
    (TargetPlatform.android, const Size(800, 1280), 1.0, false, 1.0),
    (TargetPlatform.iOS, const Size(2560, 1440), 1.0, false, 1.0),
    (TargetPlatform.windows, const Size(2560, 1440), 1.0, false, 1.0),
  ]) {
    testWidgets('automatic display profile $profile', (tester) async {
      debugDefaultTargetPlatformOverride = profile.$1;
      await window(tester, profile.$2, dpr: profile.$3);
      late MediaQueryData media;
      late BoxConstraints constraints;
      late bool car;
      late double scale;
      await tester.pumpWidget(
        host(
          LayoutBuilder(
            builder: (context, value) {
              constraints = value;
              media = MediaQuery.of(context);
              car = AppDisplayScope.carOf(context);
              scale = AppDisplayScope.scaleOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      expect(car, profile.$4);
      expect(scale, profile.$5);
      expect(media.size, profile.$2 / profile.$5);
      expect(media.devicePixelRatio, profile.$3 * profile.$5);
      expect(constraints.biggest, profile.$2 / profile.$5);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'standard overrides auto; manual car uses guarded landscape scene',
    (tester) async {
      await window(tester, const Size(2560, 1440));
      final key = GlobalKey();
      await tester.pumpWidget(
        host(Builder(key: key, builder: (_) => const SizedBox())),
      );
      AppearanceSettings.instance.value = const AppearanceOptions(
        displayMode: AppDisplayMode.standard,
      );
      await tester.pump();
      expect(AppDisplayScope.carOf(key.currentContext!), isFalse);
      expect(AppDisplayScope.scaleOf(key.currentContext!), 1);

      AppearanceSettings.instance.value = const AppearanceOptions(
        displayMode: AppDisplayMode.car,
      );
      tester.view.physicalSize = const Size(1600, 900);
      await tester.pump();
      expect(AppDisplayScope.carOf(key.currentContext!), isTrue);
      expect(AppDisplayScope.scaleOf(key.currentContext!), 1.25);
      tester.view.physicalSize = const Size(900, 1600);
      await tester.pump();
      expect(AppDisplayScope.carOf(key.currentContext!), isFalse);
      tester.view.physicalSize = const Size(799, 480);
      await tester.pump();
      expect(AppDisplayScope.carOf(key.currentContext!), isFalse);
      tester.view.physicalSize = const Size(800, 480);
      await tester.pump();
      expect(AppDisplayScope.carOf(key.currentContext!), isTrue);
      expect(AppDisplayScope.scaleOf(key.currentContext!), 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'scaled scene maps pointer, safe areas, keyboard and display features once',
    (tester) async {
      await window(tester, const Size(2560, 1440));
      const feature = DisplayFeature(
        bounds: Rect.fromLTWH(1200, 0, 40, 1440),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureFlat,
      );
      final original = MediaQueryData(
        size: const Size(2560, 1440),
        devicePixelRatio: 1,
        textScaler: TextScaler.linear(1.5),
        padding: const EdgeInsets.only(top: 48),
        viewPadding: const EdgeInsets.only(top: 48, bottom: 32),
        viewInsets: const EdgeInsets.only(bottom: 400),
        systemGestureInsets: const EdgeInsets.symmetric(horizontal: 20),
        displayCornerRadii: const BorderRadius.only(
          topLeft: Radius.circular(48),
          topRight: Radius.circular(32),
          bottomLeft: Radius.circular(24),
          bottomRight: Radius.circular(16),
        ),
        displayFeatures: const [feature],
        highContrast: true,
        disableAnimations: true,
        platformBrightness: Brightness.dark,
      );
      late MediaQueryData scene;
      late BoxConstraints available;
      Offset? pointer;
      final target = GlobalKey();
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) {
              scene = MediaQuery.of(context);
              return Scaffold(
                body: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      available = constraints;
                      return Align(
                        alignment: Alignment.topLeft,
                        child: GestureDetector(
                          key: target,
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (details) =>
                              pointer = details.localPosition,
                          child: const SizedBox(width: 100, height: 80),
                        ),
                      );
                    },
                  ),
                ),
              );
            },
          ),
          media: original,
        ),
      );
      expect(scene.padding, const EdgeInsets.only(top: 24));
      expect(scene.viewPadding, const EdgeInsets.only(top: 24, bottom: 16));
      expect(scene.viewInsets, const EdgeInsets.only(bottom: 200));
      expect(
        scene.systemGestureInsets,
        const EdgeInsets.symmetric(horizontal: 10),
      );
      expect(
        scene.displayFeatures.single.bounds,
        const Rect.fromLTWH(600, 0, 20, 720),
      );
      expect(scene.displayFeatures.single.type, feature.type);
      expect(scene.displayFeatures.single.state, feature.state);
      expect(scene.displayCornerRadii, original.displayCornerRadii! / 2);
      expect(scene.textScaler, same(original.textScaler));
      expect(scene.textScaler.scale(20), 30);
      expect(scene.highContrast, isTrue);
      expect(scene.disableAnimations, isTrue);
      expect(scene.platformBrightness, Brightness.dark);
      expect(available.biggest, const Size(1280, 496));
      expect(tester.getTopLeft(find.byKey(target)), const Offset(0, 48));
      await tester.tapAt(const Offset(100, 128));
      expect(pointer, const Offset(50, 40));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'navigator, popup and mounted state survive mode theme and rotation',
    (tester) async {
      await window(tester, const Size(2560, 1440));
      final home = GlobalKey<_RetainedState>();
      await tester.pumpWidget(host(_Retained(key: home)));
      final retained = home.currentState;
      Navigator.of(home.currentContext!).push(
        MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  content: Text(
                    'popup scale ${AppDisplayScope.scaleOf(context)}',
                  ),
                ),
              ),
              child: const Text('open popup'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open popup'));
      await tester.pumpAndSettle();
      expect(find.text('popup scale 2.0'), findsOneWidget);
      AppearanceSettings.instance.value = const AppearanceOptions(
        displayMode: AppDisplayMode.standard,
        mode: MiuixColorSchemeMode.dark,
      );
      await tester.pumpAndSettle();
      expect(find.text('popup scale 1.0'), findsOneWidget);
      expect(home.currentState, same(retained));
      expect(
        Theme.of(tester.element(find.byType(AlertDialog))).brightness,
        Brightness.dark,
      );
      AppearanceSettings.instance.value = const AppearanceOptions(
        mode: MiuixColorSchemeMode.dark,
      );
      tester.view.physicalSize = const Size(1440, 2560);
      await tester.pumpAndSettle();
      expect(find.text('popup scale 1.0'), findsOneWidget);
      tester.view.physicalSize = const Size(2560, 1440);
      await tester.pumpAndSettle();
      expect(find.text('popup scale 2.0'), findsOneWidget);
      Navigator.of(home.currentContext!).pop();
      await tester.pumpAndSettle();
      expect(find.text('open popup'), findsOneWidget);
      Navigator.of(home.currentContext!).pop();
      await tester.pumpAndSettle();
      expect(home.currentState, same(retained));
      expect(find.text('retained'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _Retained extends StatefulWidget {
  const _Retained({super.key});

  @override
  State<_Retained> createState() => _RetainedState();
}

class _RetainedState extends State<_Retained> {
  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('retained'));
}
