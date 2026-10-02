import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_music_view.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

class _Library extends Fake implements LocalLibraryService {
  int reads = 0;
  int globalReads = 0;
  @override
  Future<List<LocalMetadataEntry>> allFavoritesPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async {
    globalReads++;
    return [];
  }

  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => [await source('saved')];
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': 'Music',
    'kind': 'directory',
    'grantRef': 'fixture',
    'availability': 'available',
    'generation': '1',
  });
  @override
  Future<List<LocalMetadataEntry>> metadataPage(
    String source, {
    String? afterId,
    int limit = 100,
  }) async {
    reads++;
    return [];
  }
}

class _Importer extends ChangeNotifier implements LocalImportController {
  @override
  LocalImportPhase get phase => LocalImportPhase.complete;
  @override
  int get examined => 5;
  @override
  int get skipped => 1;
  @override
  int get imported => 4;
  @override
  bool get hasSession => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session extends ChangeNotifier implements LocalMusicSession {
  @override
  final _Library library = _Library();
  @override
  LocalSource? selected;
  @override
  int revision = 0;
  @override
  bool get busy => false;
  @override
  Object? get error => null;
  @override
  bool get showImportProgress => selected != null;
  @override
  final _Importer importer = _Importer();
  @override
  Future<void> selectSource(String id) async {
    selected = await library.source(id);
    update();
  }

  void update() {
    revision++;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _host(
  _Session session, {
  required Future<void> Function() choose,
  Future<void> Function()? source,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: LocalMusicView(
        session: session,
        onChooseDirectory: choose,
        onChooseSource: source ?? () async {},
        onPlay: (Track _) async {},
      ),
    ),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'library categories and source tools fit large type $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final session = _Session();
        session.selected = await session.library.source('saved');
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: Scaffold(
                body: LocalMusicView(
                  session: session,
                  onChooseDirectory: () async {},
                  onChooseSource: () async {},
                  onPlay: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('收藏'), findsOneWidget);
        expect(find.text('专辑'), findsOneWidget);
        expect(find.text('选择音乐目录'), findsNothing);
        await tester.ensureVisible(find.text('来源与导入'));
        await tester.tap(find.text('来源与导入'));
        await tester.pumpAndSettle();
        expect(find.text('选择音乐目录'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        session.dispose();
        session.importer.dispose();
      },
    );
  }

  testWidgets(
    'global favorites open without a selected source and return to source view',
    (tester) async {
      final session = _Session();
      await tester.pumpWidget(
        _host(
          session,
          choose: () async {
            fail('unexpected picker');
          },
        ),
      );
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(session.library.globalReads, 1);
      expect(find.text('本页没有收藏曲目'), findsOneWidget);
      await tester.tap(find.text('歌曲'));
      await tester.pumpAndSettle();
      expect(find.text('尚未选择本地来源'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'saved source browser selects without directory picker or rescan',
    (tester) async {
      final session = _Session();
      await tester.pumpWidget(
        _host(
          session,
          choose: () async {
            fail('unexpected picker');
          },
          source: () async {
            fail('unexpected rescan');
          },
        ),
      );
      await tester.tap(find.text('浏览来源'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('查看来源'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看来源'));
      await tester.pumpAndSettle();
      expect(session.selected!.id, 'saved');
      expect(find.byType(LocalTrackList), findsOneWidget);
      expect(session.library.reads, 1);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('managed copy labels and rescan action are configurable', (
    tester,
  ) async {
    final session = _Session();
    var imports = 0, rescans = 0;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalMusicView(
              session: session,
              importLabel: '导入音频文件',
              sourceLabel: '重新扫描副本',
              description: '副本保存在应用内',
              onChooseDirectory: () async {
                imports++;
              },
              onChooseSource: () async {
                rescans++;
              },
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('副本保存在应用内'), findsOneWidget);
    expect(find.text('选择音乐目录'), findsNothing);
    await tester.tap(find.text('导入音频文件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新扫描副本'));
    await tester.pumpAndSettle();
    expect(imports, 1);
    expect(rescans, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets(
    'directory action is explicit debounced and leads to source list',
    (tester) async {
      final session = _Session();
      final gate = Completer<void>();
      var choices = 0, sources = 0;
      await tester.pumpWidget(
        _host(
          session,
          choose: () async {
            choices++;
            await gate.future;
            session.selected = await session.library.source('s');
            session.update();
          },
          source: () async {
            sources++;
          },
        ),
      );
      expect(choices, 0);
      expect(find.text('尚未选择本地来源'), findsOneWidget);
      await tester.tap(find.text('选择音乐目录'));
      await tester.pump();
      await tester.tap(find.text('选择音乐目录'));
      expect(choices, 1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(LocalTrackList), findsOneWidget);
      expect(session.library.reads, 1);
      expect(find.text('目录扫描完成'), findsOneWidget);
      expect(find.text('本页没有曲目'), findsOneWidget);
      session.update();
      await tester.pumpAndSettle();
      expect(session.library.reads, 2);
      await tester.tap(find.text('来源与导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换来源'));
      await tester.pumpAndSettle();
      expect(sources, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.update();
      session.dispose();
    },
  );
  testWidgets(
    'late failed picker from replaced owner does not taint new view',
    (tester) async {
      final first = _Session(), second = _Session();
      final gate = Completer<void>();
      await tester.pumpWidget(_host(first, choose: () => gate.future));
      await tester.tap(find.text('选择音乐目录'));
      await tester.pump();
      await tester.pumpWidget(_host(second, choose: () async {}));
      gate.completeError(StateError('private/path'));
      await tester.pumpAndSettle();
      expect(find.text('操作失败，请检查目录访问状态后重试。'), findsNothing);
      expect(find.textContaining('private/path'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancelled selection leaves empty view; errors allow retry', (
    tester,
  ) async {
    final session = _Session();
    var calls = 0;
    await tester.pumpWidget(
      _host(
        session,
        choose: () async {
          if (++calls == 1) throw StateError('private/path');
        },
      ),
    );
    await tester.tap(find.text('选择音乐目录'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请检查目录访问状态后重试。'), findsOneWidget);
    await tester.tap(find.text('选择音乐目录'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请检查目录访问状态后重试。'), findsNothing);
    expect(find.text('尚未选择本地来源'), findsOneWidget);
    expect(session.library.reads, 0);
  });
}
