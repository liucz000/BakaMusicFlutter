import 'package:baka_music/widgets/selection_toolbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('inline actions fit narrow pages: dark=$dark scale=$scale', (
        tester,
      ) async {
        var all = 0;
        var removed = 0;
        var done = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: dark ? Brightness.dark : Brightness.light,
            ),
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 280,
                    child: SelectionToolbar(
                      title: '已选 12 个歌单',
                      allSelected: true,
                      onSelectAll: () => all++,
                      onDone: () => done++,
                      onRemove: () => removed++,
                      removeLabel: '删除所选歌单',
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('左滑起点，再左滑终点，选中整段'), findsNothing);
        expect(find.byType(Card), findsNothing);
        expect(find.byIcon(Icons.select_all_rounded), findsOneWidget);
        expect(find.text('全选'), findsNothing);
        expect(find.text('取消全选'), findsNothing);
        for (final button in tester.widgetList<TextButton>(
          find.byType(TextButton),
        )) {
          expect(
            button.style!.backgroundColor!.resolve({}),
            Colors.transparent,
          );
          expect(
            button.style!.minimumSize!.resolve({})!.height,
            greaterThanOrEqualTo(44),
          );
        }
        await tester.tap(find.byTooltip('取消全选'));
        await tester.tap(find.byTooltip('删除所选歌单'));
        await tester.tap(find.text('完成'));
        expect([all, removed, done], [1, 1, 1]);
      });
    }
  }
  testWidgets('sorting keeps cancel and save without range guidance', (
    tester,
  ) async {
    var cancel = 0;
    var save = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionToolbar(
            title: '调整顺序',
            allSelected: false,
            sorting: true,
            onSelectAll: () => cancel++,
            onDone: () => save++,
          ),
        ),
      ),
    );
    expect(find.byTooltip('左滑起点，再左滑终点，选中整段'), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.tap(find.text('完成'));
    expect([cancel, save], [1, 1]);
  });

  testWidgets('busy inline toolbar disables every action', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelectionToolbar(
            title: '已选 1 首',
            allSelected: false,
            busy: true,
            onSelectAll: () => calls++,
            onDone: () => calls++,
            onRemove: () => calls++,
            removeLabel: '从歌单移除',
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('全选'));
    await tester.tap(find.text('完成'));
    await tester.tap(find.byTooltip('从歌单移除'));
    expect(calls, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
