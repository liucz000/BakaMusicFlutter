import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/settings/quality_preference.dart';
import 'package:baka_music/features/settings/settings_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/quality_abbreviation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('short labels cover all quality choices without duplicates', () {
    expect(
      QualityPreference.shortLabels.keys,
      QualityResolver.qualityChoices.keys,
    );
    expect(QualityPreference.shortLabels.values.toSet().length, 14);
    final keys = QualityResolver.qualityChoices.keys.toList();
    expect(keys.take(4), ['master', 'atmos_pro', 'atmos_plus', 'atmos']);
    expect(keys[keys.indexOf('dolby') + 1], 'dts');
  });

  test('spatial audio badges use two distinct uppercase letters', () {
    const badges = {'atmos': 'AT', 'atmos_plus': 'AP', 'atmos_pro': 'PR'};
    for (final entry in badges.entries) {
      expect(qualityAbbreviation(entry.key), entry.value);
      expect(qualityAbbreviation(entry.key.toUpperCase()), entry.value);
      expect(entry.value, matches(RegExp(r'^[A-Z]{2}$')));
    }
    expect(badges.values.toSet(), hasLength(3));
  });

  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    testWidgets('compact row and full-name selection in $language', (
      tester,
    ) async {
      activeLanguage = language;
      addTearDown(() => activeLanguage = 'zh-Hans');
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var quality = 'master';
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: MiuixScaffold(
              content: (padding) => Padding(
                padding: padding + const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: StatefulBuilder(
                      builder: (context, setState) => QualityPreference(
                        quality: quality,
                        onChanged: (value) => setState(() => quality = value),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Master'), findsOneWidget);
      expect(
        find.text(QualityResolver.qualityChoices['master']!),
        findsNothing,
      );
      expect(find.text(tr('不可用时自动降级')), findsOneWidget);
      await tester.tap(find.text(tr('音质偏好')));
      await tester.pumpAndSettle();
      expect(
        find.text(QualityResolver.qualityChoices['master']!),
        findsOneWidget,
      );
      await tester.tap(find.text(QualityResolver.qualityChoices['dts']!));
      await tester.pumpAndSettle();
      expect(quality, 'dts');
      expect(find.text('DTS:X'), findsOneWidget);
      expect(find.text(QualityResolver.qualityChoices['dts']!), findsNothing);
      for (final key in ['atmos_pro', 'atmos_plus', 'atmos']) {
        await tester.tap(find.text(tr('音质偏好')));
        await tester.pumpAndSettle();
        final label = QualityResolver.qualityChoices[key]!;
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(quality, key);
        expect(find.text(QualityPreference.shortLabels[key]!), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  group('default download quality setting', () {
    late Directory directory;
    late ControlledAudioPlayer audio;
    late DownloadService downloads;

    setUpAll(() async {
      directory = await Directory.systemTemp.createTemp(
        'baka-download-quality-setting-',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => directory.path,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.ryanheise.audio_session'),
            (_) async => null,
          );
      SharedPreferences.setMockInitialValues({
        'download.directory': '${directory.path}/downloads',
        'download.preferredQuality': '320k',
      });
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await databaseFactory.setDatabasesPath(directory.path);
      await LibraryService.open();
      final bridge = await RustBridge.ensure({});
      audio = ControlledAudioPlayer()
        ..loaded.complete(const Duration(minutes: 3));
      PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
      downloads = await DownloadService.open(QualityResolver(bridge), bridge);
    });

    tearDownAll(() async {
      await downloads.closeForTesting();
      await audio.dispose();
      await (await LibraryDb.open()).database.close();
      for (final channel in [
        'plugins.flutter.io/path_provider',
        'com.ryanheise.audio_session',
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(MethodChannel(channel), null);
      }
      await directory.delete(recursive: true);
    });

    testWidgets(
      'saves inside the shared download card independently of playback',
      (tester) async {
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: MiuixScaffold(
                content: (padding) => SettingsPage(
                  padding: padding,
                  snackbarHost: MiuixSnackbarHostState(),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final setting = find.byWidgetPredicate(
          (widget) =>
              widget is MiuixOverlayDropdownPreference &&
              widget.title == tr('默认下载音质'),
        );
        await tester.scrollUntilVisible(
          setting,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final card = find.ancestor(
          of: setting,
          matching: find.byType(BakaCard),
        );
        expect(card, findsOneWidget);
        final downloadCard = tester.widget<BakaCard>(card);
        expect(downloadCard.insideMargin, EdgeInsets.zero);
        expect(
          find.descendant(
            of: card,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ValueListenableBuilder<List<DownloadTask>> &&
                  identical(widget.valueListenable, downloads.tasksNotifier),
            ),
          ),
          findsOneWidget,
        );
        final keys = QualityResolver.qualityChoices.keys.toList();
        expect(
          tester.widget<MiuixOverlayDropdownPreference>(setting).selectedIndex,
          keys.indexOf('320k'),
        );
        final playbackQuality =
            PlayerService.instance.preferredQualityNotifier.value;
        await tester.tap(setting);
        await tester.pumpAndSettle();
        final choice = find.text(QualityResolver.qualityChoices['192k']!).last;
        await tester.ensureVisible(choice);
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(downloads.settingsNotifier.value.preferredQuality, '192k');
        final preferences = await SharedPreferences.getInstance();
        await preferences.reload();
        expect(preferences.getString('download.preferredQuality'), '192k');
        expect(
          tester.widget<MiuixOverlayDropdownPreference>(setting).selectedIndex,
          keys.indexOf('192k'),
        );
        expect(
          PlayerService.instance.preferredQualityNotifier.value,
          playbackQuality,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
