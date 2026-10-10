import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import 'player_background_preferences.dart';
import 'player_cover_preferences.dart';

class PlayerAppearancePage extends StatelessWidget {
  const PlayerAppearancePage({super.key});

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ThemeWallpaper(
      child: Builder(
        builder: (context) {
          final theme = MiuixTheme.of(context);
          return MiuixScaffold(
            containerColor: Colors.transparent,
            topBar: WallpaperHeaderBlur(
              child: MiuixSmallTopAppBar(
                title: tr('播放页外观'),
                titlePadding: 72,
                color: WallpaperScope.surface(
                  context,
                  theme.colors.surface,
                  header: true,
                ),
                navigationIcon: IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            content: (padding) => AdaptivePageBody(
              padding: padding,
              maxWidth: 720,
              builder: (context, insets) => SingleChildScrollView(
                padding:
                    insets +
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: const Column(
                  children: [
                    PlayerCoverPreferences(),
                    SizedBox(height: 12),
                    PlayerBackgroundPreferences(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
