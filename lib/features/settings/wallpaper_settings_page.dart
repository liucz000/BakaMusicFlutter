import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/wallpaper/wallpaper_settings.dart';
import '../../widgets/baka_card.dart';
import 'wallpaper_preferences.dart';

class WallpaperSettingsPage extends StatelessWidget {
  const WallpaperSettingsPage({super.key, this.settings, this.pickImage});
  final WallpaperSettings? settings;
  final Future<String?> Function()? pickImage;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return ThemeWallpaper(
      settings: settings,
      child: Builder(
        builder: (context) {
          final theme = MiuixTheme.of(context);
          return MiuixScaffold(
            containerColor: Colors.transparent,
            topBar: MiuixSmallTopAppBar(
              title: tr('自定义主题壁纸'),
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
            content: (padding) => AdaptivePageBody(
              padding: padding,
              maxWidth: 720,
              builder: (context, insets) => ListView(
                padding:
                    insets +
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                children: [
                  BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: WallpaperPreferences(
                      settings: settings,
                      pickImage: pickImage,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
