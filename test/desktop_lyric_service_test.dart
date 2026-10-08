import 'dart:convert';
import 'dart:io';

import 'package:baka_music/desktop_lyrics/desktop_lyric_service.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/media_notification.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/data/db/library_db.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both startup entries attach global desktop lyrics before workspace activation', () {
    final source = File('lib/main.dart').readAsStringSync();
    final restore = source.indexOf('await failures.restorePlaybackServices(');
    final desktop = source.indexOf(
      'DesktopLyricService.instance.initialize',
      restore,
    );
    final activation = source.indexOf(
      'await application!.activateStartup()',
      restore,
    );
    expect(desktop, greaterThan(restore));
    expect(desktop, lessThan(activation));
    expect(source.substring(restore, desktop), isNot(contains('return;')));
    final local = File('lib/features/local_music/local_settings_page.dart')
        .readAsStringSync();
    final online = File('lib/features/settings/settings_page.dart')
        .readAsStringSync();
    for (final settings in [local, online]) {
      expect(settings, contains('if (DesktopLyricService.supported)'));
      expect(settings, contains('const DesktopLyricPreferences()'));
    }
  });

  test('real service serializes notification/overlay edits and saves opacity across preference reload', () async {
    SharedPreferences.setMockInitialValues({
      'desktopLyrics.v1': jsonEncode(
        const DesktopLyricSettings(opacity: .21).toMap(),
      ),
    });
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (_) async => null,
    );
    final commands = <MethodCall>[];
    var permission = true;
    messenger.setMockMethodCallHandler(DesktopLyricService.channel, (
      call,
    ) async {
      commands.add(call);
      if (call.method == 'permission') return permission;
      return null;
    });
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final directory = await Directory.systemTemp.createTemp(
      'baka-desktop-lyrics-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    await LibraryService.open();
    final database = await LibraryDb.open();
    addTearDown(() async {
      await database.database.close();
      if (!p.isWithin(
        Directory.systemTemp.absolute.path,
        directory.absolute.path,
      )) {
        throw StateError('unexpected test directory');
      }
      await directory.delete(recursive: true);
    });
    final audio = ControlledAudioPlayer();
    final handler = BakaAudioHandler(audioPlayer: audio);
    PlayerService.init(
      handler,
      await RustBridge.ensureCore(),
      localOnlyRestore: true,
    );
    final service = DesktopLyricService.forTesting();
    final first = service.initialize();
    expect(service.initialize(), same(first));
    await first;
    expect(service.settings.value.opacity, .21);
    expect(handler.onToggleDesktopLyrics, isNotNull);
    await handler.customAction(lyricsNotificationAction);
    expect(service.settings.value.enabled, isTrue);
    expect(commands.any((call) => call.method == 'show'), isTrue);
    await service.update({'locked': true});
    expect(handler.playbackState.value.controls.first.label, '桌面歌词：锁定');
    await handler.customAction(lyricsNotificationAction);
    expect(service.settings.value.locked, isFalse);
    expect(service.settings.value.enabled, isTrue);
    await Future.wait([
      service.update({'opacity': .63}),
      handler.customAction(lyricsNotificationAction),
    ]);
    expect(service.settings.value.enabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final restored = DesktopLyricSettings.fromMap(
      jsonDecode(prefs.getString('desktopLyrics.v1')!) as Map,
    );
    expect(restored.opacity, .63);
    expect(restored.enabled, isFalse);
    expect(restored.locked, isFalse);
    // Editing a disabled overlay is still saved without requesting permission.
    permission = false;
    commands.clear();
    await service.update({'opacity': .48});
    expect(commands.any((call) => call.method == 'requestPermission'), isFalse);
    expect(jsonDecode(prefs.getString('desktopLyrics.v1')!)['opacity'], .48);
    audio.loaded.complete(null);
    await audio.dispose();
  });
}
