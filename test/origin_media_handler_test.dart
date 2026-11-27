import 'package:audio_service/audio_service.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ControlledAudioPlayer audio;
  late BakaAudioHandler handler;
  setUp(() {
    audio = ControlledAudioPlayer();
    audio.loaded.complete(null);
    handler = BakaAudioHandler(audioPlayer: audio);
  });
  tearDown(() async {
    await handler.closeMediaArtwork();
    await audio.dispose();
  });

  test(
    'system queue retains source order and routes IDs without using URLs',
    () async {
      final tracks = [
        Track(providerId: 'local', id: 'a/b', title: 'First'),
        Track(providerId: 'online', id: 2, title: 'Second'),
      ];
      handler.publishSystemQueue(tracks, 1);
      expect(handler.queue.value.map((item) => item.title), [
        'First',
        'Second',
      ]);
      expect(handler.playbackState.value.queueIndex, 1);
      final selected = <int>[];
      handler.onSkipToIndex = (index) async => selected.add(index);
      await handler.playFromMediaId(handler.queue.value.first.id);
      await handler.skipToQueueItem(1);
      await handler.playFromMediaId('stale');
      await handler.skipToQueueItem(9);
      expect(selected, [0, 1]);
      handler.setVideoSuspended(true);
      await handler.skipToQueueItem(0);
      expect(selected, [0, 1]);
    },
  );

  test(
    'OriginOS modes validate targets and video cannot change the music queue',
    () async {
      final modes = <int>[];
      handler.onSetOriginMode = (mode) async => modes.add(mode);
      for (final mode in [1, 2, 3, 0, 4, '2']) {
        await handler.customAction('vivomusicmix.media.action.PLAY_MODE', {
          'vivomusicmix.media.metadata.LOOP_MODE': mode,
        });
      }
      expect(modes, [1, 2, 3]);
      handler.setVideoSuspended(true);
      await handler.customAction('vivomusicmix.media.action.PLAY_MODE', {
        'vivomusicmix.media.metadata.LOOP_MODE': 1,
      });
      expect(modes, [1, 2, 3]);
    },
  );

  test('whole-system lyrics survive artwork updates and clear explicitly', () {
    handler.publishMusicMediaItem(const MediaItem(id: 'song', title: 'Song'));
    handler.setOriginLyric('[00:01.000]Hello');
    handler.publishMusicMediaItem(
      handler.mediaItem.value!.copyWith(album: 'Album'),
    );
    expect(
      handler.mediaItem.value!.extras!['_bakaOriginLyric'],
      '[00:01.000]Hello',
    );
    handler.setOriginLyric(null);
    expect(handler.mediaItem.value!.extras!['_bakaOriginLyric'], '');
  });
}
