import 'package:baka_music/features/library/library_icon_badge.dart';
import 'package:baka_music/features/library/library_stat_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final label in ['我喜欢', '最近播放']) {
    testWidgets('$label shares summary styling and remains tappable', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 150,
                  child: LibraryStatCard(
                    icon: Icons.favorite_rounded,
                    value: '123 首',
                    label: label,
                    onPressed: () => taps++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final colors = MiuixTheme.of(tester.element(find.byType(LibraryStatCard)))
          .colors;
      final icon = tester.widget<Icon>(find.byIcon(Icons.favorite_rounded));
      expect(icon.color, colors.onPrimaryContainer);
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byType(LibraryIconBadge),
          matching: find.byType(Container),
        ),
      );
      expect(
        (container.decoration! as BoxDecoration).color,
        colors.primaryContainer,
      );
      expect(
        tester.widget<Text>(find.text(label)).style!.color,
        colors.onSurface,
      );
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });
  }
  for (final width in [320.0, 390.0, 844.0]) {
    for (final scale in [1.0, 2.0]) {
      for (final value in ['13 小时 2 分', '123456 小时 59 分', '123456 hr 59 min']) {
        testWidgets('listening statistic $width/$scale/$value stays complete', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: Scaffold(
                  body: Padding(
                    padding: const EdgeInsets.all(16),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Expanded(
                            child: LibraryStatCard(
                              icon: Icons.play_circle_outline_rounded,
                              value: '123456 次',
                              label: '累计播放',
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: LibraryStatCard(
                              icon: Icons.timer_outlined,
                              value: value,
                              label: '累计聆听',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull);
          final cards = find.byType(LibraryStatCard);
          expect(
            tester.getSize(cards.at(0)).height,
            tester.getSize(cards.at(1)).height,
          );
          final icon = tester.getRect(find.byIcon(Icons.timer_outlined));
          final label = tester.getRect(find.text('累计聆听'));
          final number = tester.getRect(find.text(value));
          expect(icon.center.dy, closeTo(label.center.dy, .01));
          expect(icon.right, lessThan(label.left));
          final badge = tester.getRect(find.byType(LibraryIconBadge).last);
          final headerBottom = label.bottom > badge.bottom
              ? label.bottom
              : badge.bottom;
          expect(number.top - headerBottom, closeTo(8, .01));
          expect(number.left, closeTo(badge.left, .01));
          for (final text in [value, '累计聆听', '123456 次', '累计播放']) {
            final finder = find.text(text);
            final paragraph = tester.renderObject<RenderParagraph>(finder);
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(paragraph.maxLines, isNull);
            expect(paragraph.overflow, isNot(TextOverflow.ellipsis));
            final card = find.ancestor(
              of: finder,
              matching: find.byType(LibraryStatCard),
            );
            final bounds = tester.getRect(card);
            final textBounds = tester.getRect(finder);
            expect(bounds.contains(textBounds.topLeft), isTrue);
            expect(
              bounds.contains(textBounds.bottomRight - const Offset(.01, .01)),
              isTrue,
            );
          }
        });
      }
    }
  }
}
