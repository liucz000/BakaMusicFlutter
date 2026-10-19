import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/features/settings/log_page.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    for (final size in [
      const Size(390, 844),
      const Size(844, 390),
      const Size(320, 740),
      const Size(740, 320),
    ]) {
      testWidgets('logs filter, pause and confirm clear at $size dark=$dark', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Map<String, dynamic>? clipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard = Map<String, dynamic>.from(call.arguments as Map);
            }
            if (call.method == 'Clipboard.getData') return clipboard;
            if (call.method == 'Clipboard.hasStrings') {
              return {'value': clipboard != null};
            }
            return null;
          },
        );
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
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(
                    size.shortestSide == 320 ? 1.6 : 1,
                  ),
                ),
                child: child!,
              ),
              home: LogPage(service: log),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final exportButton = tester.getRect(find.byTooltip('导出日志'));
        final clearButton = tester.getRect(find.byTooltip('清空记录'));
        expect(exportButton.size, clearButton.size);
        expect(exportButton.center.dy, clearButton.center.dy);
        await tester.tap(find.text('异常记录'));
        await tester.pumpAndSettle();
        expect(requests.last['crashes'], isTrue);
        expect(requests.last['category'], '');
        await tester.tap(find.text('运行日志'));
        await tester.pumpAndSettle();
        expect(requests.last['crashes'], isFalse);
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
        await tester.scrollUntilVisible(
          find.text('source unavailable'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(find.text('source unavailable')),
          alignment: .5,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('source unavailable'));
        await tester.pumpAndSettle();
        expect(find.text('日志详情'), findsOneWidget);
        expect(find.text('消息'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        expect(requests.length, before);
        // System back dismisses only the sheet; the underlying log page stays.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('日志详情'), findsNothing);
        expect(find.byType(LogPage), findsOneWidget);
        await tester.tap(find.text('source unavailable'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('复制'));
        await tester.pumpAndSettle();
        final copied = await Clipboard.getData('text/plain');
        expect(copied?.text, contains('source unavailable\nstack'));
        expect(find.text('日志详情'), findsNothing);
        await tester.tap(find.byTooltip('清空记录'));
        await tester.pumpAndSettle();
        expect(requests.any((r) => r['op'] == 'clear'), false);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(requests.any((r) => r['op'] == 'clear'), false);
        await tester.tap(find.byTooltip('清空记录'));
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
