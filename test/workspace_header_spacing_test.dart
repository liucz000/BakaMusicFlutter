import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

class _NonlinearScaler extends TextScaler {
  const _NonlinearScaler();

  @override
  double scale(double fontSize) => fontSize * (fontSize < 20 ? 1.8 : 1.3);

  @override
  double get textScaleFactor => 1.8;
}

void main() {
  const headings = [
    ('首页', '今天，也有好音乐'),
    ('搜索', '找到此刻想听的音乐'),
    ('音乐库', '收藏热爱，随时重听'),
    ('设置', '让音乐更合心意'),
    ('音乐', '浏览你的本地音乐'),
  ];

  Future<void> mount(
    WidgetTester tester, {
    String title = '首页',
    String subtitle = '今天，也有好音乐',
    TextScaler scaler = TextScaler.noScaling,
    Brightness brightness = Brightness.light,
    double lineHeight = 1.0,
    MiuixExitUntilCollapsedScrollBehavior? behavior,
  }) async {
    final base = brightness == Brightness.dark
        ? MiuixThemeData.dark()
        : MiuixThemeData.light();
    await tester.pumpWidget(
      MiuixTheme(
        data: base.copyWith(
          textStyles: base.textStyles.copy(
            title1: base.textStyles.title1.copyWith(height: lineHeight),
            title3: base.textStyles.title3.copyWith(height: lineHeight),
          ),
        ),
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: scaler),
            child: child!,
          ),
          home: WorkspacePageScaffold(
            title: title,
            subtitle: subtitle,
            scrollBehavior: behavior,
            content: (padding) => ListView(
              padding: padding,
              children: const [SizedBox(height: 2000)],
            ),
          ),
        ),
      ),
    );
  }

  void expectSpacing(
    WidgetTester tester,
    String title,
    String subtitle, {
    bool collapsed = false,
    bool checkContent = false,
  }) {
    final header = find.byType(WorkspaceTopAppBar);
    final titleRect = tester.getRect(
      find.descendant(of: header, matching: find.text(title)).last,
    );
    final subtitleRect = tester.getRect(
      find.descendant(of: header, matching: find.text(subtitle)).last,
    );
    expect(subtitleRect.top - titleRect.bottom, closeTo(8, .01));
    if (!collapsed) {
      // First-frame geometry must already reserve the full subtitle and gap.
      expect(
        tester.getRect(header).bottom,
        greaterThanOrEqualTo(subtitleRect.bottom + 8),
      );
    }
    if (checkContent) {
      final content = tester.widget<ListView>(find.byType(ListView));
      expect(
        content.padding!.resolve(TextDirection.ltr).top,
        greaterThanOrEqualTo(subtitleRect.bottom),
      );
    }
    expect(tester.takeException(), isNull);
  }

  for (final brightness in Brightness.values) {
    for (final width in [360.0, 600.0]) {
      for (final scaler in [
        TextScaler.linear(.85),
        TextScaler.noScaling,
        TextScaler.linear(1.3),
        TextScaler.linear(2),
        const _NonlinearScaler(),
      ]) {
        testWidgets('header spacing $brightness width=$width scaler=$scaler', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final behavior = MiuixExitUntilCollapsedScrollBehavior();
          addTearDown(behavior.state.dispose);
          await mount(
            tester,
            scaler: scaler,
            brightness: brightness,
            behavior: behavior,
          );
          expectSpacing(tester, '首页', '今天，也有好音乐');
          await tester.pumpAndSettle();
          expectSpacing(tester, '首页', '今天，也有好音乐', checkContent: true);
          behavior.state.heightOffset = behavior.state.heightOffsetLimit * .1;
          await tester.pump();
          expectSpacing(tester, '首页', '今天，也有好音乐');
          behavior.state.heightOffset = behavior.state.heightOffsetLimit;
          await tester.pumpAndSettle();
          expectSpacing(tester, '首页', '今天，也有好音乐', collapsed: true);
        });
      }
    }
  }

  testWidgets('all workspace headings update metrics without remounting', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    State? state;
    for (final (title, subtitle) in headings) {
      for (final height in [1.0, 1.6]) {
        for (final scaler in [TextScaler.linear(2), TextScaler.noScaling]) {
          await mount(
            tester,
            title: title,
            subtitle: subtitle,
            scaler: scaler,
            lineHeight: height,
          );
          state ??= tester.state(find.byType(WorkspaceTopAppBar));
          expect(tester.state(find.byType(WorkspaceTopAppBar)), same(state));
          expectSpacing(tester, title, subtitle);
          await tester.pumpAndSettle();
          expectSpacing(tester, title, subtitle, checkContent: true);
        }
      }
    }
  });
}
