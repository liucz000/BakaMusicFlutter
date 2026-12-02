import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/audio_effects/audio_effects_sheet.dart';
import 'package:baka_music/services/audio_effects_settings.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> defaults() {
  final preset =
      (jsonDecode(
            File('rust/crates/baka-ffi/src/audio_effects/assets/builtin.json')
                .readAsStringSync(),
          ) as List).first
          as Map;
  return {
    'equalizerEnabled': false,
    'preampDb': preset['preampDb'],
    'postampDb': preset['postampDb'],
    'presetName': preset['name'],
    'bands': preset['bands'],
  };
}

void main() {
  setUpAll(() async {
    for (final entry in {
      'sans-serif': 'C:/Windows/Fonts/msyh.ttc',
      'Roboto': 'C:/Windows/Fonts/msyh.ttc',
      'Segoe UI': 'C:/Windows/Fonts/msyh.ttc',
      'MaterialIcons': 'D:/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    }.entries) {
      if (!File(entry.value).existsSync()) continue;
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  testWidgets('preset search, import/export and back remain inside the sheet', (
    tester,
  ) async {
    var prefs = defaults();
    final operations = <String>[];
    var picked = false;
    String? exported;
    final settings = AudioEffectsSettings(
      command: (request) async {
        operations.add('${request['op']}');
        if (request['op'] == 'selectPreset') {
          prefs = {
            ...prefs,
            'presetName': 'Reference',
            'equalizerEnabled': true,
          };
        }
        if (request['op'] == 'import') {
          prefs = {...prefs, 'presetName': request['name']};
        }
        return {
          'preferences': prefs,
          'points': [
            [20, 0],
            [20000, 0],
          ],
          'presets': [
            {
              'id': 'test',
              'name': 'Reference',
              'category': 'builtin',
              'preampDb': 0,
              'bands': prefs['bands'],
            },
          ],
          'text': '{"preset":true}',
        };
      },
    );
    await settings.open('test');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('open'),
              onPressed: () => showAudioEffectsSheet(
                context,
                settings: settings,
                effectsSupported: true,
                speedStream: const Stream.empty(),
                initialSpeed: 1,
                setSpeed: (_) async {},
                importFile: () async {
                  picked = true;
                  return (name: 'Imported', text: 'Filter 1');
                },
                exportFile: (name, text, mime) async {
                  exported = text;
                  return name;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('参数均衡器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('均衡器预设'));
    await tester.pumpAndSettle();
    expect(find.text('Reference'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    expect(find.text('Reference'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(find.text('Reference'));
    await tester.pumpAndSettle();
    expect(settings.preferences.value['presetName'], 'Reference');
    expect(operations, contains('selectPreset'));
    await tester.tap(find.text('均衡器预设'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('导出 JSON'));
    await tester.tap(find.text('导出 JSON'));
    await tester.pumpAndSettle();
    expect(exported, '{"preset":true}');
    prefs = {...prefs, 'postampDb': 1};
    settings.preferences.value = prefs;
    await tester.pumpAndSettle();
    final exports = operations.where((op) => op == 'export').length;
    await tester.ensureVisible(find.text('导出 AutoEQ.txt'));
    await tester.tap(find.text('导出 AutoEQ.txt'));
    await tester.pumpAndSettle();
    expect(operations.where((op) => op == 'export').length, exports);
    expect(find.text('AutoEQ 文本无法保存后级增益，请导出 JSON'), findsOneWidget);
    await tester.ensureVisible(find.text('导入预设'));
    await tester.tap(find.text('导入预设'));
    await tester.pumpAndSettle();
    expect(picked, true);
    expect(settings.preferences.value['presetName'], 'Imported');
    await tester.tap(find.text('均衡器预设'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('参数均衡器'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('音频效果'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AudioEffectsSheet), findsNothing);
  });

  for (final reduceMotion in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'directional pages and hall disclosure $brightness reduced=$reduceMotion',
        (tester) async {
          final settings = AudioEffectsSettings(
            command: (_) async => {
              'preferences': defaults(),
              'points': <List<double>>[],
              'presets': <Map<String, dynamic>>[],
            },
          );
          await settings.open('test');
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(800, 600),
                  disableAnimations: reduceMotion,
                ),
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
          );
          await tester.pumpAndSettle();
          final main = find.byKey(const ValueKey('main'));
          final editor = find.byKey(const ValueKey('editor'));
          final presets = find.byKey(const ValueKey('presets'));
          final left = tester.getTopLeft(main).dx;
          await tester.tap(find.text('参数均衡器'));
          await tester.pump();
          if (!reduceMotion) {
            final start = tester.getTopLeft(editor).dx;
            expect(start, greaterThan(left));
            await tester.pump(const Duration(milliseconds: 90));
            expect(tester.getTopLeft(editor).dx, inExclusiveRange(left, start));
            // Returning while the entry is moving must preserve the sheet.
            await tester.tap(find.byTooltip('返回'));
            await tester.pump();
            await tester.pumpAndSettle();
            expect(main, findsOneWidget);
            expect(editor, findsNothing);
            await tester.tap(find.text('参数均衡器'));
          }
          await tester.pumpAndSettle();
          await tester.tap(find.text('均衡器预设').last);
          await tester.pump();
          if (!reduceMotion) {
            await tester.pump(const Duration(milliseconds: 90));
            expect(tester.getTopLeft(presets).dx, greaterThan(left));
          }
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('返回'));
          await tester.pump();
          if (!reduceMotion) {
            expect(tester.getTopLeft(editor).dx, lessThan(left));
            await tester.pump(const Duration(milliseconds: 90));
            expect(tester.getTopLeft(editor).dx, lessThan(left));
          }
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('返回'));
          await tester.pumpAndSettle();
          final hall = find.text('音乐厅空间');
          await tester.ensureVisible(hall);
          await tester.pumpAndSettle();
          final disclosure = find.byKey(const ValueKey('hall-disclosure'));
          final closed = tester.getSize(disclosure).height;
          await tester.tap(hall);
          await tester.pump();
          double? middle;
          if (!reduceMotion) {
            await tester.pump(const Duration(milliseconds: 90));
            middle = tester.getSize(disclosure).height;
            expect(middle, greaterThan(closed));
          }
          await tester.pumpAndSettle();
          final opened = tester.getSize(disclosure).height;
          expect(opened, greaterThan(middle ?? closed));
          await tester.tap(hall);
          await tester.pump();
          if (!reduceMotion) {
            await tester.pump(const Duration(milliseconds: 90));
            expect(
              tester.getSize(disclosure).height,
              inExclusiveRange(closed, opened),
            );
          }
          await tester.pumpAndSettle();
          expect(tester.getSize(disclosure).height, closed);
          expect(settings.preferences.value['hallEnabled'], isNot(true));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('failed speed operation clears busy and exposes retry feedback', (
    tester,
  ) async {
    final settings = AudioEffectsSettings(command: (_) async => {});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioEffectsSheet(
            settings: settings,
            effectsSupported: false,
            speedStream: const Stream.empty(),
            initialSpeed: .5,
            setSpeed: (_) async => throw StateError('player'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('0.5×'));
    await tester.pumpAndSettle();
    expect(find.text('音效操作未完成，请重试'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('sheet scrolls at $brightness $size scale $scale', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final settings = AudioEffectsSettings(
            command: (request) async => {
              'preferences': defaults(),
              'points': [
                [20, 0],
                [20000, 0],
              ],
            },
          );
          await settings.open('test');
          final preview = GlobalKey();
          await tester.pumpWidget(
            MiuixTheme(
              data: brightness == Brightness.dark
                  ? MiuixThemeData.dark()
                  : MiuixThemeData.light(),
              child: RepaintBoundary(
                key: preview,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: ThemeData(brightness: brightness),
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: TextScaler.linear(scale),
                    ),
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
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await _capture(
            tester,
            preview,
            '${brightness.name}-${size.width.toInt()}-${scale.toInt()}x-main',
          );
          await tester.tap(find.text('参数均衡器').first);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await _capture(
            tester,
            preview,
            '${brightness.name}-${size.width.toInt()}-${scale.toInt()}x-editor',
          );
          await tester.drag(
            find.byType(SingleChildScrollView).first,
            const Offset(0, -700),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
  testWidgets('speed forwards real callback and busy blocks duplicate writes', (
    tester,
  ) async {
    final gate = Completer<void>();
    final speeds = <double>[];
    final settings = AudioEffectsSettings(
      command: (_) async => {'preferences': defaults()},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AudioEffectsSheet(
            settings: settings,
            effectsSupported: false,
            speedStream: const Stream.empty(),
            initialSpeed: .5,
            setSpeed: (v) async {
              speeds.add(v);
              await gate.future;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('0.5×'));
    await tester.pump();
    expect(speeds, [.5]);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('0.75×'), warnIfMissed: false);
    expect(speeds, [.5]);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory(
      'artifacts/logs/redesign-audio-effects/previews',
    );
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
