import 'package:audio_service/audio_service.dart';
import 'package:baka_music/services/media_notification.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('artwork headers survive metadata and duration updates', () {
    final item = MediaItem(
      id: 'track',
      title: 'Song',
      artUri: Uri.parse('https://example.test/cover.jpg'),
      artHeaders: kArtworkRequestHeaders,
    );
    final updated = item
        .copyWith(duration: const Duration(seconds: 120))
        .copyWith(title: 'Updated song')
        .copyWith(artUri: Uri.parse('https://example.test/new.jpg'));
    expect(updated.artHeaders, kArtworkRequestHeaders);
    expect(updated.copyWith(artHeaders: {'Referer': 'test'}).artHeaders, {
      'Referer': 'test',
    });
    expect(updated.copyWith(artHeaders: null).artHeaders, isNull);
  });
  test('lyrics notification exposes three distinct states', () {
    final icons = <String>{};
    final labels = <String>{};
    for (final state in DesktopLyricsNotificationState.values) {
      final controls = mediaNotificationControls(
        playing: true,
        favorite: false,
        lyricsState: state,
      );
      icons.add(controls.first.androidIcon);
      labels.add(controls.first.label);
      expect(controls.first.customAction?.name, lyricsNotificationAction);
      expect(controls.length, 5);
    }
    expect(icons.length, 3);
    expect(labels, {'桌面歌词：关闭', '桌面歌词：启用', '桌面歌词：锁定'});
  });
  test(
    'notification order and custom identities survive play/favorite changes',
    () {
      for (final playing in [false, true]) {
        for (final favorite in [false, true]) {
          final controls = mediaNotificationControls(
            playing: playing,
            favorite: favorite,
          );
          expect(controls.map((c) => c.action), [
            MediaAction.custom,
            MediaAction.skipToPrevious,
            playing ? MediaAction.pause : MediaAction.play,
            MediaAction.skipToNext,
            MediaAction.custom,
          ]);
          expect(controls.first.customAction?.name, lyricsNotificationAction);
          expect(controls.first.label, '桌面歌词：关闭');
          expect(controls.last.customAction?.name, favoriteNotificationAction);
          expect(controls.last.label, favorite ? '取消收藏' : '收藏');
          expect(
            controls.last.androidIcon,
            favorite
                ? 'drawable/ic_media_favorite'
                : 'drawable/ic_media_favorite_outline',
          );
        }
      }
    },
  );
}
