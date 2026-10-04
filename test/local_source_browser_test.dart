import 'dart:async';

import 'package:baka_music/l10n/strings.dart';

import 'package:baka_music/features/local_music/local_source_browser.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

LocalSource source(int n) => LocalSource.fromJson({
  'id': '$n',
  'label': 'Directory $n',
  'kind': 'directory',
  'grantRef': 'private/path/$n',
  'generation': '1',
  'availability': n == 0
      ? 'offline'
      : n == 1
      ? 'permissionRequired'
      : 'available',
});

class Library extends Fake implements LocalLibraryService {
  final cursors = <String?>[];
  bool failing = false;
  Completer<List<LocalSource>>? pending;
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async {
    expect(limit, 50);
    cursors.add(afterId);
    if (pending != null) return pending!.future;
    if (failing) throw StateError('private/path');
    return afterId == null ? List.generate(50, source) : [source(50)];
  }
}

Widget host(
  Library library,
  Future<void> Function(String) select, {
  int revision = 0,
  String? selectedId,
  double scale = 1,
  Brightness brightness = Brightness.light,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(brightness: brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: LocalSourceBrowser(
          library: library,
          onSelect: select,
          revision: revision,
          selectedId: selectedId,
        ),
      ),
    ),
  ),
);
Future<void> tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['en', 'zh-Hant']) {
    testWidgets('source status and picker actions translate in $language', (
      tester,
    ) async {
      activeLanguage = language;
      addTearDown(() => activeLanguage = 'zh-Hans');
      final english = language == 'en';
      expect(localSourceStatus(source(0)), english ? 'Source offline' : '來源離線');
      expect(
        localSourceStatus(source(1)),
        english ? 'Folder access required' : '需要目錄存取權限',
      );
      expect(localSourceStatus(source(2)), english ? 'Available' : '可用');
      final selected = <String>[];
      await tester.pumpWidget(
        host(Library(), (id) async => selected.add(id), selectedId: '1'),
      );
      await tap(tester, english ? 'Switch music location' : '切換音樂來源');
      expect(find.text('Directory 1'), findsOneWidget);
      expect(find.text(english ? 'Hide sources' : '收起來源'), findsOneWidget);
      await tap(tester, 'Directory 2');
      expect(selected, ['2']);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 844), const Size(844, 390)]) {
      testWidgets(
        'source rows remain selectable at large text $brightness/$size',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          addTearDown(tester.view.reset);
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          final selected = <String>[];
          await tester.pumpWidget(
            host(
              Library(),
              (id) async => selected.add(id),
              selectedId: '0',
              scale: 2,
              brightness: brightness,
            ),
          );
          await tap(tester, '切换音乐来源');
          await tap(tester, 'Directory 1');
          expect(selected, ['1']);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'whole source rows select by identity and mark the current unavailable location',
    (tester) async {
      final library = Library();
      final selected = <String>[];
      await tester.pumpWidget(
        host(library, (id) async => selected.add(id), selectedId: '0'),
      );
      await tap(tester, '切换音乐来源');
      expect(find.text('当前来源 · 来源离线'), findsOneWidget);
      await tap(tester, 'Directory 0');
      expect(selected, isEmpty);
      await tap(tester, 'Directory 1');
      expect(selected, ['1']);
      expect(find.textContaining('private/path'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('revision refresh keeps cursor and ignores superseded results', (
    tester,
  ) async {
    final library = Library();
    await tester.pumpWidget(host(library, (_) async {}));
    await tap(tester, '切换音乐来源');
    await tap(tester, '下一页来源');
    final stale = Completer<List<LocalSource>>();
    library.pending = stale;
    await tester.pumpWidget(host(library, (_) async {}, revision: 1));
    await tester.pump();
    final fresh = Completer<List<LocalSource>>();
    library.pending = fresh;
    await tester.pumpWidget(host(library, (_) async {}, revision: 2));
    fresh.complete([source(0)]);
    await tester.pumpAndSettle();
    expect(find.text('来源离线'), findsOneWidget);
    stale.complete([source(999)]);
    await tester.pumpAndSettle();
    expect(find.text('Directory 999'), findsNothing);
    expect(find.text('来源离线'), findsOneWidget);
    expect(library.cursors, [null, '49', '49', '49']);
    await tap(tester, '收起来源');
    await tester.pumpWidget(host(library, (_) async {}, revision: 3));
    await tester.pumpAndSettle();
    expect(library.cursors, hasLength(4));
  });

  testWidgets(
    'lazy bounded source pages allow offline selection and retry same cursor',
    (tester) async {
      final library = Library();
      final selected = <String>[];
      await tester.pumpWidget(
        host(library, (id) async {
          selected.add(id);
        }),
      );
      expect(library.cursors, isEmpty);
      await tap(tester, '切换音乐来源');
      expect(find.text('来源离线'), findsOneWidget);
      expect(find.text('需要目录访问权限'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      await tap(tester, 'Directory 0');
      expect(selected, ['0']);
      library.failing = true;
      await tap(tester, '下一页来源');
      expect(find.text('来源读取失败，请重试。'), findsOneWidget);
      library.failing = false;
      await tap(tester, '刷新来源');
      expect(find.text('Directory 50'), findsOneWidget);
      expect(library.cursors, [null, '49', '49']);
      await tap(tester, '上一页来源');
      expect(find.text('Directory 0'), findsOneWidget);
      expect(selected, ['0']);
    },
  );
  testWidgets('old owner completion cannot replace new source browser', (
    tester,
  ) async {
    final old = Library()..pending = Completer<List<LocalSource>>();
    await tester.pumpWidget(host(old, (_) async {}));
    await tap(tester, '切换音乐来源');
    final next = Library();
    await tester.pumpWidget(host(next, (_) async {}));
    old.pending!.complete([source(999)]);
    await tester.pumpAndSettle();
    expect(find.text('Directory 999'), findsNothing);
    expect(find.text('切换音乐来源'), findsOneWidget);
    await tap(tester, '切换音乐来源');
    expect(find.text('Directory 0'), findsOneWidget);
  });
}
