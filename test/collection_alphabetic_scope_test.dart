import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [
    const Size(400, 800),
    const Size(1600, 900),
    const Size(900, 400),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'collection index stays inside painted list $size $brightness',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          var sort = 'title';
          late StateSetter rebuild;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    rebuild = setState;
                    return CollectionView(
                      title: 'Collection',
                      subtitle: '歌单',
                      count: 50,
                      loadedCount: 50,
                      itemCount: 50,
                      sort: sort,
                      bottomClearance: 80,
                      alphabeticSections: const {'A': 0, 'Z': 49},
                      onSort: (value) => setState(() => sort = value),
                      onBack: () {},
                      onRefresh: () {},
                      itemBuilder: (_, i) => SizedBox(
                        key: ValueKey('row-$i'),
                        height: 68,
                        child: Text('Song $i'),
                      ),
                    );
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          AlphabeticRail rail() =>
              tester.widget<AlphabeticRail>(find.byType(AlphabeticRail));
          final row = find.byKey(const ValueKey('row-0'));
          expect(rail().sections, isNotEmpty);
          expect(rail().top, greaterThanOrEqualTo(tester.getTopLeft(row).dy));
          expect(
            tester.getRect(row).right,
            closeTo(size.width - rail().right - 30, .01),
          );
          expect(rail().bottom, greaterThanOrEqualTo(104));
          if (size.width > 1200) expect(rail().right, greaterThan(200));
          final indexedWidth = tester.getSize(row).width;
          await tester.ensureVisible(find.byTooltip('隐藏字母索引'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('隐藏字母索引'));
          await tester.pumpAndSettle();
          expect(rail().sections, isEmpty);
          expect(tester.getSize(row).width, closeTo(indexedWidth + 30, .01));
          await tester.tap(find.byTooltip('显示字母索引'));
          await tester.pumpAndSettle();
          expect(rail().sections, isNotEmpty);
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, -600),
          );
          await tester.pumpAndSettle();
          expect(rail().top, greaterThanOrEqualTo(kToolbarHeight));
          expect(rail().top, lessThan(size.height / 2));
          await tester.tap(find.text('Z'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('row-49')).hitTestable(),
            findsOneWidget,
          );
          for (final mode in ['artist', 'default', 'reverse', 'custom']) {
            rebuild(() => sort = mode);
            await tester.pumpAndSettle();
            expect(rail().sections, isEmpty);
            expect(find.byTooltip('隐藏字母索引'), findsNothing);
            expect(find.byTooltip('按名称 A–Z 排序'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('unfinished title index never reserves a blank strip', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollectionView(
            title: 'Collection',
            subtitle: '歌单',
            count: 1,
            loadedCount: 1,
            itemCount: 1,
            sort: 'title',
            onBack: () {},
            onRefresh: () {},
            itemBuilder: (_, i) =>
                const SizedBox(key: ValueKey('pending-row'), height: 68),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final padding =
        tester
                .widget<SliverPadding>(
                  find.byKey(const ValueKey('collection-tracks')),
                )
                .padding
            as EdgeInsets;
    expect(padding.left, padding.right);
    expect(
      tester.widget<AlphabeticRail>(find.byType(AlphabeticRail)).sections,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });
}
