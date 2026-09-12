import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> mount(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: CollectionView(
              title: 'Playlist',
              subtitle: 'Creator',
              description: 'Description',
              count: 20,
              loadedCount: 20,
              itemCount: 20,
              onBack: () {},
              onRefresh: () {},
              onSearch: () {},
              filter: const TextField(key: ValueKey('playlist-search')),
              itemBuilder: (_, i) =>
                  SizedBox(height: 72, child: Text('Song $i')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final size in [
    const Size(390, 844),
    const Size(430, 740),
    const Size(768, 1024),
  ]) {
    testWidgets(
      'portrait hides landscape details and retains header with IME $size',
      (tester) async {
        addTearDown(tester.view.reset);
        await mount(tester, size);
        final before = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
        final state = tester.state(find.byType(CollectionView));
        expect(before.flexibleSpace, isNotNull);
        expect(find.byTooltip('详情'), findsNothing);
        for (final menu in tester.widgetList<BakaMenu<String>>(
          find.byType(BakaMenu<String>),
        )) {
          expect(menu.items.any((item) => item.value == 'details'), isFalse);
        }
        await tester.ensureVisible(
          find.byKey(const ValueKey('playlist-search')),
        );
        await tester.tap(find.byKey(const ValueKey('playlist-search')));
        await tester.enterText(find.byType(TextField), 'query');
        tester.view.viewInsets = FakeViewPadding(bottom: size.height * .6);
        await tester.pumpAndSettle();
        final after = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
        expect(after.flexibleSpace, isNotNull);
        expect(after.expandedHeight, before.expandedHeight);
        expect(after.title, isNull);
        expect(tester.state(find.byType(CollectionView)), same(state));
        expect(find.text('query'), findsOneWidget);
        expect(find.byTooltip('详情'), findsNothing);
        expect(tester.takeException(), isNull);
        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpAndSettle();
        expect(
          tester.widget<SliverAppBar>(find.byType(SliverAppBar)).expandedHeight,
          before.expandedHeight,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('landscape more uses round toolbar styling and opens actions', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    await mount(tester, const Size(844, 390));
    final bar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
    expect(bar.expandedHeight, kToolbarHeight);
    final menuFinder = find.byWidgetPredicate(
      (w) => w is BakaMenu<String> && w.tooltip == '更多操作',
    );
    final menu = tester.widget<BakaMenu<String>>(menuFinder);
    expect(menu.items.any((item) => item.value == 'details'), isTrue);
    final icon = tester.widget<Icon>(find.byIcon(Icons.more_vert_rounded));
    final searchIcon = tester.widget<Icon>(find.byIcon(Icons.search_rounded));
    expect(icon.size, searchIcon.size);
    final surface = tester.widget<Container>(
      find.descendant(of: menuFinder, matching: find.byType(Container)).first,
    );
    final decoration = surface.decoration! as BoxDecoration;
    final search = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.search_rounded),
    );
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.color, search.style!.backgroundColor!.resolve({}));
    expect(
      tester.getSize(find.byTooltip('更多操作')).shortestSide,
      greaterThanOrEqualTo(48),
    );
    await tester.tap(menuFinder);
    await tester.pumpAndSettle();
    expect(find.text('刷新').hitTestable(), findsOneWidget);
    expect(find.text('详情').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
