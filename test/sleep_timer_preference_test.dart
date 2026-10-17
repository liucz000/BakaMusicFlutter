import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/sleep_timer_page.dart';
import 'package:baka_music/features/settings/sleep_timer_preference.dart';
import 'package:baka_music/services/sleep_timer_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font = String.fromEnvironment('player.qaFont');
    const icons = String.fromEnvironment('player.qaIcons');
    for (final entry in {
      'sans-serif': font,
      'Roboto': font,
      'Segoe UI': font,
      'MaterialIcons': icons,
    }.entries) {
      if (entry.value.isNotEmpty) {
        await (FontLoader(entry.key)..addFont(
              File(entry.value).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      }
    }
  });
  Future<void> capture(WidgetTester tester, String name) async {
    const directory = String.fromEnvironment('player.qaDirectory');
    if (directory.isEmpty) return;
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('sleep-timer-preview')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$directory/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(390, 844),
      const Size(844, 390),
      const Size(320, 568),
    ]) {
      testWidgets(
        'sleep timer presets, validation and cancellation at $size $brightness',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          final commands = <int>[];
          var remaining = -1;
          final timer = SleepTimerService(
            command: (value) {
              if (value != 0) commands.add(value);
              if (value > 0) remaining = value * 60000;
              if (value == -1) remaining = -1;
              return remaining;
            },
          )..onElapsed = () async {};
          addTearDown(timer.dispose);
          await tester.pumpWidget(
            MiuixThemeController(
              colorSchemeMode: brightness == Brightness.dark
                  ? MiuixColorSchemeMode.dark
                  : MiuixColorSchemeMode.light,
              child: MaterialApp(
                theme: ThemeData(
                  brightness: brightness,
                  pageTransitionsTheme: appPageTransitionsTheme,
                ),
                builder: (context, child) => RepaintBoundary(
                  key: const ValueKey('sleep-timer-preview'),
                  child: MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: TextScaler.linear(size.width == 320 ? 2 : 1),
                    ),
                    child: child!,
                  ),
                ),
                home: Scaffold(body: SleepTimerSettingsSection(service: timer)),
              ),
            ),
          );
          expect(find.text('定时停止'), findsOneWidget);
          expect(commands, isEmpty);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          expect(
            ModalRoute.of(tester.element(find.byType(SleepTimerPage))),
            isA<AdaptivePageRoute<void>>(),
          );
          await capture(tester, '${brightness.name}-${size.width.toInt()}');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(commands, isEmpty);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          Future<void> reveal(Finder target) async {
            await tester.scrollUntilVisible(
              target,
              100,
              scrollable: find
                  .descendant(
                    of: find.byType(SleepTimerPage),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            await tester.pumpAndSettle();
          }

          await reveal(find.text('15 分钟'));
          await tester.tap(find.text('15 分钟'));
          await tester.pumpAndSettle();
          expect(commands, isEmpty);
          await reveal(find.text('开始计时'));
          await tester.tap(find.text('开始计时'));
          await tester.pumpAndSettle();
          expect(commands, [15]);
          expect(find.byType(SleepTimerPage), findsOneWidget);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.textContaining('后停止播放'), findsOneWidget);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          await reveal(find.text('自定义'));
          await tester.tap(find.text('自定义'));
          await tester.pumpAndSettle();
          await reveal(find.byType(TextField));
          await tester.enterText(find.byType(TextField), '0');
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await tester.pumpAndSettle();
          await reveal(find.text('重新计时'));
          await tester.tap(find.text('重新计时'));
          await tester.pumpAndSettle();
          expect(find.text('请输入 1–180 分钟'), findsOneWidget);
          expect(commands, [15]);
          await tester.enterText(find.byType(TextField), '181');
          await reveal(find.text('重新计时'));
          await tester.tap(find.text('重新计时'));
          await tester.pumpAndSettle();
          expect(find.text('请输入 1–180 分钟'), findsOneWidget);
          expect(commands, [15]);
          await tester.enterText(find.byType(TextField), '75');
          await reveal(find.text('重新计时'));
          await tester.tap(find.text('重新计时'));
          await tester.pumpAndSettle();
          expect(commands, [15, 75]);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await reveal(find.text('取消定时停止'));
          await tester.tap(find.text('取消定时停止'));
          await tester.pumpAndSettle();
          expect(commands, [15, 75, -1]);
          expect(timer.remaining, isNull);
          expect(find.byType(SleepTimerPage), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
