import 'package:baka_music/features/settings/about_page.dart';
import 'package:baka_music/features/settings/appearance_preferences.dart';
import 'package:baka_music/features/settings/workspace_preferences.dart';
import 'package:baka_music/features/settings/language_preference.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/features/local_music/local_settings_page.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_body.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/retained_tab_view.dart';
import 'package:baka_music/ui/shell/workspace_content_body.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        testWidgets('local bottom safe area $platform $brightness $size', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.view.viewPadding = const FakeViewPadding(bottom: 34);
          addTearDown(tester.view.reset);
          final scroll = ScrollController();
          addTearDown(scroll.dispose);
          await tester.pumpWidget(
            MiuixTheme(
              data: brightness == Brightness.dark
                  ? MiuixThemeData.dark()
                  : MiuixThemeData.light(),
              child: MaterialApp(
                theme: ThemeData(platform: platform, brightness: brightness),
                home: LocalWorkspaceShell(
                  miniPlayer: const SizedBox(
                    height: 56,
                    child: Text('safe-area-player'),
                  ),
                  pageBuilder: (context, index, _) => ColoredBox(
                    key: ValueKey('safe-area-page-$index'),
                    color: Colors.blue,
                    child: ListView.builder(
                      controller: scroll,
                      padding: EdgeInsets.only(
                        bottom: WorkspaceDockInsets.bottomOf(context),
                      ),
                      itemCount: 40,
                      itemBuilder: (_, row) => SizedBox(
                        key: ValueKey('safe-area-row-$row'),
                        height: 64,
                        child: Text('Song $row'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final page = find.byKey(const ValueKey('safe-area-page-0'));
          final player = tester.getRect(find.text('safe-area-player'));
          final portrait = size.width < size.height;
          final dock = portrait
              ? tester.getRect(find.byType(GlassNavigationBar))
              : player;
          expect(
            dock.bottom,
            closeTo(size.height - 34 - (portrait ? 12 : 8), .01),
          );
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(
            tester
                .getRect(find.byKey(const ValueKey('safe-area-row-39')))
                .bottom,
            closeTo(player.top - (portrait ? 8 : 4), .01),
          );
          for (final keyboard in [0.0, 90.0, 300.0, 0.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            await tester.pumpAndSettle();
            final bottom = platform == TargetPlatform.iOS
                ? keyboard
                : (keyboard > 34 ? keyboard : 34.0);
            expect(
              tester.getRect(page).bottom,
              closeTo(size.height - bottom, .01),
            );
            expect(
              tester.getRect(find.text('safe-area-player')).bottom,
              closeTo(player.bottom, .01),
            );
            expect(tester.takeException(), isNull);
          }
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }
  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      for (final reduced in [false, true]) {
        testWidgets(
          'local tabs share sliding motion: $brightness $size reduced=$reduced',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final built = <int>{};
            await tester.pumpWidget(
              MiuixTheme(
                data: brightness == Brightness.dark
                    ? MiuixThemeData.dark()
                    : MiuixThemeData.light(),
                child: MaterialApp(
                  theme: ThemeData(brightness: brightness),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(disableAnimations: reduced),
                    child: child!,
                  ),
                  home: LocalWorkspaceShell(
                    miniPlayer: const SizedBox(
                      height: 56,
                      child: Text('motion-player'),
                    ),
                    pageBuilder: (_, index, _) {
                      built.add(index);
                      return SizedBox.expand(
                        key: ValueKey('motion-page-$index'),
                        child: ColoredBox(
                          color: index.isEven ? Colors.blue : Colors.green,
                        ),
                      );
                    },
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(built, {0});
            final viewport = tester.getRect(find.byType(RetainedTabView));
            final player = tester.getRect(find.text('motion-player'));
            final navigationPrefix = size.width < size.height
                ? 'local-tab-'
                : 'local-navigation-rail-';
            Finder page(int index) =>
                find.byKey(ValueKey('motion-page-$index'));
            await tester.tap(find.byKey(ValueKey('${navigationPrefix}1')));
            await tester.pump();
            expect(built, {0, 1});
            if (reduced) {
              expect(page(0), findsNothing);
              expect(tester.getRect(page(1)), viewport);
            } else {
              expect(tester.getRect(page(0)), viewport);
              expect(tester.getRect(page(1)).left, viewport.right);
              await tester.pump(const Duration(milliseconds: 160));
              final outgoing = tester.getRect(page(0));
              final incoming = tester.getRect(page(1));
              expect(outgoing.left, lessThan(viewport.left));
              expect(incoming.left, greaterThan(viewport.left));
              expect(incoming.left, lessThan(viewport.right));
              expect(outgoing.right, closeTo(incoming.left, .01));
              await tester.tap(find.byKey(ValueKey('${navigationPrefix}2')));
              await tester.pump();
              expect(tester.getRect(page(1)).left, closeTo(incoming.left, .01));
            }
            await tester.pumpAndSettle();
            final selected = reduced ? 1 : 2;
            expect(tester.getRect(page(selected)), viewport);
            await tester.tap(find.byKey(ValueKey('${navigationPrefix}0')));
            await tester.pump();
            if (!reduced) {
              expect(tester.getRect(page(selected)), viewport);
              expect(tester.getRect(page(0)).right, viewport.left);
              await tester.pump(const Duration(milliseconds: 160));
              final outgoing = tester.getRect(page(selected));
              final incoming = tester.getRect(page(0));
              expect(outgoing.left, greaterThan(viewport.left));
              expect(incoming.left, lessThan(viewport.left));
              expect(incoming.right, closeTo(outgoing.left, .01));
            }
            await tester.pumpAndSettle();
            expect(tester.getRect(page(0)), viewport);
            expect(tester.getRect(find.text('motion-player')), player);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets(
        'local scroll paints beneath floating dock: $brightness $size',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.view.viewPadding = const FakeViewPadding(bottom: 24);
          addTearDown(tester.view.reset);
          final controller = ScrollController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            MiuixTheme(
              data: brightness == Brightness.dark
                  ? MiuixThemeData.dark()
                  : MiuixThemeData.light(),
              child: MaterialApp(
                theme: ThemeData(brightness: brightness),
                home: LocalWorkspaceShell(
                  miniPlayer: const GlassDockSurface(
                    child: SizedBox(height: 56, child: Text('floating-player')),
                  ),
                  pageBuilder: (_, index, _) => WorkspacePageScaffold(
                    title: 'Music',
                    subtitle: 'Browse',
                    content: (padding) => AdaptivePageBody(
                      padding: padding,
                      builder: (_, insets) => ListView.builder(
                        controller: controller,
                        padding: insets,
                        itemCount: 40,
                        itemBuilder: (_, row) => SizedBox(
                          key: ValueKey('floating-row-$row'),
                          height: 64,
                          child: Text('Song $row'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final viewport = tester.getRect(find.byType(ListView));
          final player = tester.getRect(find.text('floating-player'));
          expect(viewport.bottom, closeTo(size.height - 24, .01));
          expect(viewport.overlaps(player), isTrue);
          final dockTop = size.width < size.height
              ? player.top - 8
              : player.top - 4;
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(
            tester
                .getRect(find.byKey(const ValueKey('floating-row-39')))
                .bottom,
            closeTo(dockTop, .01),
          );
          controller.jumpTo(controller.offset - 100);
          await tester.pumpAndSettle();
          expect(
            tester
                .getRect(find.byKey(const ValueKey('floating-row-39')))
                .overlaps(player),
            isTrue,
          );
          expect(find.byType(BackdropFilter), findsWidgets);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  for (final brightness in Brightness.values) {
    testWidgets('local search consumes IME once with fixed dock: $brightness', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = const FakeViewPadding(bottom: 24);
      addTearDown(tester.view.reset);
      final created = <int>[];
      await tester.pumpWidget(
        MiuixTheme(
          data: brightness == Brightness.dark
              ? MiuixThemeData.dark()
              : MiuixThemeData.light(),
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: LocalWorkspaceShell(
              miniPlayer: const SizedBox(
                height: 56,
                child: Text('mini-player'),
              ),
              pageBuilder: (_, index, _) => WorkspacePageScaffold(
                title: '音乐',
                subtitle: '找到此刻想听的音乐',
                content: (padding) => AdaptivePageBody(
                  padding: padding,
                  builder: (_, _) => SizedBox.expand(
                    key: ValueKey('local-keyboard-viewport-$index'),
                    child: _DraftPage(index: index, created: created),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('local-tab-1')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).hitTestable(),
        'local draft',
      );
      final dockRect = tester.getRect(find.byType(GlassNavigationBar));
      final playerRect = tester.getRect(find.text('mini-player'));
      final viewport = find.byKey(const ValueKey('local-keyboard-viewport-1'));
      expect(tester.getRect(viewport).bottom, closeTo(820, .01));
      expect(tester.getRect(viewport).overlaps(dockRect), isTrue);
      expect(tester.getRect(viewport).overlaps(playerRect), isTrue);
      for (final keyboard in [90.0, 300.0, 360.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pump();
        expect(tester.getRect(find.byType(GlassNavigationBar)), dockRect);
        expect(tester.getRect(find.text('mini-player')), playerRect);
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(GlassNavigationBar)), dockRect);
        expect(tester.getRect(find.text('mini-player')), playerRect);
        expect(
          tester.getRect(viewport).bottom,
          closeTo(844 - (keyboard > 24 ? keyboard : 24), .01),
        );
        expect(find.text('local draft'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      expect(created, [0, 1]);
    });
  }
  testWidgets(
    'shared local dock stays usable at 200 percent on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: LocalWorkspaceShell(
              miniPlayer: const SizedBox.shrink(),
              pageBuilder: (_, index, _) => Center(child: Text('page $index')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['首页', '音乐', '音乐库', '设置']) {
        expect(find.byTooltip(label), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('local-tab-3')));
      await tester.pumpAndSettle();
      expect(find.text('page 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local tabs are lazy and retain drafts through switching and resize',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final created = <int>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalWorkspaceShell(
              miniPlayer: const Text('mini-player'),
              pageBuilder: (_, index, select) => _DraftPage(
                key: ValueKey(index),
                index: index,
                created: created,
              ),
            ),
          ),
        ),
      );
      expect(created, [0]);
      expect(find.text('mini-player'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('local-tab-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'retained query');
      for (final index in [2, 3, 0, 1]) {
        await tester.tap(find.byKey(ValueKey('local-tab-$index')));
        await tester.pumpAndSettle();
      }
      expect(created, [0, 1, 2, 3]);
      expect(find.text('retained query'), findsOneWidget);
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(find.text('retained query'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<MiuixNavigationRailItem>(
              find.byKey(const ValueKey('local-navigation-rail-0')),
            )
            .selected,
        isTrue,
      );
      expect(created, [0, 1, 2, 3]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final size in [const Size(1000, 600), const Size(1440, 900)]) {
      testWidgets(
        'local shared rail is usable at 200 percent: $size dark=$dark',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                theme: ThemeData(brightness: Brightness.light),
                darkTheme: ThemeData(brightness: Brightness.dark),
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
                home: LocalWorkspaceShell(
                  miniPlayer: const Text('mini-player'),
                  pageBuilder: (_, index, _) =>
                      Center(child: Text('page $index')),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('local-navigation-rail')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('local-tab-0')), findsNothing);
          for (final index in [1, 2, 3, 0]) {
            await tester.tap(
              find.byKey(ValueKey('local-navigation-rail-$index')),
            );
            await tester.pumpAndSettle();
            expect(find.text('page $index'), findsOneWidget);
          }
          expect(find.text('mini-player'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'keyboard replaces rail with menu without resetting local drafts',
    (tester) async {
      tester.view.physicalSize = const Size(667, 375);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final created = <int>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalWorkspaceShell(
              miniPlayer: const Text('mini-player'),
              pageBuilder: (_, index, _) => _DraftPage(
                key: ValueKey(index),
                index: index,
                created: created,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'landscape draft');
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('local-navigation-rail')), findsNothing);
      expect(find.text('mini-player'), findsOneWidget);
      expect(find.text('landscape draft'), findsOneWidget);
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('设置').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-1')));
      await tester.pumpAndSettle();
      expect(find.text('landscape draft'), findsOneWidget);
      expect(created, [0, 1, 3]);
      expect(find.text('mini-player'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local settings groups controls without redundant library or online entries',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'BakaMusic',
        packageName: 'test.baka',
        version: '1.2.3',
        buildNumber: '1',
        buildSignature: '',
      );
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const LocalSettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('曲库与文件'), findsNothing);
      final settingsList = tester.widget<ListView>(
        find
            .descendant(
              of: find.byType(LocalSettingsPage),
              matching: find.byType(ListView),
            )
            .first,
      );
      final sections =
          (settingsList.childrenDelegate as SliverChildListDelegate).children;
      expect(sections[0], isA<WorkspacePreferences>());
      expect(sections[1], isA<MiuixSmallTitle>());
      expect(sections[2], isA<AppearancePreferences>());
      final listInsets = settingsList.padding! as EdgeInsets;
      expect(listInsets.left, 16);
      expect(listInsets.right, 16);
      await tester.scrollUntilVisible(
        find.byType(LanguagePreference),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.ancestor(of: find.text('语言'), matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      expect(find.text('插件'), findsNothing);
      expect(find.text('下载'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('BakaMusic'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('BakaMusic'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('BakaMusic'));
      await tester.pumpAndSettle();
      expect(find.byType(AboutPage), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-version')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _DraftPage extends StatefulWidget {
  const _DraftPage({super.key, required this.index, required this.created});
  final int index;
  final List<int> created;
  @override
  State<_DraftPage> createState() => _DraftPageState();
}

class _DraftPageState extends State<_DraftPage> {
  final controller = TextEditingController();
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.index);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ListView(children: [TextField(controller: controller)]);
}
