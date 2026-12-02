import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/player_visualization_preferences.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:baka_music/services/player_visualization_capture.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingSettings extends PlayerVisualizationSettings {
  bool fail = true;
  @override
  Future<void> update(PlayerVisualizationOptions options) async {
    if (fail) throw StateError('Save failed');
    await super.update(options);
  }
}

class _CountingSettings extends PlayerVisualizationSettings {
  int updates = 0;
  @override
  Future<void> update(PlayerVisualizationOptions options) async {
    updates++;
    await super.update(options);
  }
}

void main() {
  const qaDirectory = String.fromEnvironment('player.qaDirectory');
  if (qaDirectory.isNotEmpty) {
    testWidgets('appearance panel visual fixture', (tester) async {
      tester.view.physicalSize = const Size(680, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const font = String.fromEnvironment('player.qaFont');
      if (font.isNotEmpty) {
        await tester.runAsync(() async {
          await (FontLoader('visualization-qa')
                ..addFont(File(font).readAsBytes().then(ByteData.sublistView)))
              .load();
        });
      }
      final settings = PlayerVisualizationSettings();
      await settings.initialize();
      settings.value = const PlayerVisualizationOptions(
        style: PlayerVisualizationStyle.segmented,
      );
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            theme: ThemeData(fontFamily: 'visualization-qa'),
            home: RepaintBoundary(
              key: boundaryKey,
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: PlayerVisualizationPreferences(settings: settings),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await File('$qaDirectory/visualization-panel.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox.shrink());
      settings.dispose();
    });
  }
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    activeLanguage = 'zh-Hans';
    PlayerVisualizationCapture.status.value = null;
  });
  Future<void> mount(
    WidgetTester tester,
    PlayerVisualizationSettings settings, {
    bool embedded = false,
    double scale = 1,
  }) => tester.pumpWidget(
    MiuixSystemTheme(
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: PlayerVisualizationPreferences(
                settings: settings,
                embedded: embedded,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  for (final embedded in [true, false]) {
    testWidgets('ten previews fit narrow large text embedded=$embedded', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settings = PlayerVisualizationSettings();
      await mount(tester, settings, embedded: embedded, scale: 2);
      await tester.pumpAndSettle();
      for (final style in PlayerVisualizationStyle.values) {
        expect(
          find.byKey(ValueKey('player-visualization-${style.name}')),
          findsOneWidget,
        );
      }
      expect(find.byType(BakaCard), embedded ? findsNothing : findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-visualization-rainbow')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('player-visualization-off')));
      await tester.pumpAndSettle();
      expect(settings.value.style, PlayerVisualizationStyle.off);
      expect(find.byType(Slider), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      settings.dispose();
    });
  }

  testWidgets('unsupported selection does not overwrite saved style', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final settings = PlayerVisualizationSettings();
    await mount(tester, settings);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('player-visualization-segmented')),
    );
    await tester.pumpAndSettle();
    expect(settings.value.style, PlayerVisualizationStyle.wave);
    expect(find.text('当前设备暂不支持音频频谱'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets('audio tuning and capture status are shared and visible', (
    tester,
  ) async {
    final settings = PlayerVisualizationSettings();
    await settings.update(
      const PlayerVisualizationOptions(style: PlayerVisualizationStyle.bars),
    );
    await mount(tester, settings);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('player-visualization-rainbow')),
      findsNothing,
    );
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('player-visualization-height')),
    );
    slider.onChanged!(135);
    await tester.pumpAndSettle();
    expect(settings.value.height, 100);
    slider.onChangeEnd!(135);
    await tester.pumpAndSettle();
    expect(settings.value.height, 135);
    PlayerVisualizationCapture.status.value = '音乐可视化暂不可用，请重新选择样式';
    await tester.pump();
    expect(find.text('音乐可视化暂不可用，请重新选择样式'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets('every active style exposes optional blur controls', (
    tester,
  ) async {
    final settings = PlayerVisualizationSettings();
    await settings.initialize();
    await mount(tester, settings);
    for (final style in PlayerVisualizationStyle.values) {
      await settings.update(PlayerVisualizationOptions(style: style));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('player-visualization-rainbow')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('player-visualization-blur')),
        findsNothing,
      );
      final active = style != PlayerVisualizationStyle.off;
      expect(
        find.byKey(const ValueKey('player-visualization-blur-enabled')),
        active ? findsOneWidget : findsNothing,
      );
      expect(find.byType(Slider), active ? findsNWidgets(2) : findsNothing);
      for (final key in ['height', 'opacity']) {
        expect(
          find.byKey(ValueKey('player-visualization-$key')),
          active ? findsOneWidget : findsNothing,
        );
      }
      await settings.update(
        settings.value.copyWith(blurEnabled: true, blur: 12),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Slider), active ? findsNWidgets(3) : findsNothing);
      expect(
        find.byKey(const ValueKey('player-visualization-blur')),
        active ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  for (final field in ['height', 'opacity', 'blur']) {
    testWidgets('$field drag stays local until one end commit', (tester) async {
      final settings = _CountingSettings();
      await settings.initialize();
      await settings.update(
        const PlayerVisualizationOptions(blurEnabled: true, blur: 12),
      );
      settings.updates = 0;
      var published = 0;
      settings.addListener(() => published++);
      final before = settings.value;
      await mount(tester, settings);
      await tester.pumpAndSettle();
      final finder = find.byKey(ValueKey('player-visualization-$field'));
      final values = switch (field) {
        'height' => [110.0, 125.0, 140.0],
        'opacity' => [90.0, 75.0, 60.0],
        _ => [15.0, 20.0, 25.0],
      };
      for (final value in values) {
        tester.widget<Slider>(finder).onChanged!(value);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(finder).value, value);
        expect(settings.value, before);
        expect(settings.updates, 0);
        expect(published, 0);
      }
      tester.widget<Slider>(finder).onChangeEnd!(values.last);
      await tester.pumpAndSettle();
      expect(settings.updates, 1);
      expect(published, 1);
      expect(settings.value, switch (field) {
        'height' => before.copyWith(height: values.last),
        'opacity' => before.copyWith(opacity: values.last),
        _ => before.copyWith(blur: values.last),
      });
      await tester.pumpWidget(const SizedBox.shrink());
      settings.dispose();
    });
  }

  testWidgets('first blur enable chooses a visible strength', (tester) async {
    final settings = PlayerVisualizationSettings();
    await mount(tester, settings);
    await tester.pumpAndSettle();
    expect(settings.value.blurEnabled, isFalse);
    expect(settings.value.blur, 0);
    tester
        .widget<SwitchListTile>(
          find.byKey(const ValueKey('player-visualization-blur-enabled')),
        )
        .onChanged!(true);
    await tester.pumpAndSettle();
    expect(settings.value.blurEnabled, isTrue);
    expect(settings.value.blur, 8);
    expect(
      tester
          .widget<Slider>(
            find.byKey(const ValueKey('player-visualization-blur')),
          )
          .value,
      8,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets('blur toggle preserves its chosen strength', (tester) async {
    final settings = PlayerVisualizationSettings();
    await settings.update(
      const PlayerVisualizationOptions(blurEnabled: true, blur: 18),
    );
    await mount(tester, settings);
    await tester.pumpAndSettle();
    final toggle = find.byKey(
      const ValueKey('player-visualization-blur-enabled'),
    );
    tester.widget<SwitchListTile>(toggle).onChanged!(false);
    await tester.pumpAndSettle();
    expect(settings.value.blurEnabled, isFalse);
    expect(settings.value.blur, 18);
    expect(
      find.byKey(const ValueKey('player-visualization-blur')),
      findsNothing,
    );
    tester.widget<SwitchListTile>(toggle).onChanged!(true);
    await tester.pumpAndSettle();
    expect(settings.value.blurEnabled, isTrue);
    expect(
      tester
          .widget<Slider>(
            find.byKey(const ValueKey('player-visualization-blur')),
          )
          .value,
      18,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });

  testWidgets(
    'permission is requested only on user selection and denial preserves wave',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
      var requests = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'requestPermissions') {
              requests++;
              return {for (final id in call.arguments as List) id: 0};
            }
            return 0;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final settings = PlayerVisualizationSettings();
      await mount(tester, settings);
      await tester.pumpAndSettle();
      expect(requests, 0);
      await tester.tap(
        find.byKey(const ValueKey('player-visualization-segmented')),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(settings.value.style, PlayerVisualizationStyle.wave);
      expect(find.text('当前未允许音频可视化，请在系统设置中允许麦克风权限'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      settings.dispose();
    },
  );

  testWidgets('save failure keeps selection and retry applies', (tester) async {
    final settings = _FailingSettings();
    await mount(tester, settings);
    await tester.pumpAndSettle();
    final off = find.byKey(const ValueKey('player-visualization-off'));
    await tester.tap(off);
    await tester.pumpAndSettle();
    expect(settings.value.style, PlayerVisualizationStyle.wave);
    expect(find.text('音乐可视化保存失败，请重试'), findsOneWidget);
    settings.fail = false;
    await tester.tap(off);
    await tester.pumpAndSettle();
    expect(settings.value.style, PlayerVisualizationStyle.off);
    expect(find.text('音乐可视化保存失败，请重试'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    settings.dispose();
  });
}
