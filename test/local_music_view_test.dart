import 'dart:async';

import 'package:baka_music/l10n/strings.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/local_music/local_music_view.dart';
import 'package:baka_music/features/local_music/local_browse_page.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Library extends Fake implements LocalLibraryService {
  int reads = 0;
  int globalReads = 0;
  final queries = <String>[];
  final allQueries = <String?>[];
  final catalogs = <(String, String?)>[];
  @override
  Future<List<LocalCollectionSummary>> collectionIndex(
    String kind, {
    String? source,
    int limit = 50000,
  }) async {
    catalogs.add((kind, source));
    return [];
  }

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
  DateTime? get completedAt => null;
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
  Future<void> Function()? scanDevice,
  Future<void> Function()? refresh,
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
          onScanDevice: scanDevice,
          onRefresh: refresh,
          onChooseSource: source ?? () async {},
          onPlay: (Track _) async {},
        ),
      ),
    ),
  ),
);

Future<void> menuAction(
  WidgetTester tester,
  String tooltip,
  String action,
) async {
  await tester.tap(find.byTooltip(tooltip));
  await _settleCatalog(tester);
  await tester.tap(find.text(action).last);
  await _settleCatalog(tester);
}

Future<void> _settleCatalog(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
  }
  await tester.pumpAndSettle();
}

