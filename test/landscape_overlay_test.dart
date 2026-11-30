import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/batch_download_sheet.dart';
import 'package:baka_music/widgets/lyric_offset_sheet.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:baka_music/widgets/track_quality_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => activeLanguage = 'zh-Hans');

  Widget app(
    Size size,
    void Function(BuildContext) open, {
    double keyboard = 0,
    double scale = 1,
    EdgeInsets safe = EdgeInsets.zero,
  }) => MiuixSystemTheme(
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQueryData(
          size: size,
          viewPadding: safe,
          padding: safe.copyWith(bottom: keyboard > 0 ? 0 : safe.bottom),
          viewInsets: EdgeInsets.only(bottom: keyboard),
          textScaler: TextScaler.linear(scale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );

  Future<void> mount(
    WidgetTester tester,
    Size size,
    void Function(BuildContext) open, {
    double keyboard = 0,
    double scale = 1,
    EdgeInsets safe = EdgeInsets.zero,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      app(size, open, keyboard: keyboard, scale: scale, safe: safe),
    );
    await tester.pumpAndSettle();
  }

  for (final size in [const Size(568, 320), const Size(844, 390)]) {
    testWidgets(
      'long choice header and final action scroll together at $size',
      (tester) async {
        addTearDown(tester.view.reset);
        int? selected;
        await mount(tester, size, (context) async {
          selected = await showBakaChoices<int>(
            context,
            title: 'Choices',
            header: const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Long header\nDetails\nAlbum\nArtist\nDescription'),
            ),
            items: [for (var i = 0; i < 40; i++) BakaMenuItem(i, 'Choice $i')],
          );
        }, scale: 1.6);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Choice 39'),
          240,
          scrollable: find.descendant(
            of: find.byType(AdaptiveSheetBody),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Choice 39').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Choice 39'));
        await tester.pumpAndSettle();
        expect(selected, 39);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'sheet form consumes IME once and preserves its draft on rotation',
    (tester) async {
      addTearDown(tester.view.reset);
      String? submitted;
      void open(BuildContext context) async {
        submitted = await showAdaptiveSheet<String>(
          context,
          builder: (_) => const _DraftForm(),
        );
      }

      const safe = EdgeInsets.fromLTRB(44, 0, 44, 21);
      await mount(tester, const Size(844, 390), open, safe: safe);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final state = tester.state<_DraftFormState>(find.byType(_DraftForm));
      await tester.enterText(find.byType(TextField), 'retained draft');
      await mount(
        tester,
        const Size(844, 390),
        open,
        keyboard: 180,
        safe: safe,
      );
      final body = tester.getRect(find.byType(AdaptiveSheetBody));
      expect(body.bottom, closeTo(210, 1));
      expect(body.top, greaterThanOrEqualTo(0));
      expect(body.left, greaterThanOrEqualTo(44));
      expect(tester.state(find.byType(_DraftForm)), same(state));
      await mount(tester, const Size(390, 844), open, keyboard: 300);
      expect(tester.state(find.byType(_DraftForm)), same(state));
      expect(state.controller.text, 'retained draft');
      await tester.ensureVisible(find.text('Confirm'));
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(submitted, 'retained draft');
      expect(tester.takeException(), isNull);
    },
  );

  group('batch download landscape', () {
    late Directory directory;
    late DownloadService downloads;

    setUpAll(() async {
      directory = await Directory.systemTemp.createTemp(
        'baka-landscape-batch-',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => directory.path,
          );
      SharedPreferences.setMockInitialValues({
        'download.directory': directory.path,
        'download.preferredQuality': 'flac',
      });
      final bridge = await RustBridge.ensure({});
      downloads = await DownloadService.open(QualityResolver(bridge), bridge);
    });

    tearDownAll(() async {
      await downloads.closeForTesting();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await directory.delete(recursive: true);
    });

    testWidgets(
      'batch selection stays lazy, reachable and retained in landscape',
      (tester) async {
        addTearDown(tester.view.reset);
        var loads = 0;
        (List<Track>, String)? selected;
        void open(BuildContext context) async {
          selected = await showAdaptiveSheet<(List<Track>, String)>(
            context,
            builder: (_) => BatchDownloadSheet(
              load: (_) async {
                loads++;
                return [
                  for (var i = 0; i < 3000; i++)
                    Track(providerId: 'fixture', id: i, title: 'Song $i'),
                ];
              },
            ),
          );
        }

        await mount(tester, const Size(568, 320), open, scale: 1.6);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final state = tester.state(find.byType(BatchDownloadSheet));
        final qualityKeys = QualityResolver.qualityChoices.keys.toList();
        final qualityPreference = find.byType(MiuixWindowDropdownPreference);
        expect(
          tester
              .widget<MiuixWindowDropdownPreference>(qualityPreference)
              .selectedIndex,
          qualityKeys.indexOf('flac'),
        );
        await tester.ensureVisible(qualityPreference);
        await tester.tap(qualityPreference);
        await tester.pumpAndSettle();
        final choice = find.text(QualityResolver.qualityChoices['192k']!).last;
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<MiuixWindowDropdownPreference>(qualityPreference)
              .selectedIndex,
          qualityKeys.indexOf('192k'),
        );
        expect(downloads.settingsNotifier.value.preferredQuality, 'flac');
        final scroll = find.byKey(
          const PageStorageKey('batch-download-scroll'),
        );
        await tester.scrollUntilVisible(
          find.text('Song 3'),
          180,
          scrollable: find
              .descendant(of: scroll, matching: find.byType(Scrollable))
              .first,
        );
        await tester.tap(find.text('Song 3'));
        await tester.pump();
        expect(find.text('下载 2999 首').hitTestable(), findsOneWidget);
        expect(find.byType(TrackArtwork).evaluate().length, lessThan(30));
        await mount(tester, const Size(390, 844), open, scale: 1.6);
        expect(tester.state(find.byType(BatchDownloadSheet)), same(state));
        expect(loads, 1);
        await tester.tap(find.text('下载 2999 首'));
        await tester.pumpAndSettle();
        expect(selected!.$1, hasLength(2999));
        expect(selected!.$1.any((track) => track.id == 3), isFalse);
        expect(selected!.$2, '192k');
        final preferences = await SharedPreferences.getInstance();
        await preferences.reload();
        expect(preferences.getString('download.preferredQuality'), 'flac');
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets('quality picker remains selectable with a short IME viewport', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final track = Track(providerId: 'fixture', id: 1, title: 'Song');
    var loads = 0;
    (Track, String)? selected;
    void open(BuildContext context) async {
      selected = await showAdaptiveSheet<(Track, String)>(
        context,
        builder: (_) => TrackQualityPicker(
          title: 'Quality / 音质信息',
          load: () async {
            loads++;
            return (
              track,
              const [
                TrackQualityChoice('flac', '24 MB'),
                TrackQualityChoice('320k', '8 MB'),
                TrackQualityChoice('128k', '4 MB'),
              ],
            );
          },
        ),
      );
    }

    await mount(tester, const Size(568, 320), open, scale: 2);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(TrackQualityPicker));
    await mount(tester, const Size(568, 320), open, scale: 2, keyboard: 180);
    expect(tester.state(find.byType(TrackQualityPicker)), same(state));
    await tester.ensureVisible(find.text('4 MB'));
    await tester.tap(find.text('4 MB'));
    await tester.pumpAndSettle();
    expect(selected!.$2, '128k');
    expect(loads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lyric offset confirmation is scrollable at large text scale', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    int? selected;
    await mount(tester, const Size(568, 320), (context) async {
      selected = await showLyricOffsetSheet(context, initialOffsetMs: 1000);
    }, scale: 2);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('提前 0.2 秒'));
    await tester.tap(find.byTooltip('提前 0.2 秒'));
    await tester.pump();
    await tester.ensureVisible(find.text('确定'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(selected, 1200);
    expect(tester.takeException(), isNull);
  });
}

class _DraftForm extends StatefulWidget {
  const _DraftForm();
  @override
  State<_DraftForm> createState() => _DraftFormState();
}

class _DraftFormState extends State<_DraftForm> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdaptiveSheetBody(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Text('Import / 输入表单'),
          TextField(controller: controller),
          for (var i = 0; i < 10; i++) Text('Form guidance $i'),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Confirm'),
          ),
        ],
      ),
    ),
  );
}
