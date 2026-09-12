import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_download_icon.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [20.0, 24.0, 26.0]) {
      testWidgets('download vectors follow $brightness theme at $size', (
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
                    TrackDownloadIcon(TrackDownloadIconKind.lyrics),
                    TrackDownloadIcon(TrackDownloadIconKind.cover),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final element in find.byType(TrackDownloadIcon).evaluate()) {
          expect(
            tester.getSize(find.byWidget(element.widget)),
            Size.square(size),
          );
        }
        final paints = tester
            .widgetList<CustomPaint>(
              find.descendant(
                of: find.byType(TrackDownloadIcon),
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

  for (final kind in TrackDownloadIconKind.values) {
    testWidgets('custom $kind menu icon preserves selection', (tester) async {
      TrackDownloadIconKind? selected;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return TextButton(
                    onPressed: () async {
                      selected = await showBakaChoices<TrackDownloadIconKind>(
                        context,
                        title: 'Downloads',
                        items: [
                          for (final value in TrackDownloadIconKind.values)
                            BakaMenuItem(
                              value,
                              value.name,
                              iconWidget: TrackDownloadIcon(value),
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
      expect(find.byType(TrackDownloadIcon), findsNWidgets(2));
      await tester.tap(find.text(kind.name));
      await tester.pumpAndSettle();
      expect(selected, kind);
      expect(tester.takeException(), isNull);
    });
  }
}
