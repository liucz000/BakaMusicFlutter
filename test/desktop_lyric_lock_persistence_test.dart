import 'dart:convert';
import 'dart:io';

import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('notification unlocks first, then toggles off and on', () {
    var settings = const DesktopLyricSettings(
      enabled: true,
      locked: true,
      fontSize: 30,
    );
    for (final enabled in [true, false, true, false]) {
      settings = settings.patch(settings.notificationTapChanges);
      expect(settings.enabled, enabled);
      expect(settings.locked, false);
      expect(settings.fontSize, 30);
      settings = DesktopLyricSettings.fromMap(
        jsonDecode(jsonEncode(settings.toMap())) as Map,
      );
      expect(settings.enabled, enabled);
      expect(settings.locked, false);
    }
  });

  test('notification enables a closed overlay without a stale lock', () {
    for (final locked in [false, true]) {
      final settings = DesktopLyricSettings(locked: locked);
      final next = settings.patch(settings.notificationTapChanges);
      expect(next.enabled, true);
      expect(next.locked, false);
    }
  });

  for (final enabled in [false, true]) {
    for (final locked in [false, true]) {
      test(
        'stored lock survives reload: enabled=$enabled locked=$locked',
        () async {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final settings = DesktopLyricSettings(
            enabled: enabled,
            locked: locked,
          );
          await prefs.setString(
            'desktopLyrics.v1',
            jsonEncode(settings.toMap()),
          );
          await prefs.reload();

          final restored = DesktopLyricSettings.fromMap(
            jsonDecode(prefs.getString('desktopLyrics.v1')!) as Map,
          );
          expect(restored.enabled, enabled);
          expect(restored.locked, locked);
          expect(restored.patch({'fontSize': 28}).locked, locked);
          expect(restored.patch({'enabled': !enabled}).locked, locked);
          expect(restored.patch({'locked': false}).locked, false);
        },
      );
    }
  }

  test('startup does not override persisted lock state', () {
    // The Android-only service needs the real audio engine to initialize.
    // Guard its startup path separately from the preference round-trip above.
    final source = File('lib/desktop_lyrics/desktop_lyric_service.dart')
        .readAsStringSync();
    final startup = source.substring(
      source.indexOf('Future<void> initialize()'),
      source.indexOf('Future<void> update('),
    );
    expect(startup, contains('DesktopLyricSettings.fromMap('));
    expect(startup, isNot(contains("'locked': false")));
  });
}
