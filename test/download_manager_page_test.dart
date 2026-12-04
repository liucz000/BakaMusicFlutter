import 'dart:io';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/features/downloads/downloads_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/baka_category_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'wallpaper_visual_test_support.dart';

class _ObservedTasks extends ListBase<DownloadTask> {
  _ObservedTasks(this.tasks);
  final List<DownloadTask> tasks;
  int reads = 0;
  @override
  int get length => tasks.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  DownloadTask operator [](int index) {
    reads++;
    return tasks[index];
  }

  @override
  void operator []=(int index, DownloadTask value) =>
      throw UnsupportedError('read only');
}

class _RejectingPreferencesStore extends InMemorySharedPreferencesStore {
  _RejectingPreferencesStore(super.data) : super.withData();

  bool reject = true;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (reject && key == 'flutter.download.concurrentLimit') return false;
    return super.setValue(type, key, value);
  }
}

class _Fixture {
  _Fixture(this.root, this.storage, this.resolver, this.service);

  final Directory root;
  final IosDownloadStorage storage;
  final QualityResolver resolver;
  DownloadService service;

  static Future<_Fixture> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final previousLanguage = activeLanguage;
    activeLanguage = 'zh-Hans';
    addTearDown(() => activeLanguage = previousLanguage);
    final fixture = await tester.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('baka-download-page-');
      final support = await Directory(
        '${root.path}/Library/Application Support',
      ).create(recursive: true);
      final documents = await Directory('${root.path}/Documents').create();
      final storage = await IosDownloadStorage.load(
        supportDirectory: () async => support,
        documentsDirectory: () async => documents,
      );
      final bridge = await RustBridge.ensure({});
      final resolver = QualityResolver(bridge);
      final service = await DownloadService.openForTesting(
        resolver,
        bridge,
        iosStorage: storage,
        startQueue: false,
      );
      return _Fixture(root, storage, resolver, service);
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _finishIo(tester, () => fixture!.service.closeForTesting());
      await tester.runAsync(() => fixture!.root.delete(recursive: true));
    });
    return fixture!;
  }
}

DownloadTask _task(String id, DownloadTaskState state) => DownloadTask(
  id: id,
  track: Track(providerId: 'fixture.download', id: id, title: 'Song $id'),
  url: '',
  quality: 'flac',
  filePath: '/downloads/$id.flac',
  state: state,
  receivedBytes: 512,
  totalBytes: 1024,
);

