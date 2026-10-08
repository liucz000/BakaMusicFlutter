import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:baka_music/widgets/alphabetic_list_view.dart';
import 'package:baka_music/features/search/search_page.dart';
import 'package:baka_music/features/search/search_tabs.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });
  for (final width in [320.0, 900.0]) {
    testWidgets('search discovery headings and long history fit $width', (
      tester,
    ) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('search.history.v1', [
        'An unusually long history query that should remain inside the viewport',
        'Music',
      ]);
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 800),
                textScaler: const TextScaler.linear(1.3),
              ),
              child: SearchPage(
                padding: EdgeInsets.zero,
                snackbarHost: MiuixSnackbarHostState(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
      expect(find.byIcon(Icons.local_fire_department_rounded), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(AlphabeticRail), findsNothing);
      expect(find.byType(AlphabeticListView), findsNothing);
      expect(find.byTooltip('按名称 A–Z 排序'), findsNothing);
      expect(tester.takeException(), isNull);
      for (final chip in tester.renderObjectList<RenderBox>(
        find.byType(InputChip),
      )) {
        expect(chip.size.width, lessThanOrEqualTo(width - 44));
      }
    });
  }
  testWidgets('search supplies Material even in a non-Material shell', (
    tester,
  ) async {
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: SearchPage(
            padding: EdgeInsets.zero,
            snackbarHost: MiuixSnackbarHostState(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('历史搜索'), findsOneWidget);
    expect(find.byType(SearchTabs), findsNothing);
    await tester.tap(find.byKey(const ValueKey('search-input')));
    await tester.pumpAndSettle();
    expect(find.byType(SearchTabs), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'music');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchTabs), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    await tester.tap(find.byTooltip('返回搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(SearchTabs), findsNothing);
    expect(find.byType(AlphabeticRail), findsNothing);
    expect(find.byType(AlphabeticListView), findsNothing);
    expect(find.byTooltip('按名称 A–Z 排序'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