Future<void> _openSongSearch(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('local-song-search-toggle')));
  await _settleCatalog(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    testWidgets(
      'category tabs stay transparent over wallpaper in $brightness',
      (tester) async {
        final session = _Session()..selected = await _Library().source('saved');
        addTearDown(session.dispose);
        addTearDown(session.importer.dispose);
        final theme = MiuixThemeData.of(brightness);
        await tester.pumpWidget(
          MiuixTheme(
            data: theme,
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: WallpaperScope(
                active: true,
                child: ColoredBox(
                  color: brightness == Brightness.dark
                      ? const Color(0xff18212c)
                      : const Color(0xffe8edf2),
                  child: Scaffold(
                    backgroundColor: Colors.transparent,
                    body: LocalMusicView(
                      session: session,
                      onChooseDirectory: () async {},
                      onChooseSource: () async {},
                      onPlay: (_) async {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settleCatalog(tester);
        final tabs = find.byType(TabBar);
        final bar = tester.widget<TabBar>(tabs);
        expect(bar.indicatorSize, TabBarIndicatorSize.label);
        final indicator = bar.indicator! as UnderlineTabIndicator;
        expect(
          indicator.borderSide,
          BorderSide(width: 3, color: theme.colors.primary),
        );
        expect(indicator.borderRadius, BorderRadius.circular(2));
        expect(bar.labelColor, theme.colors.primary);
        expect(bar.unselectedLabelColor, theme.colors.onSurfaceVariantSummary);
        expect(bar.labelStyle!.fontWeight, FontWeight.w600);
        expect(bar.unselectedLabelStyle!.fontWeight, FontWeight.w400);
        for (final element
            in find
                .ancestor(of: tabs, matching: find.byType(DecoratedBox))
                .evaluate()) {
          final decoration = (element.widget as DecoratedBox).decoration;
          if (decoration is BoxDecoration) {
            expect(decoration.color?.a ?? 0, 0);
          }
        }
        for (final tab in bar.tabs) {
          expect(
            tester.getSize(find.byWidget(tab)).height,
            greaterThanOrEqualTo(48),
          );
        }
        final controller = bar.controller!;
        await tester.tap(find.byKey(const ValueKey('local-browse-albums')));
        await _settleCatalog(tester);
        expect(controller.index, LocalBrowseKind.albums.index + 1);
        expect(session.library.catalogs.last, ('albums', null));
        session.update();
        await _settleCatalog(tester);
        expect(tester.widget<TabBar>(tabs).controller, same(controller));
        expect(controller.index, LocalBrowseKind.albums.index + 1);
        await tester.drag(find.byType(TabBarView), const Offset(-650, 0));
        await _settleCatalog(tester);
        expect(controller.index, LocalBrowseKind.artists.index + 1);
        expect(session.library.catalogs.last, ('artists', null));
        expect(
          tester
              .widget<LocalTrackList>(find.byType(LocalTrackList))
              .browseIndex,
          controller.index,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'pull synchronizes originals, waits, and does not invoke search or picker',
    (tester) async {
      final session = _Session()..selected = await _Library().source('saved');
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      final release = Completer<void>();
      var refreshes = 0;
      await tester.pumpWidget(
        _host(
          session,
          choose: () async => fail('picker'),
          refresh: () async {
            refreshes++;
            await release.future;
          },
        ),
      );
      await _settleCatalog(tester);
      await tester.drag(find.byType(ListView).first, const Offset(0, 500));
      for (var frame = 0; frame < 30 && refreshes == 0; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(refreshes, 1);
      expect(
        tester
            .widget<MiuixPullToRefresh>(find.byType(MiuixPullToRefresh))
            .isRefreshing,
        isTrue,
      );
      expect(session.library.allQueries, [null]);
      release.complete();
      await _settleCatalog(tester);
      expect(
        tester
            .widget<MiuixPullToRefresh>(find.byType(MiuixPullToRefresh))
            .isRefreshing,
        isFalse,
      );
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      await _openSongSearch(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-library-search')),
        'Artist',
      );
      await _settleCatalog(tester);
      await tester.tap(find.byTooltip('搜索'));
      await _settleCatalog(tester);
      expect(session.library.allQueries.last, 'Artist');
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'category and song searches stay scoped within the music workspace',
    (tester) async {
      final session = _Session()..selected = await _Library().source('saved');
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      await tester.pumpWidget(
        _host(session, choose: () async => fail('picker')),
      );
      await _settleCatalog(tester);
      await tester.tap(find.byKey(const ValueKey('local-browse-albums')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final tabs = tester.widget<TabBar>(find.byType(TabBar)).controller!;
      expect(tabs.animation!.value, greaterThan(0));
      expect(tabs.animation!.value, lessThan(1));
      expect(find.byType(TabBarView), findsOneWidget);
      await _settleCatalog(tester);
      expect(
        tester.widget<LocalBrowsePage>(find.byType(LocalBrowsePage)).embedded,
        isTrue,
      );
      expect(find.byType(LocalTrackList), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('local-category-search-toggle')),
      );
      await _settleCatalog(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-category-search')),
        'Album',
      );
      await _settleCatalog(tester);
      expect(tabs.index, 1);
      // The category search stays scoped; returning to songs reveals its own search.
      await tester.tap(find.byKey(const ValueKey('local-browse-songs')));
      await _settleCatalog(tester);
      await _openSongSearch(tester);
      await tester.enterText(
        find.byKey(const ValueKey('local-library-search')),
        'Song',
      );
      await _settleCatalog(tester);
      expect(session.library.allQueries.last, 'Song');
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'fresh Android library scans device from its empty-state button',
    (tester) async {
      final session = _Session();
      var scans = 0, folders = 0;
      await tester.pumpWidget(
        _host(
          session,
          choose: () async {
            folders++;
          },
          scanDevice: () async {
            scans++;
          },
        ),
      );
      await tester.tap(find.widgetWithText(FilledButton, '扫描设备音乐'));
      await _settleCatalog(tester);
      expect(scans, 1);
      expect(folders, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'device scan is primary while choosing a folder stays available',
    (tester) async {
      final session = _Session();
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      var scans = 0, folders = 0;
      await tester.pumpWidget(
        _host(
          session,
          choose: () async {
            folders++;
          },
          scanDevice: () async {
            scans++;
          },
        ),
      );
      await _settleCatalog(tester);
      await menuAction(tester, '更多操作', '扫描设备音乐');
      await _settleCatalog(tester);
      expect(scans, 1);
      expect(folders, 0);
      await menuAction(tester, '更多操作', '添加音乐目录');
      expect(folders, 1);
    },
  );
  for (final kind in LocalBrowseKind.values) {
    testWidgets('${kind.value} browses the unified library', (tester) async {
      final session = _Session()..selected = await _Library().source('saved');
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      await tester.pumpWidget(_host(session, choose: () async {}));
      await _settleCatalog(tester);
      await tester.tap(find.text(kind.label));
      await _settleCatalog(tester);
      expect(find.byType(LocalBrowsePage), findsOneWidget);
      expect(session.library.catalogs.last, (kind.value, null));
      expect(find.text('全部音乐'), findsNothing);
      expect(find.byTooltip('浏览范围'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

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
        await _settleCatalog(tester);
        await menuAction(tester, tr('更多操作'), tr('添加音乐目录'));
        final picker = find.text(english ? 'Add music folder' : '新增音樂目錄');
        expect(picks, 1);
        // The same default controls also translate before any folder is chosen.
        session.selected = null;
        session.update();
        await _settleCatalog(tester);
        expect(picker, findsOneWidget);
        expect(find.byTooltip(tr('更多操作')), findsOneWidget);
        expect(
          find.text(
            english
                ? 'Choose a folder on your device and play the original files.'
                : '選擇裝置上的資料夾，直接播放原始檔案',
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
      final session = _Session()..selected = await _Library().source('saved');
      addTearDown(session.dispose);
      addTearDown(session.importer.dispose);
      await tester.pumpWidget(
        _host(session, choose: () async => fail('unexpected picker')),
      );
      await _settleCatalog(tester);
      await _settleCatalog(tester);
      expect(session.library.allQueries, [null]);
      await _openSongSearch(tester);
      final search = find.byKey(const ValueKey('local-library-search'));
      expect(
        tester.widget<TextField>(search).decoration!.hintText,
        '搜索歌曲、歌手、专辑',
      );
      await tester.ensureVisible(search);
      await tester.enterText(search, 'Across folders');
      await _settleCatalog(tester);
      expect(session.library.allQueries.last, 'Across folders');
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('收藏'), findsNothing);
      expect(find.text('Across folders'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final availability in [
    LocalSourceAvailability.offline,
    LocalSourceAvailability.permissionRequired,
  ]) {
    testWidgets('source recovery stays in management actions: $availability', (
      tester,
    ) async {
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
      await _settleCatalog(tester);
      expect(find.text('全部音乐'), findsNothing);
      expect(find.byTooltip('浏览范围'), findsNothing);
      expect(find.textContaining('private/path'), findsNothing);
      await menuAction(tester, '更多操作', '重新扫描当前目录');
      expect(rescans, 1);
      expect(directories, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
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
      await _settleCatalog(tester);
      expect(
        tester.widget<LocalTrackList>(find.byType(LocalTrackList)).pinnedSearch,
        isTrue,
      );
      expect(
        find.ancestor(of: search, matching: find.byType(Scrollable)),
        findsNothing,
      );
      expect(search, findsNothing);
      await tester.pumpWidget(home(1));
      await _settleCatalog(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(
        tester.getTopLeft(search).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(
                find.byKey(const ValueKey('local-song-search-toggle')),
              )
              .dy,
        ),
      );
      expect(
        tester.getRect(search).overlaps(const Rect.fromLTWH(0, 0, 390, 844)),
        isTrue,
      );
      await tester.enterText(search, 'favorite song');
      await _settleCatalog(tester);
      expect(session.library.allQueries.last, 'favorite song');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pumpWidget(home(1));
      await _settleCatalog(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      expect(find.text('favorite song'), findsOneWidget);
      await tester.pumpWidget(home(2, active: false));
      await _settleCatalog(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.pumpWidget(home(2));
      await _settleCatalog(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isFalse);
      await tester.pumpWidget(home(3));
      await _settleCatalog(tester);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(find.text('favorite song'), findsOneWidget);
      expect(
        session.library.allQueries.where((query) => query == 'favorite song'),
        hasLength(1),
      );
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
      await _settleCatalog(tester);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('选择设备上的文件夹，直接播放原文件'), findsOneWidget);
      await session.selectSource('saved');
      await _settleCatalog(tester);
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
        await _settleCatalog(tester);
        expect(find.text('收藏'), findsNothing);
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.text('专辑'), findsOneWidget);
        expect(find.text('添加音乐目录'), findsNothing);
        await tester.tap(find.byTooltip('更多操作'));
        await _settleCatalog(tester);
        expect(find.text('添加音乐目录'), findsOneWidget);
        final chooseRect = tester.getRect(find.text('添加音乐目录'));
        final rescanRect = tester.getRect(find.text('重新扫描当前目录'));
        final switchRect = tester.getRect(find.text('管理音乐目录'));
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

  testWidgets('music browsing has no favorites toggle or MD3 scope chips', (
    tester,
  ) async {
    final session = _Session()..selected = await _Library().source('saved');
    await tester.pumpWidget(_host(session, choose: () async {}));
    await _settleCatalog(tester);
    expect(find.text('收藏'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(session.library.allQueries, [null]);
    expect(session.library.globalReads, 0);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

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
      await menuAction(tester, '更多操作', '管理音乐目录');
      await _settleCatalog(tester);
      await tester.ensureVisible(find.text('Music'));
      await _settleCatalog(tester);
      await tester.tap(find.text('Music'));
      await _settleCatalog(tester);
      expect(session.selected!.id, 'saved');
      expect(find.byType(LocalBrowsePage), findsOneWidget);
      expect(session.library.catalogs.last, ('folders', 'saved'));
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
    await _settleCatalog(tester);
    session.selected = await session.library.source('saved');
    session.update();
    await _settleCatalog(tester);
    await menuAction(tester, '更多操作', '重新扫描副本');
    await _settleCatalog(tester);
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
      expect(find.text('选择设备上的文件夹，直接播放原文件'), findsOneWidget);
      await tester.tap(find.text('添加音乐目录'));
      await tester.pump();
      await tester.tap(find.text('添加音乐目录'));
      expect(choices, 1);
      gate.complete();
      await _settleCatalog(tester);
      expect(find.byType(LocalTrackList), findsOneWidget);
      expect(session.library.allQueries, [null]);
      expect(find.text('目录扫描完成'), findsOneWidget);
      expect(find.text('这里还没有歌曲'), findsOneWidget);
      session.update();
      await _settleCatalog(tester);
      expect(session.library.allQueries, [null, null]);
      await tester.tap(find.byTooltip('更多操作'));
      await _settleCatalog(tester);
      await tester.tap(find.text('重新扫描当前目录').last);
      await _settleCatalog(tester);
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
      await tester.tap(find.text('添加音乐目录'));
      await tester.pump();
      await tester.pumpWidget(_host(second, choose: () async {}));
      gate.completeError(StateError('private/path'));
      await _settleCatalog(tester);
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
    await tester.tap(find.text('添加音乐目录'));
    await _settleCatalog(tester);
    expect(find.text('操作失败，请检查目录访问状态后重试。'), findsOneWidget);
    await tester.tap(find.text('添加音乐目录'));
    await _settleCatalog(tester);
    expect(find.text('操作失败，请检查目录访问状态后重试。'), findsNothing);
    expect(find.text('选择设备上的文件夹，直接播放原文件'), findsOneWidget);
    expect(session.library.reads, 0);
  });
}
