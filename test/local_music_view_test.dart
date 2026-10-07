import 'dart:async';

import 'package:baka_music/l10n/strings.dart';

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
  final queries = <String>[];
  final allQueries = <String?>[];
  @override
  Future<List<LocalMetadataEntry>> allMetadataPage({
    String? query,
    String? afterId,
    int limit = 50,
  }) async {
    expect(limit, 50);
    allQueries.add(query);
    return [];
  }

  @override
  Future<List<LocalMetadataEntry>> searchMetadata(
    String source,
    String query, {
    String? afterId,
    int limit = 100,
  }) async {
    queries.add(query);
    return [];
  }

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
  int searchRequest = 0,
  bool active = true,
}) => MiuixSystemTheme(
  child: MaterialApp(
    home: Scaffold(
      body: TickerMode(
        enabled: active,
        child: LocalMusicView(
          searchRequest: searchRequest,
          session: session,
          onChooseDirectory: choose,
          onChooseSource: source ?? () async {},
          onPlay: (Track _) async {},
        ),
      ),
    ),
  ),
);

void main() {
  for (final language in ['en', 'zh-Hant']) {
    testWidgets(
      'folder recovery and default picker labels translate in $language',
      (tester) async {
        activeLanguage = language;
        addTearDown(() => activeLanguage = 'zh-Hans');
        final english = language == 'en';
        final session = _Session()
          ..selected = LocalSource.fromJson({
            'id': 'saved',
            'label': '用户音乐目录',
            'kind': 'directory',
            'grantRef': 'private/path',
            'generation': '1',
            'availability': 'permissionRequired',
          });
        addTearDown(session.dispose);
        addTearDown(session.importer.dispose);
        var picks = 0;
        await tester.pumpWidget(_host(session, choose: () async => picks++));
        await tester.pumpAndSettle();
        expect(
          find.text(
            english ? '用户音乐目录 · Folder access required' : '用户音乐目录 · 需要目錄存取權限',
          ),
          findsOneWidget,
        );
        final picker = find.text(english ? 'Choose music folder' : '選擇音樂目錄');
        await tester.ensureVisible(picker.last);
        await tester.tap(picker.last);
        await tester.pumpAndSettle();
        expect(picks, 1);
        // The same default controls also translate before any folder is chosen.
        session.selected = null;
        session.update();
        await tester.pumpAndSettle();
        expect(picker, findsOneWidget);
        expect(find.text(english ? 'Switch source' : '切換來源'), findsOneWidget);
        expect(
          find.text(
            english
                ? 'Choose a music folder to add songs. You can browse folders you have already added.'
                : '選擇音樂目錄後匯入；已有來源可直接瀏覽。',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'all locations can be searched without selecting a directory and remain distinct from favorites',
    (tester) async {
      final session = _Session();
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      await tester.pumpWidget(
        _host(session, choose: () async => fail('unexpected picker')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部来源'));
      await tester.pumpAndSettle();
      expect(session.library.allQueries, [null]);
      final search = find.byKey(const ValueKey('local-library-search'));
      expect(tester.widget<TextField>(search).decoration!.hintText, '搜索全部来源');
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Across folders');
      await tester.pumpAndSettle();
      expect(session.library.allQueries.last, 'Across folders');
      await tester.ensureVisible(find.text('收藏'));
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(session.library.globalReads, 1);
      expect(tester.widget<TextField>(search).decoration!.hintText, '搜索全部本地收藏');
      expect(find.text('Across folders'), findsOneWidget);
      await tester.ensureVisible(find.text('歌曲'));
      await tester.tap(find.text('歌曲'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).decoration!.hintText, '搜索全部来源');
      expect(session.library.allQueries.last, 'Across folders');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final availability in [
    LocalSourceAvailability.offline,
    LocalSourceAvailability.permissionRequired,
  ]) {
    testWidgets(
      'unavailable selected source has a visible recovery action: $availability',
      (tester) async {
        final session = _Session()
          ..selected = LocalSource.fromJson({
            'id': 'saved',
            'label': 'SD card music',
            'kind': 'directory',
            'grantRef': 'private/path',
            'generation': '1',
            'availability': availability.name,
          });
        addTearDown(session.dispose);
        addTearDown(session.importer.dispose);
        var directories = 0, rescans = 0;
        await tester.pumpWidget(
          _host(
            session,
            choose: () async => directories++,
            source: () async => rescans++,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'SD card music · ${availability == LocalSourceAvailability.offline ? '来源离线' : '需要目录访问权限'}',
          ),
          findsOneWidget,
        );
        final message = availability == LocalSourceAvailability.offline
            ? '请检查存储设备是否连接，然后重新扫描。已加入曲库的音乐记录会保留。'
            : '请重新选择原音乐目录并允许访问。已加入曲库的音乐记录会保留。';
        expect(find.text(message), findsOneWidget);
        expect(find.textContaining('private/path'), findsNothing);
        final action = availability == LocalSourceAvailability.offline
            ? '切换来源'
            : '选择音乐目录';
        await tester.ensureVisible(find.text(action));
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(
          directories,
          availability == LocalSourceAvailability.permissionRequired ? 1 : 0,
        );
        expect(
          rescans,
          availability == LocalSourceAvailability.offline ? 1 : 0,
        );
        await tester.ensureVisible(find.text('收藏'));
        await tester.tap(find.text('收藏'));
        await tester.pumpAndSettle();
        expect(find.text(message), findsNothing);
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey('local-library-search')),
              )
              .decoration!
              .hintText,
          '搜索全部本地收藏',
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'explicit search reveals the field and preserves query without stealing focus',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = _Session()..selected = await _Library().source('saved');
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      Widget home(int request, {bool active = true}) => _host(
        session,
        choose: () async {},
        searchRequest: request,
        active: active,
      );
      final search = find.byKey(const ValueKey('local-library-search'));
      await tester.pumpWidget(home(0));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.pumpWidget(home(1));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(
        tester.getRect(search).overlaps(const Rect.fromLTWH(0, 0, 390, 844)),
        isTrue,
      );
      await tester.enterText(search, 'favorite song');
      await tester.pumpAndSettle();
      expect(session.library.queries, ['favorite song']);
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pumpWidget(home(1));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('favorite song'), findsOneWidget);
      await tester.pumpWidget(home(2, active: false));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.pumpWidget(home(2));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.pumpWidget(home(3));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(find.text('favorite song'), findsOneWidget);
      expect(session.library.queries, ['favorite song']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'search request waits for a selected source without opening a picker',
    (tester) async {
      final session = _Session();
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      await tester.pumpWidget(
        _host(
          session,
          searchRequest: 1,
          choose: () async => fail('search must not select a directory'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('尚未选择本地来源'), findsOneWidget);
      await session.selectSource('saved');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('local-library-search')),
            )
            .focusNode!
            .hasFocus,
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
        await tester.ensureVisible(find.text('音乐来源'));
        await tester.tap(find.text('音乐来源'));
        await tester.pumpAndSettle();
        expect(find.text('选择音乐目录'), findsOneWidget);
        final chooseRect = tester.getRect(find.text('选择音乐目录'));
        final rescanRect = tester.getRect(find.text('切换来源'));
        final switchRect = tester.getRect(find.text('切换音乐来源'));
        expect(chooseRect.overlaps(rescanRect), isFalse);
        expect(rescanRect.overlaps(switchRect), isFalse);
        expect(find.text('本地歌单'), findsNothing);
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
      await tester.tap(find.text('切换音乐来源'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Music'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Music'));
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
      await tester.tap(find.text('音乐来源'));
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
