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
              'platform': 'test',
              'raw': {'id': i, 'title': 'Song $i'},
            },
        ],
        'index': 2,
      });
      expect(command('move', {'index': 2, 'to': 0})['index'], 0);
      expect(command('next')['index'], 1);
      expect(command('previous', {'positionMs': 4000})['action'], 'seekStart');
      expect(command('previous', {'positionMs': 0})['index'], 0);
      expect(command('repeat')['loopMode'], 'all');
      expect(command('previous')['index'], 3);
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
    final tracks = [Track(platform: 'test', id: 1, title: 'One')];
    expect(
      PlayerQueueSnapshot(tracks: tracks, currentIndex: 0).current?.title,
      'One',
    );
    expect(
      PlayerQueueSnapshot(tracks: tracks, currentIndex: -1).current,
      isNull,
    );
  });
}
