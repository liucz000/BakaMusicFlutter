import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/settings/audio_mixing_preference.dart';
import 'package:baka_music/features/settings/bluetooth_lyric_preference.dart';
import 'package:baka_music/features/settings/player_screen_awake_preference.dart';
import 'package:baka_music/features/settings/player_status_bar_preference.dart';
import 'package:baka_music/features/settings/settings_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/bluetooth_lyric_service.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

class _HeldDownloadPreferences extends InMemorySharedPreferencesStore {
  _HeldDownloadPreferences(super.data) : super.withData();
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.download.embeddedLyrics.v1') {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ControlledAudioPlayer audio;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'baka-playback-settings-',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final bridge = await RustBridge.ensure({});
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    PlayerService.init(BakaAudioHandler(audioPlayer: audio), bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
  });

  tearDownAll(() async {
    await DownloadService.instance.closeForTesting();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    await directory.delete(recursive: true);
  });

  test(
    'bluetooth lyrics default on and persist explicit toggle choices',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final service = BluetoothLyricService.instance;
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(BluetoothLyricService.preferenceKey), isFalse);
      expect(service.enabled.value, isTrue);
      await service.initialize();
      addTearDown(() => service.setEnabled(false));
      expect(service.enabled.value, isTrue);
      // A default is not an explicit saved choice.
      expect(prefs.containsKey(BluetoothLyricService.preferenceKey), isFalse);
      for (final value in [false, true, false]) {
        await service.setEnabled(value);
        await prefs.reload();
        expect(prefs.getBool(BluetoothLyricService.preferenceKey), value);
        await service.initialize();
        expect(service.enabled.value, value);
      }
    },
  );

  testWidgets(
    'download controls wait for persisted settings before re-enabling',
    (tester) async {
      final previousLanguage = activeLanguage;
      activeLanguage = 'zh-Hans';
      addTearDown(() => activeLanguage = previousLanguage);
      final previous = SharedPreferencesStorePlatform.instance;
      final store = _HeldDownloadPreferences(await previous.getAll());
      SharedPreferencesStorePlatform.instance = store;
      addTearDown(() {
        if (!store.release.isCompleted) store.release.complete();
        SharedPreferencesStorePlatform.instance = previous;
      });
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
      Finder row(String title) => find.byWidgetPredicate(
        (widget) => widget is MiuixSwitchPreference && widget.title == title,
      );
      final lyrics = row('嵌入歌词');
      await tester.scrollUntilVisible(
        lyrics,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final committed = Completer<void>();
      void changed() {
        if (!DownloadService
                .instance
                .settingsNotifier
                .value
                .postprocess
                .writeLyrics &&
            !committed.isCompleted) {
          committed.complete();
        }
      }

      DownloadService.instance.settingsNotifier.addListener(changed);
      addTearDown(
        () => DownloadService.instance.settingsNotifier.removeListener(changed),
      );
      await tester.tap(lyrics);
      await tester.pump();
      await store.entered.future;
      expect(
        DownloadService.instance.settingsNotifier.value.postprocess.writeLyrics,
        isTrue,
      );
      for (final title in ['写入音乐标签', '嵌入封面', '嵌入歌词', '保存 LRC 歌词文件']) {
        expect(
          tester.widget<MiuixSwitchPreference>(row(title)).enabled,
          isFalse,
        );
      }
      store.release.complete();
      await committed.future;
      await tester.pumpAndSettle();
      expect(tester.widget<MiuixSwitchPreference>(lyrics).value, isFalse);
      expect(tester.widget<MiuixSwitchPreference>(lyrics).enabled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final size in [const Size(320, 640), const Size(840, 400)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'player display switches follow playback switches: $platform $size $brightness',
          (tester) async {
            final previousLanguage = activeLanguage;
            activeLanguage = 'zh-Hans';
            addTearDown(() => activeLanguage = previousLanguage);
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            tester.binding.platformDispatcher.platformBrightnessTestValue =
                brightness;
            addTearDown(
              tester
                  .binding
                  .platformDispatcher
                  .clearPlatformBrightnessTestValue,
            );
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(platform: platform, brightness: brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: const TextScaler.linear(2)),
                    child: child!,
                  ),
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
            final mixing = find.byType(AudioMixingPreference);
            await tester.scrollUntilVisible(
              mixing,
              250,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            final card = find.ancestor(
              of: mixing,
              matching: find.byType(BakaCard),
            );
            expect(card, findsOneWidget);
            final playbackCard = tester.widget<BakaCard>(card);
            expect(playbackCard.insideMargin, EdgeInsets.zero);
            final rows = (playbackCard.child! as Column).children;
            final mixingIndex = rows.indexWhere(
              (row) => row is AudioMixingPreference,
            );
            expect(rows[mixingIndex + 1], isA<PlayerScreenAwakePreference>());
            expect(rows[mixingIndex + 2], isA<PlayerStatusBarPreference>());
            expect(rows.last, isA<PlayerStatusBarPreference>());
            final bluetooth = find.descendant(
              of: card,
              matching: find.byType(BluetoothLyricPreference),
            );
            final autoPlay = find.descendant(
              of: card,
              matching: find.text(tr('软件启动时自动播放歌曲')),
            );
            expect(bluetooth, findsOneWidget);
            expect(autoPlay, findsOneWidget);
            expect(
              tester.getBottomLeft(bluetooth).dy,
              lessThan(tester.getTopLeft(autoPlay).dy),
            );
            expect(
              tester.getBottomLeft(autoPlay).dy,
              lessThan(tester.getTopLeft(mixing).dy),
            );
            expect(tester.takeException(), isNull);
          },
          variant: TargetPlatformVariant.only(platform),
        );
      }
    }
  }
}
