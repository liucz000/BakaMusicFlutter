import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/features/settings/log_page.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('logs filter, pause and confirm clear at $size dark=$dark', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final requests = <Map<String, Object?>>[];
        final log = AppLog(
          command: (r) async {
            requests.add(r);
            return {
              'persistent': true,
              'total': 1,
              'matched': 1,
              'entries': [
                {
                  'id': 1,
                  'time': 1000,
                  'level': 'WARN',
                  'category': 'playback',
                  'tag': 'Player',
                  'message': 'source unavailable',
                  'detail': 'stack',
                },
              ],
            };
          },
        );
        await tester.pumpWidget(
          MiuixTheme(
            data: dark ? MiuixThemeData.dark() : MiuixThemeData.light(),
            child: MaterialApp(
              theme: ThemeData(pageTransitionsTheme: appPageTransitionsTheme),
              home: LogPage(service: log),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(TextField), 'needle');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(requests.last['query'], 'needle');
        await tester.ensureVisible(find.text('实时刷新'));
        await tester.tap(find.text('实时刷新'));
        await tester.pumpAndSettle();
        final before = requests.length;
        await tester.pump(const Duration(seconds: 2));
        expect(requests.length, before);
        await tester.ensureVisible(find.text('清空记录'));
        await tester.tap(find.text('清空记录'));
        await tester.pumpAndSettle();
        expect(requests.any((r) => r['op'] == 'clear'), false);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(requests.any((r) => r['op'] == 'clear'), false);
        await tester.tap(find.text('清空记录'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('清空').last);
        await tester.pumpAndSettle();
        expect(requests.any((r) => r['op'] == 'clear'), true);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await log.dispose();
      });
    }
  }
}
