import 'package:baka_music/l10n/strings.dart';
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
      DesktopLyricsNotificationState.off => tr("桌面歌词：关闭"),
      DesktopLyricsNotificationState.enabled => tr("桌面歌词：启用"),
      DesktopLyricsNotificationState.locked => tr("桌面歌词：锁定"),
    },
    action: MediaAction.custom,
    customAction: const CustomMediaAction(name: lyricsNotificationAction),
  ),
  MediaControl.skipToPrevious.copyWith(label: tr('上一首')),
  playing
      ? MediaControl.pause.copyWith(label: tr('暂停'))
      : MediaControl.play.copyWith(label: tr('播放')),
  MediaControl.skipToNext.copyWith(label: tr('下一首')),
  MediaControl(
    androidIcon: favorite
        ? 'drawable/ic_media_favorite'
        : 'drawable/ic_media_favorite_outline',
    label: favorite ? tr("取消收藏") : tr("收藏"),
    action: MediaAction.custom,
    customAction: const CustomMediaAction(name: favoriteNotificationAction),
  ),
];
