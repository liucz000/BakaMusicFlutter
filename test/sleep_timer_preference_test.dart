import 'package:baka_music/features/settings/sleep_timer_preference.dart';
import 'package:baka_music/services/sleep_timer_service.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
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
            MiuixSystemTheme(
              child: MaterialApp(
                theme: ThemeData(brightness: brightness),
                home: Scaffold(
                  body: BakaCard(child: SleepTimerPreference(service: timer)),
                ),
              ),
            ),
          );
          expect(find.text('定时停止'), findsOneWidget);
          expect(commands, isEmpty);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(commands, isEmpty);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('15 分钟'));
          await tester.pumpAndSettle();
          expect(commands, [15]);
          expect(find.textContaining('后停止播放'), findsOneWidget);
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byType(TextField));
          await tester.enterText(find.byType(TextField), '0');
          tester.view.viewInsets = const FakeViewPadding(bottom: 180);
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('重新计时'));
          await tester.tap(find.text('重新计时'));
          await tester.pumpAndSettle();
          expect(find.text('请输入 1–180 分钟'), findsOneWidget);
          expect(commands, [15]);
          await tester.enterText(find.byType(TextField), '75');
          await tester.ensureVisible(find.text('重新计时'));
          await tester.tap(find.text('重新计时'));
          await tester.pumpAndSettle();
          expect(commands, [15, 75]);
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await tester.tap(find.text('定时停止'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('取消定时停止'));
          await tester.tap(find.text('取消定时停止'));
          await tester.pumpAndSettle();
          expect(commands, [15, 75, -1]);
          expect(timer.remaining, isNull);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
