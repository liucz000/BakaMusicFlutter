import 'dart:async';

import 'package:baka_music/services/audio_effects_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'serial durable updates merge and only initial activation reloads',
    () async {
      var prefs = <String, dynamic>{'equalizerEnabled': false, 'preampDb': 0};
      final gate = Completer<void>();
      var writes = 0;
      final settings = AudioEffectsSettings(
        command: (request) async {
          if (request['op'] == 'set') {
            if (++writes == 1) await gate.future;
            prefs = Map<String, dynamic>.from(request['preferences'] as Map);
          }
          return {'preferences': prefs};
        },
      );
      await settings.open('test');
      var reloads = 0;
      settings.onApplied = () async {
        reloads++;
      };
      final first = settings.change('equalizerEnabled', true);
      final second = settings.change('preampDb', -3);
      await Future<void>.delayed(Duration.zero);
      expect(writes, 1);
      expect(settings.preferences.value['equalizerEnabled'], false);
      gate.complete();
      await Future.wait([first, second]);
      expect(prefs['equalizerEnabled'], true);
      expect(prefs['preampDb'], -3);
      expect(reloads, 1);
    },
  );

  test('failed persistence does not publish and queue recovers', () async {
    var fail = true;
    final settings = AudioEffectsSettings(
      command: (request) async {
        if (request['op'] == 'set' && fail) throw StateError('disk');
        return {
          'preferences': request['preferences'] ?? {'equalizerEnabled': false},
        };
      },
    );
    await settings.open('test');
    await expectLater(
      settings.change('equalizerEnabled', true),
      throwsStateError,
    );
    expect(settings.preferences.value['equalizerEnabled'], false);
    fail = false;
    await settings.change('equalizerEnabled', true);
    expect(settings.preferences.value['equalizerEnabled'], true);
  });

  test('oversized import is rejected before native admission', () async {
    var commands = 0;
    final settings = AudioEffectsSettings(
      command: (_) async {
        commands++;
        return {};
      },
    );
    await expectLater(
      settings.importPreset('bad', '中' * 22000),
      throwsFormatException,
    );
    expect(commands, 0);
  });

  test('failed activation is retried on the next durable change', () async {
    final settings = AudioEffectsSettings(
      command: (request) async => {
        'preferences': request['preferences'] ?? {'equalizerEnabled': false},
      },
    );
    await settings.open('test');
    var attempts = 0;
    settings.onApplied = () async {
      if (++attempts == 1) throw StateError('route');
    };
    await expectLater(
      settings.change('equalizerEnabled', true),
      throwsStateError,
    );
    await settings.change('preampDb', -2);
    expect(attempts, 2);
    await settings.change('preampDb', -3);
    expect(attempts, 2);
  });
}
