import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../features/home/home_page.dart';
import '../../features/library/library_page.dart';
import '../../features/search/search_page.dart';
import '../../features/settings/settings_page.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/mini_player_bar.dart';
import 'retained_tab_view.dart';
import '../system_bars.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _tab = 0;
  final _tabNotifier = ValueNotifier(0);
  final _snackbarHost = MiuixSnackbarHostState();
  final _behaviors = List.generate(
    4,
    (_) => MiuixExitUntilCollapsedScrollBehavior(),
  );
  static const _titles = ['首页', '搜索', '音乐库', '设置'];
  static const _subtitles = ['今天，也有好音乐', '找到此刻想听的音乐', '收藏热爱，随时重听', '让音乐更合心意'];
  @override
  void dispose() {
    _tabNotifier.dispose();
    for (final behavior in _behaviors) {
      behavior.state.dispose();
    }
    super.dispose();
  }

  void _switchTab(int index) {
    if (index == _tab) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _tab = index);
    _tabNotifier.value = index;
  }

  Widget _page(int index, EdgeInsets shellPadding, bool keyboard) {
    return MiuixScaffold(
      containerColor: MiuixTheme.of(context).colors.surface,
      topBar: keyboard
          ? MiuixSmallTopAppBar(title: tr(_titles[index]))
          : MiuixTopAppBar(
              title: tr(_titles[index]),
              subtitle: tr(_subtitles[index]),
              scrollBehavior: _behaviors[index],
              blurred: true,
            ),
      content: (padding) {
        final insets = padding.copyWith(bottom: shellPadding.bottom);
        final page = switch (index) {
          0 => HomePage(padding: insets),
          1 => SearchPage(padding: insets, snackbarHost: _snackbarHost),
          2 => LibraryPage(
            padding: insets,
            tabNotifier: _tabNotifier,
            snackbarHost: _snackbarHost,
          ),
          _ => SettingsPage(padding: insets, snackbarHost: _snackbarHost),
        };
        return MiuixScrollBehaviorListener(
          behavior: _behaviors[index],
          child: page,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: bakaSystemBarStyle(MiuixTheme.of(context).brightness),
      child: Material(
        color: MiuixTheme.of(context).colors.surface,
        child: MiuixScaffold(
          containerColor: MiuixTheme.of(context).colors.surface,
          snackbarHost: MiuixSnackbarHost(state: _snackbarHost),
          bottomBar: keyboard > 0
              ? null
              : Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    MediaQuery.viewPaddingOf(context).bottom + 12,
                  ),
                  child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: BackdropGroup(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const MiniPlayerBar(),
                            const SizedBox(height: 8),
                            GlassNavigationBar(
                              index: _tab,
                              onSelected: _switchTab,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
          // Keep the root popup host full-height. Miuix dialogs consume IME
          // insets themselves; only ordinary page content is resized here.
          content: (padding) => Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: RetainedTabView(
              index: _tab,
              children: [
                for (var i = 0; i < 4; i++) _page(i, padding, keyboard > 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
