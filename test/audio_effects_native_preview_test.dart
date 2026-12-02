import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/audio_effects/audio_effects_sheet.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/audio_effects_settings.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('native reference preset produces an editable response preview', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late AudioEffectsSettings settings;
    late Directory directory;
    await tester.runAsync(() async {
      for (final entry in {
        'Roboto': 'C:/Windows/Fonts/msyh.ttc',
        'sans-serif': 'C:/Windows/Fonts/msyh.ttc',
        'MaterialIcons': 'D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      }.entries) {
        if (File(entry.value).existsSync()) {
          await (FontLoader(entry.key)..addFont(
                File(entry.value).readAsBytes().then(ByteData.sublistView),
              ))
              .load();
        }
      }
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      directory = await Directory.systemTemp.createTemp(
        'baka-effects-preview-',
      );
      settings = AudioEffectsSettings(
        command: (request) async => Map<String, dynamic>.from(
          await bridge.callEntry('', '__audioEffects', [request]) as Map,
        ),
      );
      await settings.open(directory.path);
      await settings.selectPreset('builtin.clear_vocals');
    });
    final preview = GlobalKey();
    await tester.pumpWidget(
      MiuixTheme(
        data: MiuixThemeData.dark(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(brightness: Brightness.dark),
          home: RepaintBoundary(
            key: preview,
            child: Scaffold(
              body: AudioEffectsSheet(
                settings: settings,
                effectsSupported: true,
                speedStream: const Stream.empty(),
                initialSpeed: 1,
                setSpeed: (_) async {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    Future<void> capture(String name) => tester.runAsync(() async {
      final boundary =
          preview.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final output = Directory(
        'artifacts/logs/redesign-audio-effects/previews',
      );
      await output.create(recursive: true);
      await File('${output.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await capture('dark-390-native-main');
    await tester.tap(find.text('参数均衡器'));
    await tester.pumpAndSettle();
    await capture('dark-390-native-clear-vocals-editor');
    await tester.tap(find.text('均衡器预设'));
    await tester.runAsync(
      () async => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    await capture('dark-390-native-presets');
    expect(find.text('Clear Vocals'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await directory.delete(recursive: true);
      settings.preferences.dispose();
      settings.available.dispose();
      settings.restoreError.dispose();
    });
  });
}
