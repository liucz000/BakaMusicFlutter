import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../ui/shell/workspace_page_scaffold.dart';
import '../../l10n/strings.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import '../settings/appearance_preferences.dart';
import '../settings/background_playback_preferences.dart';
import '../../services/background_playback.dart';
import '../settings/workspace_preferences.dart';
import '../settings/about_page.dart';
import '../../ui/adaptive/adaptive_page_route.dart';

/// Local settings never instantiate the legacy plugin/download settings owner.
class LocalSettingsPage extends StatefulWidget {
  const LocalSettingsPage({super.key, required this.onOpenLibrary});
  final VoidCallback onOpenLibrary;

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
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => ListView(
        padding: insets + const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          BakaCard(
            child: MiuixArrowPreference(
              title: tr('曲库与文件'),
              summary: tr('音乐目录、扫描与来源状态'),
              onClick: widget.onOpenLibrary,
            ),
          ),
          const SizedBox(height: 16),
          const WorkspacePreferences(),
          if (BackgroundPlayback.supported) ...[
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
                  if (_playbackError != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_playbackError!),
                    ),
                ],
              ),
            ),
          ],
          MiuixSmallTitle(tr('外观')),
          AppearancePreferences(onError: () => setState(() => _failed = true)),
          if (_failed)
            BakaCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(tr('外观设置保存失败')),
              ),
            ),
          const SizedBox(height: 16),
          MiuixSmallTitle(tr('关于')),
          BakaCard(
            insideMargin: EdgeInsets.zero,
            child: MiuixArrowPreference(
              title: 'BakaMusic',
              summary: tr('版本与应用信息'),
              onClick: () => Navigator.of(context).push(
                AdaptivePageRoute<void>(
                  settings: const RouteSettings(name: '/about'),
                  builder: (_) => const AboutPage(),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
