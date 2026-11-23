import 'package:baka_music/features/local_music/local_record_shelf.dart';

import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final opened = <int>[];
  List<LocalRecord> records(List<int> ids) => [
    for (final id in ids)
      LocalRecord(
        identity: id,
        title: 'Album $id',
        subtitle: 'Artist $id · 12 tracks',
        artwork: (_) => const ColoredBox(color: Colors.blue),
        onOpen: () => opened.add(id),
      ),
  ];
  setUp(opened.clear);
  Future<void> mount(
    WidgetTester tester,
    List<int> ids, {
    double scale = 1,
    bool reduced = false,
    Brightness brightness = Brightness.light,
  }) => tester.pumpWidget(
    MiuixTheme(
      data: brightness == Brightness.dark
          ? MiuixThemeData.dark()
          : MiuixThemeData.light(),
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(scale),
              disableAnimations: reduced,
            ),
            child: SingleChildScrollView(
              child: LocalRecordShelf(records: records(ids)),
            ),
          ),
        ),
      ),
    ),
  );
  String? title(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('local-record-title')))
      .data;

  testWidgets(
    'swipes browse without opening or playing; selected cover opens its album',
    (tester) async {
      await mount(tester, [1, 2, 3]);
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 1');
      await tester.drag(
        find.byKey(const ValueKey('local-record-pages')),
        const Offset(-360, 0),
      );
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 2');
      expect(opened, isEmpty);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(
        tester
            .getSemantics(
              find.byKey(const ValueKey<Object>(('local-record-semantics', 2))),
            )
            .getSemanticsData()
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
        true,
      );
      // The transparent scroll viewport handles gestures over the painted lanes.
      await tester.tapAt(
        tester.getCenter(
          find.byKey(const ValueKey<Object>(('local-record-cover', 2))),
        ),
      );
      expect(opened, [2]);
      final selectedNode = tester.getSemantics(
        find.byKey(const ValueKey<Object>(('local-record-semantics', 2))),
      );
      selectedNode.owner!.performAction(selectedNode.id, SemanticsAction.tap);
      expect(opened, [2, 2]);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'arrow navigation is bounded and does not select a different album after refresh',
    (tester) async {
      await mount(tester, [1, 2, 3]);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey('local-record-previous')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const ValueKey('local-record-next')));
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 2');
      await mount(tester, [2, 3, 1]);
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 2');
      await mount(tester, [2]);
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 2');
      expect(find.byType(IconButton), findsNothing);
      await mount(tester, [3, 1]);
      await tester.pumpAndSettle();
      expect(title(tester), 'Album 3');
      await mount(tester, []);
      await tester.pumpAndSettle();
      expect(find.byType(PageView), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('perspective follows fractional drag and side taps only focus', (
    tester,
  ) async {
    await mount(tester, [1, 2, 3]);
    await tester.pumpAndSettle();
    final first = find.byKey(
      const ValueKey<Object>(('local-record-transform', 1)),
    );
    final settled = tester.widget<Transform>(first).transform.clone();
    final stage = find.byKey(const ValueKey('local-record-pages'));
    final drag = await tester.startGesture(tester.getCenter(stage));
    await drag.moveBy(const Offset(-30, 0));
    await tester.pump();
    await drag.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(tester.widget<Transform>(first).transform, isNot(settled));
    expect(opened, isEmpty);
    await drag.up();
    await tester.pumpAndSettle();
    // Return to the first sleeve, then touch the visible right-hand neighbour.
    await mount(tester, [1]);
    await tester.pumpAndSettle();
    await mount(tester, [1, 2, 3]);
    await tester.pumpAndSettle();
    final rect = tester.getRect(stage);
    await tester.tapAt(Offset(rect.right - 24, rect.center.dy));
    await tester.pumpAndSettle();
    expect(title(tester), 'Album 2');
    expect(opened, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'large type, landscape and reduced motion stay usable: $brightness',
      (tester) async {
        for (final size in [const Size(320, 700), const Size(844, 390)]) {
          await tester.binding.setSurfaceSize(size);
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await mount(
            tester,
            [1, 2],
            scale: 2,
            reduced: true,
            brightness: brightness,
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const ValueKey('local-record-next')),
          );
          await tester.tap(find.byKey(const ValueKey('local-record-next')));
          await tester.pumpAndSettle();
          expect(title(tester), 'Album 2');
          for (final id in [1, 2]) {
            final matrix = tester
                .widget<Transform>(
                  find.byKey(ValueKey<Object>(('local-record-transform', id))),
                )
                .transform;
            expect(matrix.isIdentity(), isTrue);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      },
    );
  }
}
