import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/branding/app_icon_desktop.dart';
import '../../ui/branding/app_icon_settings.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/wallpaper/wallpaper_settings.dart';
import '../../widgets/baka_card.dart';
import 'app_icon_preferences.dart';
import 'wallpaper_preferences.dart';

/// One secondary page, three independent settings cards. Selecting/copying an
/// image changes only that card's destination, never the other two features.
class AppearanceCustomizationPage extends StatefulWidget {
  const AppearanceCustomizationPage({
    super.key,
    this.startupSettings,
    this.desktopSettings,
    this.wallpaperSettings,
    this.pickIcon,
    this.pickWallpaper,
    this.desktop,
  });

  final AppIconSettings? startupSettings;
  final AppIconSettings? desktopSettings;
  final WallpaperSettings? wallpaperSettings;
  final Future<String?> Function(AppIconTarget)? pickIcon;
  final Future<String?> Function()? pickWallpaper;
  final AppIconDesktop? desktop;

  @override
  State<AppearanceCustomizationPage> createState() =>
      _AppearanceCustomizationPageState();
}

class _AppearanceCustomizationPageState
    extends State<AppearanceCustomizationPage> {
  final _snackbar = MiuixSnackbarHostState();

  @override
  void dispose() {
    _snackbar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final startup = widget.startupSettings ?? AppIconSettings.instance;
    final homeIcon = widget.desktopSettings ?? AppIconSettings.desktopInstance;
    return ThemeWallpaper(
      settings: widget.wallpaperSettings,
      child: Builder(
        builder: (context) {
          final theme = MiuixTheme.of(context);
          return MiuixScaffold(
            snackbarHost: MiuixSnackbarHost(state: _snackbar),
            containerColor: Colors.transparent,
            topBar: WallpaperHeaderBlur(
              child: MiuixSmallTopAppBar(
                title: tr('图标与壁纸'),
                // The centered title must reserve the back button's hit area,
                // including when translated text is displayed at a large scale.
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
                child: Column(
                  children: [
                    BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          MiuixSmallTitle(
                            tr('自定义壁纸'),
                            insideMargin: const EdgeInsets.fromLTRB(
                              16,
                              16,
                              16,
                              8,
                            ),
                          ),
                          WallpaperPreferences(
                            settings: widget.wallpaperSettings,
                            pickImage: widget.pickWallpaper,
                          ),
                        ],
                      ),
                    ),
                    for (final pair in [
                      (homeIcon, startup),
                      (startup, homeIcon),
                    ]) ...[
                      const SizedBox(height: 16),
                      BakaCard(
                        insideMargin: EdgeInsets.zero,
                        child: AppIconPreferences(
                          settings: pair.$1,
                          otherSettings: pair.$2,
                          pickImage: widget.pickIcon,
                          desktop: widget.desktop,
                          onSystemFeedback: (message) {
                            _snackbar.showSnackbar(
                              message,
                              duration: MiuixSnackbarDuration.long,
                            );
                          },
                        ),
                      ),
                    ],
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
