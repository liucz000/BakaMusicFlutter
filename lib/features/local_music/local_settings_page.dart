import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../ui/shell/workspace_page_scaffold.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../l10n/strings.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import '../../desktop_lyrics/desktop_lyric_preferences.dart';
import '../../desktop_lyrics/desktop_lyric_service.dart';
import '../settings/appearance_preferences.dart';
import '../settings/background_playback_preferences.dart';
import '../settings/player_screen_awake_preference.dart';
import '../settings/player_status_bar_preference.dart';
import '../../player/player_status_bar.dart';
import '../../player/player_screen_awake.dart';
import '../settings/sleep_timer_preference.dart';
import '../settings/audio_mixing_preference.dart';
import '../settings/hpx_preferences.dart';
import '../../services/hpx_settings.dart';
import '../../services/audio_mixing_settings.dart';
import '../settings/bluetooth_lyric_preference.dart';
import '../../services/bluetooth_lyric_service.dart';
import '../../services/background_playback.dart';
import '../settings/workspace_preferences.dart';
import '../settings/about_page.dart';
import '../settings/log_page.dart';
import '../../ui/adaptive/adaptive_page_route.dart';

/// Local settings never instantiate the legacy plugin/download settings owner.
class LocalSettingsPage extends StatefulWidget {
  const LocalSettingsPage({super.key, this.secondary = false});

  final bool secondary;

  @override
  State<LocalSettingsPage> createState() => _LocalSettingsPageState();
}

class _LocalSettingsPageState extends State<LocalSettingsPage> {
  bool _failed = false;
  String? _playbackError;

  @override
  Widget build(BuildContext context) => WorkspacePageScaffold(
    title: tr('设置'),
    subtitle: tr('让音乐更合心意'),
    secondary: widget.secondary,
    topBar: widget.secondary
        ? WallpaperSmallTopAppBar(
            title: tr('设置'),
            navigationIcon: MiuixIconButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Icon(Icons.arrow_back),
            ),
          )
        : null,
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => ListView(
        padding: insets + const EdgeInsets.only(bottom: 32),
        children: [
          const WorkspacePreferences(),
          MiuixSmallTitle(tr('外观')),
          AppearancePreferences(onError: () => setState(() => _failed = true)),
          if (_failed)
            BakaCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(tr('外观设置保存失败')),
              ),
            ),
          if (BackgroundPlayback.supported ||
              PlayerScreenAwakeSettings.supported ||
              PlayerStatusBarSettings.supported ||
              BluetoothLyricService.supported ||
              AudioMixingSettings.supported) ...[
            MiuixSmallTitle(tr('播放')),
            BakaCard(
              insideMargin: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  BackgroundPlaybackPreferences(
                    onOpened: () => setState(() => _playbackError = null),
                    onError: (message) =>
                        setState(() => _playbackError = message),
                  ),
                  if (HpxSettings.supported)
                    HpxPreferences(
                      onError: (message) {
                        if (mounted) setState(() => _playbackError = message);
                      },
                    ),
                  if (BluetoothLyricService.supported)
                    BluetoothLyricPreference(
                      enabled: BluetoothLyricService.instance.enabled,
                      onChanged: (value) async {
                        await BluetoothLyricService.instance.setEnabled(value);
                        if (mounted) setState(() => _playbackError = null);
                      },
                      onError: (_) =>
                          setState(() => _playbackError = tr('设置未保存，请重试')),
                    ),
                  if (AudioMixingSettings.supported)
                    AudioMixingPreference(
                      enabled: AudioMixingSettings.instance.enabled,
                      onChanged: (value) async {
                        await AudioMixingSettings.instance.setEnabled(value);
                        if (mounted) setState(() => _playbackError = null);
                      },
                      onError: () =>
                          setState(() => _playbackError = tr('设置未保存，请重试')),
                    ),
                  if (PlayerScreenAwakeSettings.supported)
                    PlayerScreenAwakePreference(
                      onError: (message) =>
                          setState(() => _playbackError = message),
                    ),
                  if (PlayerStatusBarSettings.supported)
                    PlayerStatusBarPreference(
                      onError: (message) =>
                          setState(() => _playbackError = message),
                    ),
                  if (_playbackError != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_playbackError!),
                    ),
                ],
              ),
            ),
          ],
          const SleepTimerSettingsSection(),
          if (DesktopLyricService.supported) ...[
            MiuixSmallTitle(tr('桌面歌词')),
            const DesktopLyricPreferences(),
          ],
          const SizedBox(height: 16),
          MiuixSmallTitle(tr('关于')),
          BakaCard(
            insideMargin: EdgeInsets.zero,
            child: Column(
              children: [
                const LogPreference(),
                MiuixArrowPreference(
                  title: 'BakaMusic',
                  summary: tr('版本与应用信息'),
                  onClick: () => Navigator.of(context).push(
                    AdaptivePageRoute<void>(
                      settings: const RouteSettings(name: '/about'),
                      builder: (_) => const AboutPage(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
