import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/audio_effects_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real native settings, reference presets and exchange round trip',
    () async {
      SharedPreferences.setMockInitialValues({});
      expect(
        await rootBundle.loadString('third_party/licenses/AutoEq-MIT.txt'),
        contains('Jaakko Pasanen'),
      );
      final bridge = await RustBridge.ensure({});
      final directory = await Directory.systemTemp.createTemp('baka-effects-');
      final settings = AudioEffectsSettings(
        command: (request) async => Map<String, dynamic>.from(
          await bridge.callEntry('', '__audioEffects', [request]) as Map,
        ),
      );
      try {
        await settings.open(directory.path);
        expect(settings.available.value, isTrue);
        final presets = await settings.presets();
        expect(presets.where((p) => p['category'] == 'builtin'), hasLength(30));
        expect(presets.where((p) => p['category'] == 'autoeq'), hasLength(8));
        await settings.selectPreset('builtin.clear_vocals');
        expect(settings.preferences.value['equalizerEnabled'], isTrue);
        expect(settings.preferences.value['preampDb'], -4.5);
        expect(settings.preferences.value['bands'], hasLength(5));
        final sourceBands = settings.preferences.value['bands'];
        final exported = await settings.exportPreset('autoeq');
        expect(exported, contains('Preamp: -4.5 dB'));
        await settings.importPreset('My headphones', exported);
        expect(settings.preferences.value['bands'], sourceBands);
        expect(
          (await settings.presets()).where((p) => p['category'] == 'imported'),
          hasLength(1),
        );
        final before = settings.preferences.value;
        await expectLater(
          settings.importPreset('Broken', '$exported\nFilter 8: invalid'),
          throwsA(anything),
        );
        expect(settings.preferences.value, before);
        final response = await settings.response();
        expect(response.length, greaterThan(100));
        expect(
          response.every((p) => p.length == 2 && p.every((v) => v.isFinite)),
          isTrue,
        );
        await settings.change('postampDb', -2.5);
        final json = await settings.exportPreset('json');
        await settings.importPreset('Restored', json);
        expect(settings.preferences.value['postampDb'], -2.5);
        await settings.change('equalizerEnabled', false);
        expect((await settings.response()).every((p) => p[1] == 0), isTrue);
      } finally {
        settings.preferences.dispose();
        settings.available.dispose();
        await directory.delete(recursive: true);
      }
    },
  );
}
