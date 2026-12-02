import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native queue drives reorder, traversal, restore and clearing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      Map<String, dynamic> command(
        String name, [
        Map<String, dynamic> args = const {},
      ]) => bridge.playbackQueue({'command': name, ...args});
      command('replace', {
        'tracks': [
          for (var i = 0; i < 4; i++)
            {
              'providerId': 'test',
              'kind': 'music',
              'id': i,
              'title': 'Song $i',
            },
        ],
        'index': 2,
      });
      expect(command('move', {'index': 2, 'to': 0})['index'], 0);
      expect(command('next')['index'], 1);
      final previous = command('previous', {'positionMs': 4000});
      expect(previous['action'], 'play');
      expect(previous['index'], 0);
      expect(command('previous', {'positionMs': 0})['action'], 'seekStart');
      expect(command('repeat')['loopMode'], 'all');
      expect(command('previous', {'positionMs': 120000})['index'], 3);
      expect(command('ended')['index'], 0);
      expect(command('repeat')['loopMode'], 'one');
      expect(command('ended')['action'], 'repeat');
      final shuffled = command('shuffle');
      expect(shuffled['shuffle'], true);
      expect(shuffled['index'], 0);
      expect(command('clear')['action'], 'stop');
      expect(command('snapshot')['tracks'], isEmpty);
      expect(command('ended')['action'], 'none');
    },
  );

  test('queue snapshot exposes current track', () {
    final tracks = [Track(providerId: 'test', id: 1, title: 'One')];
    expect(
      PlayerQueueSnapshot(tracks: tracks, currentIndex: 0).current?.title,
      'One',
    );
    expect(
      PlayerQueueSnapshot(tracks: tracks, currentIndex: -1).current,
      isNull,
    );
  });

  test(
    'unified native play mode preserves current song and wraps all modes',
    () async {
      final bridge = await RustBridge.ensure({});
      bridge.playbackQueue({
        'command': 'restore',
        'tracks': [
          for (var i = 0; i < 4; i++)
            {'providerId': 'test', 'kind': 'music', 'id': i},
        ],
        'index': 2,
        'shuffle': false,
        'loopMode': 'off',
      });
      for (final mode in [
        ('all', false),
        ('one', false),
        ('all', true),
        ('off', false),
      ]) {
        final result = bridge.playbackQueue({'command': 'playMode'});
        expect((result['loopMode'], result['shuffle']), mode);
        expect(result['index'], 2);
        expect(result['action'], 'none');
      }
    },
  );

  test(
    'native removal preserves selection and stops on the last entry',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      Map<String, dynamic> command(String name, [int? index]) =>
          bridge.playbackQueue({'command': name, 'index': ?index});
      bridge.playbackQueue({
        'command': 'replace',
        'tracks': [
          for (var i = 0; i < 3; i++)
            {
              'providerId': 'test',
              'kind': 'music',
              'id': i,
              'title': 'Song $i',
            },
        ],
        'index': 1,
      });
      final beforeCurrent = command('remove', 0);
      expect(beforeCurrent['index'], 0);
      expect(beforeCurrent['action'], 'none');
      expect((beforeCurrent['tracks'] as List).first['id'], 1);
      final current = command('remove', 0);
      expect(current['index'], 0);
      expect(current['action'], 'play');
      expect((current['tracks'] as List).single['id'], 2);
      final last = command('remove', 0);
      expect(last['tracks'], isEmpty);
      expect(last['action'], 'stop');
    },
  );

  test(
    'native queue completion stops while preserving replay and repeat',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      final tracks = [
        {
          'providerId': Track.localProviderId,
          'kind': 'music',
          'id': 'original',
          'assetId': 'asset',
        },
      ];
      Map<String, dynamic> command(String name) =>
          bridge.playbackQueue({'command': name});
      bridge.playbackQueue({
        'command': 'restore',
        'tracks': tracks,
        'loopMode': 'off',
        'shuffle': false,
      });
      final completed = command('ended');
      expect(completed['action'], 'stop');
      expect(completed['resumePositionMs'], 0);
      final retained = command('snapshot');
      expect(retained['tracks'], tracks);
      expect(retained['index'], 0);
      expect(command('next')['action'], 'play');
      expect(command('repeat')['loopMode'], 'all');
      expect(command('ended')['action'], 'play');
      expect(command('repeat')['loopMode'], 'one');
      expect(command('ended')['action'], 'repeat');
    },
  );
}
