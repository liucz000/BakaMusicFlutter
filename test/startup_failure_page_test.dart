import 'dart:async';

import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/ui/startup_failure.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const failure = "type 'Null' is not a subtype of type 'String' in type cast";
final stack = StackTrace.fromString('#0 restore (preferences.dart:42:7)');

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    binding.platformDispatcher.localesTestValue = [
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    ];
  });
  tearDown(binding.platformDispatcher.clearLocalesTestValue);

  Future<void> show(
    WidgetTester tester, {
    AppLog? log,
    StartupReportSaver? save,
  }) => tester.pumpWidget(
    BootstrapErrorApp(
      error: failure,
      stack: stack,
      service:
          log ?? AppLog(command: (_) async => {'text': 'saved runtime logs'}),
      saveReport: save ?? (_, _) async => 'startup.txt',
    ),
  );

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('copy includes full stack, environment and stable failure time', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final log = AppLog(command: (_) async => {})
      ..environment = 'BakaMusic 0.5.5+5005\nAndroid';
    await show(tester, log: log);
    await tap(tester, '复制错误详情');
    expect(copied, contains(failure));
    expect(copied, contains('$stack'));
    expect(copied, contains('0.5.5+5005'));
    expect(copied, contains('发生时间'));
    expect(find.text('错误详情已复制'), findsOneWidget);
    await tap(tester, '查看错误详情');
    expect(
      tester
          .widget<SelectableText>(
            find.byKey(const PageStorageKey('startup-error-details')),
          )
          .data,
      copied,
    );
  });

  testWidgets(
    'export flushes pending startup failure and combines logs with current error',
    (tester) async {
      final operations = <String>[];
      String? exported;
      final log = AppLog(
        command: (request) async {
          operations.add(request['op'] as String);
          return {'text': 'previous logs'};
        },
      );
      log.record('startup catch', level: 'ERROR', stack: stack);
      await show(
        tester,
        log: log,
        save: (name, text) async {
          expect(name, startsWith('BakaMusic-startup-'));
          expect(name, endsWith('.txt'));
          exported = text;
          return 'Downloads/report.txt';
        },
      );
      await tap(tester, '导出日志');
      expect(operations, ['append', 'export']);
      expect(exported, contains('previous logs'));
      expect(exported, contains('$stack'));
      expect(find.textContaining('Downloads/report.txt'), findsOneWidget);
      await log.dispose();
    },
  );

  testWidgets('unavailable and malformed logs still export current error', (
    tester,
  ) async {
    for (final malformed in [false, true]) {
      String? exported;
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        log: AppLog(
          command: (_) async {
            if (malformed) return {'text': null};
            throw StateError('native library unavailable');
          },
        ),
        save: (_, text) async {
          exported = text;
          return 'error.txt';
        },
      );
      await tap(tester, '导出日志');
      expect(exported, contains(failure));
      expect(exported, contains('$stack'));
      expect(exported, contains('日志不可用，仅包含本次启动错误。'));
      expect(find.textContaining('日志暂不可用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('stalled diagnostics fall back after five seconds', (
    tester,
  ) async {
    final blocked = Completer<Map<String, dynamic>>();
    String? exported;
    await show(
      tester,
      log: AppLog(command: (_) => blocked.future),
      save: (_, text) async {
        exported = text;
        return 'error.txt';
      },
    );
    await tap(tester, '导出日志');
    expect(exported, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(exported, contains('$stack'));
    blocked.complete({'text': 'too late'});
    await tester.pumpAndSettle();
    expect(exported, isNot(contains('too late')));
  });

  testWidgets(
    'save cancellation and failure have distinct feedback and permit retry',
    (tester) async {
      var calls = 0;
      await show(
        tester,
        save: (_, _) async {
          if (calls++ == 0) return null;
          throw PlatformException(code: 'save_failed');
        },
      );
      await tap(tester, '导出日志');
      expect(find.text('已取消导出'), findsOneWidget);
      await tap(tester, '导出日志');
      expect(find.text('导出失败，请重试或复制错误详情'), findsOneWidget);
      expect(
        tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNotNull,
      );
    },
  );

  testWidgets(
    'duplicate export is suppressed and late completion after disposal is safe',
    (tester) async {
      final saved = Completer<String?>();
      var calls = 0;
      await show(
        tester,
        save: (_, _) {
          calls++;
          return saved.future;
        },
      );
      await tester.ensureVisible(find.text('导出日志'));
      final callback = tester
          .widget<OutlinedButton>(find.byType(OutlinedButton))
          .onPressed!;
      callback();
      callback();
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      saved.complete('saved.txt');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('clipboard failure reveals manually selectable details', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          throw PlatformException(code: 'clipboard_unavailable');
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester);
    await tap(tester, '复制错误详情');
    expect(find.text('复制失败，请长按详情手动复制'), findsOneWidget);
    expect(
      find.byKey(const PageStorageKey('startup-error-details')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'light/dark portrait/landscape and large text keep actions reachable',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
        tester.platformDispatcher.localesTestValue = [
          if (language == 'en')
            const Locale('en')
          else
            Locale.fromSubtags(
              languageCode: 'zh',
              scriptCode: language == 'zh-Hant' ? 'Hant' : 'Hans',
            ),
        ];
        for (final brightness in Brightness.values) {
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          for (final size in [const Size(320, 640), const Size(740, 360)]) {
            tester.view.physicalSize = size;
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            await tester.pumpWidget(const SizedBox());
            await show(tester);
            await tester.pumpAndSettle();
            expect(activeLanguage, language);
            expect(find.text(translate('复制错误详情', language)), findsOneWidget);
            expect(
              Theme.of(tester.element(find.byType(Scaffold))).brightness,
              brightness,
            );
            await tap(tester, tr('查看错误详情'));
            await tap(tester, tr('导出日志'));
            expect(find.textContaining('startup.txt'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        }
      }
    },
  );
}
