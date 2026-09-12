import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_action_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [20.0, 24.0, 26.0]) {
      testWidgets('action vectors follow $brightness theme at $size', (
        tester,
      ) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Center(
              child: IconTheme(
                data: IconThemeData(
                  size: size,
                  color: Colors.teal,
                  opacity: .5,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TrackActionIcon(TrackActionIconKind.playNext),
                    TrackActionIcon(TrackActionIconKind.searchLyrics),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final element in find.byType(TrackActionIcon).evaluate()) {
          expect(
            tester.getSize(find.byWidget(element.widget)),
            Size.square(size),
          );
        }
        final paints = tester
            .widgetList<CustomPaint>(
              find.descendant(
                of: find.byType(TrackActionIcon),
                matching: find.byType(CustomPaint),
              ),
            )
            .toList();
        expect(paints, hasLength(2));
        expect(paints[0].painter!.shouldRepaint(paints[1].painter!), isTrue);
        expect(paints[0].painter!.shouldRepaint(paints[0].painter!), isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final kind in TrackActionIconKind.values) {
    testWidgets('custom $kind menu icon preserves selection', (tester) async {
      TrackActionIconKind? selected;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return TextButton(
                    onPressed: () async {
                      selected = await showBakaChoices<TrackActionIconKind>(
                        context,
                        title: 'Actions',
                        quickActions: const [
                          BakaMenuItem(
                            TrackActionIconKind.playNext,
                            'playNext',
                            iconWidget: TrackActionIcon(
                              TrackActionIconKind.playNext,
                            ),
                          ),
                        ],
                        items: [
                          for (final value in [
                            TrackActionIconKind.searchLyrics,
                          ])
                            BakaMenuItem(
                              value,
                              value.name,
                              iconWidget: TrackActionIcon(value),
                            ),
                        ],
                      );
                    },
                    child: const Text('Open'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(TrackActionIcon), findsNWidgets(2));
      await tester.tap(
        kind == TrackActionIconKind.playNext
            ? find.byTooltip(kind.name)
            : find.text(kind.name),
      );
      await tester.pumpAndSettle();
      expect(selected, kind);
      expect(tester.takeException(), isNull);
    });
  }
}