Future<void> _mount(
  WidgetTester tester,
  DownloadService service, {
  bool dark = false,
  Size size = const Size(430, 840),
  double textScale = 1,
  GlobalKey? boundary,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MiuixSystemTheme(
      light: dark
          ? MiuixThemeData.dark().colors
          : MiuixThemeData.light().colors,
      child: MaterialApp(
        theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          fontFamily: wallpaperQaFontFamily,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: RepaintBoundary(
          key: boundary,
          child: DownloadsPage(service: service),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadWallpaperQaFonts);

  testWidgets('progress refresh scans once and retains static controls', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester);
    final task = _task('progress', DownloadTaskState.downloading);
    fixture.service.tasksNotifier.value = [task];
    await _mount(tester, fixture.service);
    final configuration = tester.widget(
      find.byKey(const ValueKey('download-configuration')),
    );
    final topBar = tester.widget(find.byType(WallpaperSmallTopAppBar));
    final actions = tester.widget(
      find.byKey(const ValueKey('download-actions')),
    );
    final updated = _ObservedTasks([
      task.copyWith(receivedBytes: 768),
      for (var i = 0; i < 999; i++)
        _task('queued-$i', DownloadTaskState.queued),
    ]);
    fixture.service.tasksNotifier.value = updated;
    await tester.pump();
    final currentConfiguration = tester.widget(
      find.byKey(const ValueKey('download-configuration')),
    );
    final currentTopBar = tester.widget(find.byType(WallpaperSmallTopAppBar));
    final currentActions = tester.widget(
      find.byKey(const ValueKey('download-actions')),
    );
    expect(updated.reads, 1000);
    expect(identical(configuration, currentConfiguration), isTrue);
    expect(identical(topBar, currentTopBar), isTrue);
    expect(identical(actions, currentActions), isTrue);
    expect(find.textContaining('75%'), findsOneWidget);
    expect(find.byKey(const ValueKey('queued-998')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'filters select matching task states and retain an empty filter',
    (tester) async {
      final fixture = await _Fixture.open(tester);
      final tasks = [
        for (final state in DownloadTaskState.values) _task(state.name, state),
      ];
      fixture.service.tasksNotifier.value = tasks;
      await _mount(tester, fixture.service, size: const Size(430, 1800));
      for (final filter in [
        'all',
        'active',
        'completed',
        'failed',
        'cancelled',
      ]) {
        await tester.ensureVisible(
          find.byKey(ValueKey('download-filter-$filter')),
        );
        await tester.tap(find.byKey(ValueKey('download-filter-$filter')));
        await tester.pumpAndSettle();
        for (final task in tasks) {
          final matches =
              filter == 'all' ||
              (filter == 'active' &&
                  [
                    DownloadTaskState.queued,
                    DownloadTaskState.downloading,
                  ].contains(task.state)) ||
              task.state.name == filter;
          expect(
            find.byKey(ValueKey(task.id)),
            matches ? findsOneWidget : findsNothing,
          );
        }
      }
      fixture.service.tasksNotifier.value = [tasks.first];
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('download-empty')), findsOneWidget);
      expect(
        tester
            .widget<BakaCategoryTab>(
              find.byKey(const ValueKey('download-filter-cancelled')),
            )
            .selected,
        isTrue,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('download-filter-all')),
      );
      await tester.tap(find.byKey(const ValueKey('download-filter-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey(tasks.first.id)), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'categories scroll on one stable line dark=$dark scale=$textScale',
        (tester) async {
          final fixture = await _Fixture.open(tester);
          fixture.service.tasksNotifier.value = [
            _task('failed', DownloadTaskState.failed),
          ];
          await _mount(
            tester,
            fixture.service,
            dark: dark,
            size: const Size(320, 840),
            textScale: textScale,
          );
          final categories = find.byKey(const ValueKey('download-overview'));
          final initialHeight = tester.getSize(categories).height;
          final initialTop = tester.getTopLeft(categories).dy;
          expect(initialHeight, greaterThanOrEqualTo(48));
          expect(initialHeight, lessThan(100));
          expect(find.byType(ChoiceChip), findsNothing);
          expect(find.byType(BakaCategoryTab), findsNWidgets(5));

          final cancelled = find.byKey(
            const ValueKey('download-filter-cancelled'),
          );
          await tester.drag(categories, const Offset(-1000, 0));
          await tester.pumpAndSettle();
          expect(cancelled.hitTestable(), findsOneWidget);
          await tester.tap(cancelled);
          await tester.pumpAndSettle();
          expect(tester.widget<BakaCategoryTab>(cancelled).selected, isTrue);
          expect(tester.getSize(categories).height, initialHeight);
          expect(tester.getTopLeft(categories).dy, initialTop);
          expect(find.byKey(const ValueKey('download-empty')), findsOneWidget);

          await tester.drag(categories, const Offset(1000, 0));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('download-filter-all')));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('failed')), findsOneWidget);
          if (textScale == 1) {
            expect(
              tester.getSize(find.byKey(const ValueKey('failed'))).height,
              lessThan(120),
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('batch actions enable only for their corresponding task states', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester);
    await _mount(tester, fixture.service);
    Map<String, bool> enabled() => {
      for (final item
          in tester
              .widget<BakaMenu<String>>(
                find.byKey(const ValueKey('download-actions')),
              )
              .items)
        item.value: item.enabled,
    };
    expect(enabled(), {
      'retry-failed': false,
      'clear-failed': false,
      'clear-finished': false,
    });
    fixture.service.tasksNotifier.value = [
      _task('failed', DownloadTaskState.failed).copyWith(filePath: ''),
    ];
    await tester.pumpAndSettle();
    expect(enabled(), {
      'retry-failed': false,
      'clear-failed': true,
      'clear-finished': false,
    });
    fixture.service.tasksNotifier.value = [
      _task('failed', DownloadTaskState.failed),
      _task('cancelled', DownloadTaskState.cancelled),
    ];
    await tester.pumpAndSettle();
    expect(enabled().values, everyElement(isTrue));
  });

  testWidgets('batch clear dispatch removes a real cancelled native record', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester);
    await tester.runAsync(() async {
      await fixture.service.enqueue(
        Track(
          providerId: 'fixture.download',
          id: 'cancelled',
          title: 'Cancelled',
        ),
      );
      await fixture.service.enqueue(
        Track(providerId: 'fixture.download', id: 'queued', title: 'Queued'),
      );
      final task = fixture.service.tasksNotifier.value.firstWhere(
        (task) => task.track.id == 'cancelled',
      );
      await fixture.service.cancel(task.id);
    });
    await _mount(tester, fixture.service);
    final menu = tester.widget<BakaMenu<String>>(
      find.byKey(const ValueKey('download-actions')),
    );
    final clear = menu.items.singleWhere(
      (item) => item.value == 'clear-finished',
    );
    expect(clear.enabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('download-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(clear.label));
    await _waitForIdle(tester);
    expect(fixture.service.tasksNotifier.value.map((task) => task.track.id), [
      'queued',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('concurrency chooser persists a selected limit across reopen', (
    tester,
  ) async {
    final fixture = await _Fixture.open(tester);
    await _mount(tester, fixture.service);
    final menu = tester.widget<BakaMenu<int>>(
      find.byKey(const ValueKey('download-concurrency')),
    );
    expect(menu.items.map((item) => item.value), [1, 2, 3, 4, 5]);
    final choice = menu.items.singleWhere((item) => item.value == 4);
    await tester.tap(find.byKey(const ValueKey('download-concurrency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(choice.label));
    await _waitForIdle(tester);
    expect(fixture.service.concurrentLimit, 4);
    expect(
      (await SharedPreferences.getInstance()).getInt(
        'download.concurrentLimit',
      ),
      4,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await _finishIo(tester, () async {
      await fixture.service.closeForTesting();
      fixture.service = await DownloadService.openForTesting(
        fixture.resolver,
        RustBridge.instance,
        iosStorage: fixture.storage,
      );
    });
    expect(fixture.service.concurrentLimit, 4);
    await _mount(tester, fixture.service);
    expect(
      tester
          .widget<BakaMenu<int>>(
            find.byKey(const ValueKey('download-concurrency')),
          )
          .selected,
      4,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'failed concurrency save reports failure and allows another save',
    (tester) async {
      final fixture = await _Fixture.open(tester);
      await _finishIo(tester, () => fixture.service.setConcurrentLimit(2));
      final previous = SharedPreferencesStorePlatform.instance;
      final data = await tester.runAsync(() => previous.getAll());
      final store = _RejectingPreferencesStore(data!);
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
      await _mount(tester, fixture.service);
      Future<void> select(int limit) async {
        final menu = tester.widget<BakaMenu<int>>(
          find.byKey(const ValueKey('download-concurrency')),
        );
        final choice = menu.items.singleWhere((item) => item.value == limit);
        await tester.tap(find.byKey(const ValueKey('download-concurrency')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice.label));
        await _waitForIdle(tester);
      }

      await select(5);
      expect(find.text('操作未完成，请重试。'), findsOneWidget);
      expect(fixture.service.concurrentLimit, 2);
      expect(
        tester
            .widget<BakaMenu<int>>(
              find.byKey(const ValueKey('download-concurrency')),
            )
            .selected,
        2,
      );
      expect(
        (await SharedPreferences.getInstance()).getInt(
          'download.concurrentLimit',
        ),
        2,
      );
      store.reject = false;
      await select(4);
      expect(fixture.service.concurrentLimit, 4);
      expect(
        (await SharedPreferences.getInstance()).getInt(
          'download.concurrentLimit',
        ),
        4,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(740, 360), const Size(360, 740)]) {
    testWidgets('large text stays scrollable without overflow at $size', (
      tester,
    ) async {
      final fixture = await _Fixture.open(tester);
      fixture.service.tasksNotifier.value = [
        _task(
          'a very long song title repeated across the available width',
          DownloadTaskState.failed,
        ),
      ];
      final boundary = GlobalKey();
      await _mount(
        tester,
        fixture.service,
        size: size,
        textScale: 2,
        boundary: boundary,
      );
      expect(tester.takeException(), isNull);
      await _exportScreenshot(
        tester,
        boundary,
        size.width > size.height ? 'landscape-large-text' : 'narrow-large-text',
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(ValueKey(fixture.service.tasksNotifier.value.single.id)),
        findsOneWidget,
      );
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'wallpaper remains visible through header and body dark=$dark',
      (tester) async {
        final fixture = await _Fixture.open(tester);
        final settings = WallpaperSettings.instance;
        final previous = settings.value;
        final image = img.Image(width: 40, height: 40);
        img.fill(image, color: img.ColorRgb8(30, 170, 200));
        final file = File('${fixture.root.path}/wallpaper.png');
        await tester.runAsync(() => file.writeAsBytes(img.encodePng(image)));
        settings.value = WallpaperState(
          imagePath: file.path,
          options: const WallpaperOptions(enabled: true, blur: 0, scrim: .5),
        );
        addTearDown(() {
          settings.value = previous;
          PaintingBinding.instance.imageCache.clear();
        });
        final boundary = GlobalKey();
        await _mount(tester, fixture.service, dark: dark, boundary: boundary);
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(find.byType(ThemeWallpaper), findsOneWidget);
        final bytes = await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final capture = await render.toImage();
          final bytes = await capture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          capture.dispose();
          return bytes!;
        });
        final rgba = bytes!.buffer.asUint8List();
        for (final y in [20, 48, 780]) {
          final offset = (y * 430 + 4) * 4;
          expect(
            rgba[offset + 2],
            greaterThan(rgba[offset] + 30),
            reason: 'wallpaper must be visible at y=$y',
          );
        }
        expect(tester.takeException(), isNull);
        if (Platform.environment.containsKey('DOWNLOAD_MANAGER_SCREENSHOTS')) {
          fixture.service.tasksNotifier.value = [
            _task('夜空中的星', DownloadTaskState.downloading),
            _task('夏日回忆', DownloadTaskState.queued),
            _task('远方', DownloadTaskState.completed),
            _task('雨后的街道', DownloadTaskState.failed),
          ];
          await tester.pumpAndSettle();
          await _exportScreenshot(tester, boundary, dark ? 'dark' : 'light');
        }
      },
    );
  }
}

Future<void> _exportScreenshot(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  if (!Platform.environment.containsKey('DOWNLOAD_MANAGER_SCREENSHOTS')) return;
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final directory = await Directory('artifacts/download-manager')
        .create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _waitForIdle(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
    final menu = tester.widget<BakaMenu<String>>(
      find.byKey(const ValueKey('download-actions')),
    );
    if (menu.enabled) {
      await tester.pumpAndSettle();
      return;
    }
  }
  fail('download action did not complete');
}

Future<void> _finishIo(
  WidgetTester tester,
  Future<void> Function() operation,
) async {
  var done = false;
  Object? failure;
  operation().then(
    (_) => done = true,
    onError: (Object error) {
      failure = error;
      done = true;
    },
  );
  for (var i = 0; i < 200 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  if (failure != null) throw failure!;
  expect(
    done,
    isTrue,
    reason: 'native I/O must finish before fixture shutdown',
  );
}
