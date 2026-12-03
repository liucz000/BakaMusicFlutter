// BakaMusic - 根 widget。
//
// miuix 的接入方式固定为三层：
//   BakaAppearance   跟随系统明暗与莫奈取色设置
//     -> Builder      在 MiuixTheme 可见的位置读主题
//        -> MaterialApp
//
// MaterialApp 仍然需要：miuix 是纯 Dart 组件库，不带 Navigator / MediaQuery /
// Directionality，这些还是由 MaterialApp 提供。ColorScheme 用 miuix 的
// primary 反向喂给 Material，让偶尔漏出来的原生控件不至于配色突变。

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/app_locale.dart';
import '../widgets/android_music_open_host.dart';
import 'shell/app_shell.dart';
import 'appearance.dart';
import 'adaptive/app_page_transitions.dart';
import 'adaptive/adaptive_display.dart';
import 'system_bars.dart';
import 'remote_navigation.dart';

class BakaApp extends StatelessWidget {
  const BakaApp({super.key, this.home});
  final Widget? home;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLocale.instance,
      builder: (context, _) => BakaAppearance(
        child: Builder(
          builder: (context) {
            final theme = MiuixTheme.of(context);
            return MaterialApp(
              title: 'BakaMusic',
              locale: AppLocale.instance.locale,
              supportedLocales: AppLocale.supportedLocales,
              localizationsDelegates: AppLocale.delegates,
              localeListResolutionCallback: AppLocale.resolve,
              builder: (context, child) => BakaSystemBars(
                brightness: theme.brightness,
                child: AdaptiveDisplay(child: RemoteNavigation(child: child!)),
              ),
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                useMaterial3: true,
                pageTransitionsTheme: appPageTransitionsTheme,
                colorScheme:
                    ColorScheme.fromSeed(
                      seedColor: theme.colors.primary,
                      brightness: theme.brightness,
                    ).copyWith(
                      primary: theme.colors.primary,
                      onPrimary: theme.colors.onPrimary,
                      surface: theme.colors.surface,
                      onSurface: theme.colors.onSurface,
                      error: theme.colors.error,
                    ),
                brightness: theme.brightness,
                // 不设 fontFamily。miuix 的 example 里写的是 'MiSans'，那是
                // example 自己在 pubspec 里打包了字体；本项目没有打包，写上去
                // 只会静默回落到系统字体，反而让人以为字体已经生效。
                // 要用 MiSans 就先把字体文件加进 pubspec 的 fonts 段。
              ),
              home: AndroidMusicOpenHost(child: home ?? const AppShell()),
            );
          },
        ),
      ),
    );
  }
}
