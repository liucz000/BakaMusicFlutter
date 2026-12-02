import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/widgets/batch_selection.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'left swipe selects range once after threshold without moving row',
    (tester) async {
      var ranges = 0;
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BatchSelectionGesture(
              onRangeSelect: () => ranges++,
              child: InkWell(
                onTap: () => taps++,
                child: const SizedBox(
                  width: 300,
                  height: 70,
                  child: Text('Song'),
                ),
              ),
            ),
          ),
        ),
      );
      final target = find.text('Song');
      final original = tester.getTopLeft(target);
      final gesture = await tester.startGesture(const Offset(250, 35));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(ranges, 0);
      await gesture.moveBy(const Offset(-25, 0));
      await tester.pump();
      expect(ranges, 1);
      await gesture.moveBy(const Offset(-60, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(ranges, 1);
      expect(taps, 0);
      expect(tester.getTopLeft(target), original);
      await tester.tap(target);
      expect(taps, 1);
      await tester.drag(target, const Offset(100, 0));
      await tester.longPress(target);
      expect(ranges, 1);
    },
  );

  testWidgets('vertical scrolling does not mark a range', (tester) async {
    var ranges = 0;
    final scroll = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: List.generate(
              20,
              (index) => BatchSelectionGesture(
                onRangeSelect: () => ranges++,
                child: SizedBox(height: 80, child: Text('Row $index')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.text('Row 3'), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(ranges, 0);
    await tester.pumpWidget(const SizedBox());
    scroll.dispose();
  });
  testWidgets(
    'selection tile keeps artwork, highlights and exposes selection',
    (tester) async {
      var toggles = 0;
      var ranges = 0;
      var plays = 0;
      final semantics = tester.ensureSemantics();
      Widget tile({bool enabled = true}) => MaterialApp(
        home: Scaffold(
          body: MusicTrackTile(
            track: Track(providerId: 'fixture', id: 1, title: 'Song'),
            leading: const SizedBox.square(
              key: ValueKey('artwork'),
              dimension: 50,
            ),
            onTap: () => plays++,
            selecting: true,
            selected: true,
            selectionEnabled: enabled,
            onToggleSelected: () => toggles++,
            onSelectRange: () => ranges++,
          ),
        ),
      );
      await tester.pumpWidget(tile());
      expect(find.byKey(const ValueKey('artwork')), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byIcon(Icons.check_rounded), findsNothing);
      final selectedSemantics = find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.selected == true,
      );
      expect(selectedSemantics, findsOneWidget);
      expect(
        tester.getSemantics(selectedSemantics),
        matchesSemantics(
          isSelected: true,
          hasSelectedState: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
          label: 'Song',
          textDirection: TextDirection.ltr,
          isFocusable: true,
          hasFocusAction: true,
        ),
      );
      final highlight = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(MusicTrackTile),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect((highlight.decoration as BoxDecoration).border, isNotNull);
      await tester.tap(find.text('Song'));
      expect(toggles, 1);
      await tester.drag(find.text('Song'), const Offset(-100, 0));
      expect(ranges, 1);
      expect(plays, 0);

      await tester.pumpWidget(tile(enabled: false));
      await tester.tap(find.text('Song'));
      await tester.drag(find.text('Song'), const Offset(-100, 0));
      await tester.longPress(find.text('Song'));
      expect(toggles, 1);
      expect(ranges, 1);
      expect(plays, 0);
      semantics.dispose();
    },
  );
}
