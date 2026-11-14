import 'package:baka_music/player/player_appearance_settings.dart';
import 'package:baka_music/player/lyric_display_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'PV style persists without changing lyric or background preferences',
    () async {
      SharedPreferences.setMockInitialValues({
        PlayerAppearanceSettings.preferenceKey: 'coverSoft',
        LyricDisplayOptions.key: '{"size":30}',
      });
      final settings = PlayerCoverSettings();
      await settings.setCover(PlayerCoverStyle.realtimePv);
      final restored = PlayerCoverSettings();
      await restored.initialize();
      expect(restored.value, PlayerCoverStyle.realtimePv);
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getString(PlayerAppearanceSettings.preferenceKey),
        'coverSoft',
      );
      expect(preferences.getString(LyricDisplayOptions.key), '{"size":30}');
      restored.dispose();
      settings.dispose();
    },
  );

  test(
    'cover defaults to classic without changing saved background or lyrics',
    () async {
      SharedPreferences.setMockInitialValues({
        PlayerAppearanceSettings.preferenceKey: 'coverSoft',
        LyricDisplayOptions.key: '{"size":30}',
      });
      final settings = PlayerCoverSettings();
      await settings.initialize();
      expect(settings.value, PlayerCoverStyle.classic);
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey(PlayerCoverSettings.preferenceKey), false);
      expect(
        preferences.getString(PlayerAppearanceSettings.preferenceKey),
        'coverSoft',
      );
      expect(preferences.getString(LyricDisplayOptions.key), '{"size":30}');
      settings.dispose();
    },
  );

  test('cover selections persist independently and concurrent writes keep their order', () async {
    SharedPreferences.setMockInitialValues({
      PlayerAppearanceSettings.preferenceKey: 'flowing',
      LyricDisplayOptions.key: '{"size":30}',
      PlayerCoverSettings.preferenceKey: 'immersive',
    });
    final settings = PlayerCoverSettings();
    await Future.wait([
      settings.initialize(),
      settings.setCover(PlayerCoverStyle.classic),
      settings.setCover(PlayerCoverStyle.immersive),
    ]);
    final restored = PlayerCoverSettings();
    await restored.initialize();
    expect(restored.value, PlayerCoverStyle.immersive);
    await settings.setCover(PlayerCoverStyle.classic);
    final classic = PlayerCoverSettings();
    await classic.initialize();
    expect(classic.value, PlayerCoverStyle.classic);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.getString(PlayerAppearanceSettings.preferenceKey),
      'flowing',
    );
    expect(preferences.getString(LyricDisplayOptions.key), '{"size":30}');
    restored.dispose();
    classic.dispose();
    settings.dispose();
  });

  test(
    'unknown cover preferences fall back without destroying stored values',
    () async {
      for (final stored in ['future-style', 42]) {
        SharedPreferences.setMockInitialValues({
          PlayerCoverSettings.preferenceKey: stored,
        });
        final settings = PlayerCoverSettings();
        await settings.initialize();
        expect(settings.value, PlayerCoverStyle.classic);
        expect(
          (await SharedPreferences.getInstance()).get(
            PlayerCoverSettings.preferenceKey,
          ),
          stored,
        );
        settings.dispose();
      }
    },
  );

  test('default retains the shipped flowing background without writing preferences', () async {
    final settings = PlayerAppearanceSettings();
    await settings.initialize();
    expect(settings.value, PlayerBackgroundStyle.flowing);
    final preferences = await SharedPreferences.getInstance();
    expect(
      preferences.containsKey(PlayerAppearanceSettings.preferenceKey),
      false,
    );
    settings.dispose();
  });

  test(
    'both styles persist globally and leave lyric preferences untouched',
    () async {
      SharedPreferences.setMockInitialValues({
        LyricDisplayOptions.key: '{"size":30}',
      });
      final settings = PlayerAppearanceSettings();
      for (final style in [
        PlayerBackgroundStyle.coverSoft,
        PlayerBackgroundStyle.flowing,
      ]) {
        await settings.setBackground(style);
        final reopened = PlayerAppearanceSettings();
        await reopened.initialize();
        expect(reopened.value, style);
        expect(
          (await SharedPreferences.getInstance()).getString(
            LyricDisplayOptions.key,
          ),
          '{"size":30}',
        );
        reopened.dispose();
      }
      settings.dispose();
    },
  );

  test('initialization cannot overwrite a concurrent selection', () async {
    SharedPreferences.setMockInitialValues({
      PlayerAppearanceSettings.preferenceKey: 'coverSoft',
    });
    final settings = PlayerAppearanceSettings();
    await Future.wait([
      settings.initialize(),
      settings.setBackground(PlayerBackgroundStyle.flowing),
    ]);
    final reopened = PlayerAppearanceSettings();
    await reopened.initialize();
    expect(reopened.value, PlayerBackgroundStyle.flowing);
    reopened.dispose();
    settings.dispose();
  });

  test('rapid selections commit in order', () async {
    final settings = PlayerAppearanceSettings();
    await Future.wait([
      settings.setBackground(PlayerBackgroundStyle.coverSoft),
      settings.setBackground(PlayerBackgroundStyle.flowing),
      settings.setBackground(PlayerBackgroundStyle.coverSoft),
    ]);
    expect(settings.value, PlayerBackgroundStyle.coverSoft);
    expect(
      (await SharedPreferences.getInstance()).getString(
        PlayerAppearanceSettings.preferenceKey,
      ),
      'coverSoft',
    );
    settings.dispose();
  });

  test(
    'unknown and malformed preferences fall back without destroying saved data',
    () async {
      for (final stored in ['future-style', 42]) {
        SharedPreferences.setMockInitialValues({
          PlayerAppearanceSettings.preferenceKey: stored,
        });
        final settings = PlayerAppearanceSettings();
        await settings.initialize();
        expect(settings.value, PlayerBackgroundStyle.flowing);
        expect(
          (await SharedPreferences.getInstance()).get(
            PlayerAppearanceSettings.preferenceKey,
          ),
          stored,
        );
        settings.dispose();
      }
    },
  );
}
