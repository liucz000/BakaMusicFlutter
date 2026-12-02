import 'dart:async';
import 'dart:convert';

import 'package:baka_music/player/player_visualization_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _ControlledStore extends InMemorySharedPreferencesStore {
  _ControlledStore() : super.empty();
  Completer<bool>? hold;
  bool fail = false;
  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (hold != null && !await hold!.future) return false;
    if (fail) return false;
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'default preserves existing wave and does not write on restore',
    () async {
      final settings = PlayerVisualizationSettings();
      await settings.initialize();
      expect(settings.value, const PlayerVisualizationOptions());
      expect(settings.value.opacity, 100);
      expect(
        (await SharedPreferences.getInstance()).containsKey(
          PlayerVisualizationSettings.preferenceKey,
        ),
        isFalse,
      );
      settings.dispose();
    },
  );

  test(
    'restores all styles, clamps numbers, preserves unrelated preferences',
    () async {
      for (final style in PlayerVisualizationStyle.values) {
        SharedPreferences.setMockInitialValues({
          'unrelated': 'keep',
          PlayerVisualizationSettings.preferenceKey: jsonEncode({
            'version': 1,
            'style': style.name,
            'rainbow': true,
            'height': 999,
            'blur': -10,
            'opacity': 1,
          }),
        });
        final settings = PlayerVisualizationSettings();
        await settings.initialize();
        expect(
          settings.value,
          PlayerVisualizationOptions(style: style, height: 200, opacity: 20),
        );
        expect(
          (await SharedPreferences.getInstance()).getString('unrelated'),
          'keep',
        );
        settings.dispose();
      }
    },
  );

  test(
    'legacy blur survives while retired rainbow is omitted on next save',
    () async {
      final stored = jsonEncode({
        'version': 1,
        'style': 'segmented',
        'rainbow': true,
        'height': 135,
        'blur': 40,
        'opacity': 65,
      });
      SharedPreferences.setMockInitialValues({
        PlayerVisualizationSettings.preferenceKey: stored,
      });
      final settings = PlayerVisualizationSettings();
      await settings.initialize();
      expect(
        settings.value,
        const PlayerVisualizationOptions(
          style: PlayerVisualizationStyle.segmented,
          height: 135,
          blurEnabled: true,
          blur: 40,
          opacity: 65,
        ),
      );
      final preferences = await SharedPreferences.getInstance();
      expect(
        preferences.getString(PlayerVisualizationSettings.preferenceKey),
        stored,
      );
      await settings.update(settings.value.copyWith(opacity: 70));
      expect(
        jsonDecode(
          preferences.getString(PlayerVisualizationSettings.preferenceKey)!,
        ),
        {
          'version': 1,
          'style': 'segmented',
          'height': 135,
          'blurEnabled': true,
          'blur': 40,
          'opacity': 70,
        },
      );
      settings.dispose();
    },
  );

  test(
    'explicit blur disable preserves strength across restore and save',
    () async {
      SharedPreferences.setMockInitialValues({
        PlayerVisualizationSettings.preferenceKey: jsonEncode({
          'version': 1,
          'style': 'wave',
          'blurEnabled': false,
          'blur': 18,
        }),
      });
      final settings = PlayerVisualizationSettings();
      await settings.initialize();
      expect(settings.value.blurEnabled, isFalse);
      expect(settings.value.blur, 18);
      await settings.update(settings.value.copyWith(blurEnabled: true));
      final restored = PlayerVisualizationSettings();
      await restored.initialize();
      expect(restored.value.blurEnabled, isTrue);
      expect(restored.value.blur, 18);
      expect(const PlayerVisualizationOptions(blur: 80).blur, 40);
      expect(const PlayerVisualizationOptions(blur: -1).blur, 0);
      settings.dispose();
      restored.dispose();
    },
  );

  test(
    'invalid or future storage safely defaults without overwriting',
    () async {
      for (final stored in [
        'bad json',
        '[]',
        '{"version":2,"style":"off"}',
        '{"version":1,"style":"unknown","height":"bad"}',
      ]) {
        SharedPreferences.setMockInitialValues({
          PlayerVisualizationSettings.preferenceKey: stored,
        });
        final settings = PlayerVisualizationSettings();
        await settings.initialize();
        expect(settings.value, const PlayerVisualizationOptions());
        expect(
          (await SharedPreferences.getInstance()).getString(
            PlayerVisualizationSettings.preferenceKey,
          ),
          stored,
        );
        settings.dispose();
      }
    },
  );

  test('concurrent writes publish after durable completion and restore final choice', () async {
    final settings = PlayerVisualizationSettings();
    final preferences = await SharedPreferences.getInstance();
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _ControlledStore()..hold = Completer<bool>();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    await settings.initialize();
    final first = settings.update(
      const PlayerVisualizationOptions(style: PlayerVisualizationStyle.bars),
    );
    final last = settings.update(
      const PlayerVisualizationOptions(
        style: PlayerVisualizationStyle.ripple,
        height: 125,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(settings.value.style, PlayerVisualizationStyle.wave);
    store.hold!.complete(true);
    await Future.wait([first, last]);
    final restored = PlayerVisualizationSettings();
    await restored.initialize();
    expect(restored.value, settings.value);
    expect(restored.value.style, PlayerVisualizationStyle.ripple);
    expect(
      jsonDecode(
        preferences.getString(PlayerVisualizationSettings.preferenceKey)!,
      ),
      {
        'version': 1,
        'style': 'ripple',
        'height': 125,
        'blurEnabled': false,
        'blur': 0,
        'opacity': 100,
      },
    );
    settings.dispose();
    restored.dispose();
  });

  test('failed save leaves committed value and permits retry', () async {
    final settings = PlayerVisualizationSettings();
    await settings.initialize();
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _ControlledStore()..fail = true;
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    const next = PlayerVisualizationOptions(
      style: PlayerVisualizationStyle.off,
    );
    await expectLater(settings.update(next), throwsStateError);
    expect(settings.value.style, PlayerVisualizationStyle.wave);
    expect(
      (await SharedPreferences.getInstance()).containsKey(
        PlayerVisualizationSettings.preferenceKey,
      ),
      isFalse,
    );
    store.fail = false;
    await settings.update(next);
    expect(settings.value, next);
    settings.dispose();
  });
}
