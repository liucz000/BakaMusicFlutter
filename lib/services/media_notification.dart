import 'package:audio_service/audio_service.dart';

const lyricsNotificationAction = 'desktopLyrics';
const favoriteNotificationAction = 'toggleFavorite';

enum DesktopLyricsNotificationState { off, enabled, locked }

List<MediaControl> mediaNotificationControls({
  required bool playing,
  required bool favorite,
  DesktopLyricsNotificationState lyricsState =
      DesktopLyricsNotificationState.off,
}) => [
  MediaControl(
    androidIcon: switch (lyricsState) {
      DesktopLyricsNotificationState.off => 'drawable/ic_media_lyrics',
      DesktopLyricsNotificationState.enabled =>
        'drawable/ic_media_lyrics_enabled',
      DesktopLyricsNotificationState.locked =>
        'drawable/ic_media_lyrics_locked',
    },
    label: switch (lyricsState) {
      DesktopLyricsNotificationState.off => '桌面歌词：关闭',
      DesktopLyricsNotificationState.enabled => '桌面歌词：启用',
      DesktopLyricsNotificationState.locked => '桌面歌词：锁定',
    },
    action: MediaAction.custom,
    customAction: const CustomMediaAction(name: lyricsNotificationAction),
  ),
  MediaControl.skipToPrevious,
  playing ? MediaControl.pause : MediaControl.play,
  MediaControl.skipToNext,
  MediaControl(
    androidIcon: favorite
        ? 'drawable/ic_media_favorite'
        : 'drawable/ic_media_favorite_outline',
    label: favorite ? '取消收藏' : '收藏',
    action: MediaAction.custom,
    customAction: const CustomMediaAction(name: favoriteNotificationAction),
  ),
];
