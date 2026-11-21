import 'package:baka_music/services/hpx_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('restore and serialized changes retain all controls', () async {
    var saved = <String, dynamic>{
      'enabled': true,
      'mode': 'front',
      'headphones': 'onEar',
    };
    final settings = HpxSettings(
      command: (request) async {
        if (request['op'] == 'set') {
          saved = Map<String, dynamic>.from(request['preferences'] as Map);
        }
        return {'preferences': saved, 'restoreError': false};
      },
    );
    var reloads = 0;
    settings.onApplied = () async {
      reloads++;
    };
    await settings.open('native-owned-directory');
    expect(settings.preferences.value['mode'], 'front');
    await Future.wait([
      settings.change('mode', 'wide'),
      settings.change('headphones', 'overEar'),
    ]);
    expect(saved, {'enabled': true, 'mode': 'wide', 'headphones': 'overEar'});
    expect(reloads, 2);
  });

  test(
    'failed persistence retains UI state and next write can succeed',
    () async {
      var fail = true;
      final settings = HpxSettings(
        command: (request) async {
          if (request['op'] == 'set' && fail) throw StateError('storage');
          return {
            'preferences':
                request['preferences'] ??
                {'enabled': false, 'mode': 'default', 'headphones': 'earbuds'},
          };
        },
      );
      await settings.open('native-owned-directory');
      await expectLater(settings.change('enabled', true), throwsStateError);
      expect(settings.preferences.value['enabled'], false);
      fail = false;
      await settings.change('enabled', true);
      expect(settings.preferences.value['enabled'], true);
    },
  );
}
