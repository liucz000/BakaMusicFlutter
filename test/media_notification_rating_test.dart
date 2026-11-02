import 'package:audio_service/audio_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/media_notification.dart';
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
    handler.publishMusicMediaItem(const MediaItem(id: 'song', title: 'Song'));
  });
  tearDown(() async {
    await handler.closeMediaArtwork();
    await audio.dispose();
  });

  test(
    'heart commands set a target state and preserve custom toggle',
    () async {
      final requested = <bool>[];
      handler.onSetFavorite = (value) async {
        requested.add(value);
        handler.setFavorite(value);
      };
      var toggles = 0;
      handler.onToggleFavorite = () async {
        toggles++;
      };
      handler.refreshLocalizedControls();
      expect(
        handler.playbackState.value.systemActions,
        contains(MediaAction.setRating),
      );
      await handler.setRating(const Rating.newHeartRating(true));
      await handler.setRating(const Rating.newHeartRating(true));
      expect(handler.mediaItem.value!.rating!.hasHeart(), isTrue);
      await handler.setRating(const Rating.newHeartRating(false));
      expect(requested, [true, true, false]);
      expect(handler.mediaItem.value!.rating!.hasHeart(), isFalse);
      await handler.customAction(favoriteNotificationAction);
      expect(toggles, 1);
    },
  );

  test(
    'unsupported, unrated and video ratings do not change favorites',
    () async {
      final requested = <bool>[];
      handler.onSetFavorite = (value) async {
        requested.add(value);
      };
      await handler.setRating(const Rating.newUnratedRating(RatingStyle.heart));
      await handler.setRating(const Rating.newThumbRating(true));
      handler.setVideoSuspended(true);
      handler.setFavorite(true);
      await handler.setRating(const Rating.newHeartRating(false));
      expect(requested, isEmpty);
      handler.setVideoSuspended(false);
      expect(handler.mediaItem.value!.rating!.hasHeart(), isTrue);
    },
  );

  test('new metadata and later edits keep the published favorite state', () {
    handler.setFavorite(true);
    handler.publishMusicMediaItem(const MediaItem(id: 'next', title: 'Next'));
    expect(handler.mediaItem.value!.rating!.hasHeart(), isTrue);
    handler.publishMusicMediaItem(
      handler.mediaItem.value!.copyWith(title: 'Lyric'),
    );
    expect(handler.mediaItem.value!.rating!.hasHeart(), isTrue);
  });

  test(
    'system queue modes use targets and publish authoritative snapshots',
    () async {
      final repeats = <AudioServiceRepeatMode>[];
      final shuffles = <AudioServiceShuffleMode>[];
      handler.onSetRepeatMode = (mode) async => repeats.add(mode);
      handler.onSetShuffleMode = (mode) async => shuffles.add(mode);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      expect(repeats, [AudioServiceRepeatMode.one, AudioServiceRepeatMode.one]);
      expect(shuffles, [AudioServiceShuffleMode.all]);
      handler.publishQueueModes(repeat: BakaLoopMode.one, shuffle: true);
      handler.refreshLocalizedControls();
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.one,
      );
      expect(
        handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.all,
      );
      await handler.setRepeatMode(AudioServiceRepeatMode.group);
      handler.setVideoSuspended(true);
      await handler.setShuffleMode(AudioServiceShuffleMode.none);
      expect(repeats, hasLength(2));
      expect(shuffles, hasLength(1));
    },
  );
}
