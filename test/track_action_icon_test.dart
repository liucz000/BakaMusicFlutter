import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_action_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final kind in [
    TrackActionIconKind.searchLyrics,
    TrackActionIconKind.searchCover,
  ]) {
    testWidgets('$kind paints the shared upper-right search badge', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: TrackActionIcon(kind))),
      );
      final artwork = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(TrackActionIcon),
          matching: find.byType(CustomPaint),
        ),
      );
      final pattern = paints;
      if (kind == TrackActionIconKind.searchCover) {
        pattern.circle(x: 7, y: 8);
      }
      expect(
        (Canvas canvas) =>
            artwork.painter!.paint(canvas, const Size.square(24)),
        pattern
          ..circle(x: 16, y: 6, radius: 4)
          ..line(p1: const Offset(19, 9), p2: const Offset(22, 12)),
      );
    });
  }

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
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final kind in TrackActionIconKind.values)
                      TrackActionIcon(kind),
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
        final icons = tester.widgetList<Icon>(
          find.descendant(
            of: find.byType(TrackActionIcon),
            matching: find.byType(Icon),
          ),
        );
        expect(icons.map((icon) => icon.icon), [
          Icons.favorite_border_rounded,
          Icons.favorite_rounded,
          Icons.playlist_add_rounded,
          Icons.playlist_play_rounded,
          Icons.file_download_rounded,
        ]);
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
                        quickActions: [
                          for (final value in TrackActionIconKind.values.take(
                            5,
                          ))
                            BakaMenuItem(
                              value,
                              value.name,
                              iconWidget: TrackActionIcon(value),
                            ),
                        ],
                        items: [
                          for (final value in [
                            TrackActionIconKind.searchLyrics,
                            TrackActionIconKind.searchCover,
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
      expect(
        find.byType(TrackActionIcon),
        findsNWidgets(TrackActionIconKind.values.length),
      );
      await tester.tap(
        TrackActionIconKind.values.take(5).contains(kind)
            ? find.byTooltip(kind.name)
            : find.text(kind.name),
      );
      await tester.pumpAndSettle();
      expect(selected, kind);
      expect(tester.takeException(), isNull);
    });
  }
}
