import 'dart:async';

import 'package:baka_music/features/local_music/local_source_management_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

LocalSource source(String id, {String availability = 'available'}) =>
    LocalSource.fromJson({
      'id': id,
      'label': '音乐 $id',
      'kind': 'directory',
      'grantRef': 'private/path/$id',
      'generation': '1',
      'availability': availability,
    });

class Library extends Fake implements LocalLibraryService {
  final entries = [source('A'), source('B', availability: 'offline')];
  int missing = 2;
  Completer<int>? pending;
  Completer<List<LocalSource>>? pendingSources;
  bool failSources = false;

  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async {
    if (pendingSources != null) return pendingSources!.future;
    if (failSources) throw StateError('private/path');
    return List.of(entries);
  }

  @override
  Future<int> missingCount(String source) =>
      pending?.future ?? Future.value(missing);
}

class Session extends ChangeNotifier implements LocalMusicSession {
  @override
  final Library library = Library();
  @override
  LocalSource? get selected => library.entries.firstOrNull;
  @override
  int revision = 0;
  @override
  bool get busy => false;
  final operations = <(String, bool)>[];
  bool failing = false;
  @override
  Future<int> manageSource(String id, {required bool remove}) async {
    if (failing) throw StateError('private/path');
    operations.add((id, remove));
    if (remove) library.entries.removeWhere((item) => item.id == id);
    revision++;
    notifyListeners();
    return 2;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget host(
  Session session, {
  Brightness brightness = Brightness.light,
  double scale = 1,
  Future<void> Function()? onChooseDirectory,
  Future<void> Function(String)? onSelect,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(brightness: brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: LocalSourceManagementPage(
      session: session,
      onChooseDirectory: onChooseDirectory ?? () async {},
      onSelect: onSelect ?? (_) async {},
    ),
  ),
);

Future<void> menu(WidgetTester tester, String label, {String id = 'A'}) async {
  final target = find.byTooltip('管理 音乐 $id');
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('empty folders guide adding and lock repeated picker requests', (
    tester,
  ) async {
    final session = Session()..library.entries.clear();
    addTearDown(session.dispose);
    final pending = Completer<void>();
    var requests = 0;
    await tester.pumpWidget(
      host(
        session,
        onChooseDirectory: () {
          requests++;
          return pending.future;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有添加目录'), findsOneWidget);
    expect(find.text('添加一个音乐目录，就能在这里浏览和播放。'), findsOneWidget);
    await tester.tap(find.text('添加音乐目录'));
    await tester.pump();
    await tester.tap(find.text('添加音乐目录'));
    await tester.pump();
    expect(requests, 1);
    expect(find.text('正在处理…'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('正在处理…'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'folder loading and error retry keep private diagnostics hidden',
    (tester) async {
      final session = Session();
      addTearDown(session.dispose);
      final pending = Completer<List<LocalSource>>();
      session.library.pendingSources = pending;
      await tester.pumpWidget(host(session));
      await tester.pump();
      expect(find.text('正在读取来源…'), findsOneWidget);
      pending.completeError(StateError('private/path'));
      await tester.pumpAndSettle();
      expect(find.text('来源读取失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      session.library.pendingSources = null;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('音乐 A'), findsOneWidget);
      expect(find.text('来源读取失败，请重试。'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    testWidgets('directory cards select by identity in $language', (
      tester,
    ) async {
      activeLanguage = language;
      addTearDown(() => activeLanguage = 'zh-Hans');
      final session = Session();
      addTearDown(session.dispose);
      final selections = <String>[];
      await tester.pumpWidget(
        host(session, onSelect: (id) async => selections.add(id)),
      );
      await tester.pumpAndSettle();
      expect(find.text(tr('已添加的目录')), findsOneWidget);
      expect(find.text(tr('当前来源')), findsOneWidget);
      await tester.tap(find.text('音乐 A'));
      await tester.tap(find.text('音乐 B'));
      await tester.pumpAndSettle();
      expect(selections, ['B']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'removal requires confirmation, leaves originals and refreshes rows',
    (tester) async {
      final session = Session();
      addTearDown(session.dispose);
      await tester.pumpWidget(host(session));
      await tester.pumpAndSettle();
      await menu(tester, '移除目录');
      expect(find.textContaining('不会删除原文件'), findsWidgets);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(session.operations, isEmpty);
      expect(find.text('音乐 A'), findsOneWidget);
      await menu(tester, '移除目录');
      await tester.tap(find.widgetWithText(TextButton, '移除目录'));
      await tester.pumpAndSettle();
      expect(session.operations, [('A', true)]);
      expect(find.text('音乐 A'), findsNothing);
      expect(find.text('音乐 B'), findsOneWidget);
      expect(find.text('已移除目录，原文件未被删除。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cleanup previews a count and never runs without confirmation', (
    tester,
  ) async {
    final session = Session();
    addTearDown(session.dispose);
    await tester.pumpWidget(host(session));
    await tester.pumpAndSettle();
    await menu(tester, '清理缺失歌曲');
    expect(find.textContaining('2 首已确认缺失'), findsOneWidget);
    await tester.tap(find.text('确认清理'));
    await tester.pumpAndSettle();
    expect(session.operations, [('A', false)]);
    expect(find.text('音乐 A'), findsOneWidget);
    expect(find.text('已清理 2 首缺失歌曲，原文件未被删除。'), findsOneWidget);
  });

  testWidgets('zero missing records gives a useful next action', (
    tester,
  ) async {
    final session = Session()..library.missing = 0;
    addTearDown(session.dispose);
    await tester.pumpWidget(host(session));
    await tester.pumpAndSettle();
    await menu(tester, '清理缺失歌曲');
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('请先重新扫描目录'), findsOneWidget);
    expect(session.operations, isEmpty);
  });

  testWidgets('failure retains source and hides private diagnostics', (
    tester,
  ) async {
    final session = Session()..failing = true;
    addTearDown(session.dispose);
    await tester.pumpWidget(host(session));
    await tester.pumpAndSettle();
    await menu(tester, '移除目录', id: 'B');
    await tester.tap(find.widgetWithText(TextButton, '移除目录'));
    await tester.pumpAndSettle();
    expect(find.text('音乐 B'), findsOneWidget);
    expect(find.textContaining('操作未完成'), findsOneWidget);
    expect(find.textContaining('private/path'), findsNothing);
  });

  testWidgets('late missing count cannot open a dialog after leaving', (
    tester,
  ) async {
    final session = Session();
    final pending = Completer<int>();
    session.library.pending = pending;
    addTearDown(session.dispose);
    await tester.pumpWidget(host(session));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理 音乐 A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清理缺失歌曲'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    pending.complete(2);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(session.operations, isEmpty);
  });

  for (final brightness in Brightness.values) {
    for (final size in [const Size(320, 844), const Size(844, 390)]) {
      testWidgets('directory actions fit large text $brightness/$size', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final session = Session();
        addTearDown(session.dispose);
        await tester.pumpWidget(
          host(session, brightness: brightness, scale: 2),
        );
        await tester.pumpAndSettle();
        await menu(tester, '移除目录');
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
