import 'package:baka_music/lyric/lyric_group_view.dart';
import 'package:baka_music/lyric/lyric_viewport.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('geometry changes during build coalesce and tolerate disposal', (
    tester,
  ) async {
    final revision = LyricGeometryRevision();
    var initial = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<int>(
          valueListenable: revision,
          builder: (context, value, child) {
            if (initial) {
              initial = false;
              revision.invalidate();
              revision.invalidate();
            }
            return Text('revision $value');
          },
        ),
      ),
    );
    await tester.pump();
    expect(revision.value, 1);
    expect(find.text('revision 1'), findsOneWidget);
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          revision.invalidate();
          revision.dispose();
          return const SizedBox();
        },
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final frameMs in [8, 16]) {
    testWidgets(
      'animated background geometry retains exact lazy extents at $frameMs ms',
      (tester) async {
        final active = ValueNotifier(false);
        final revision = LyricGeometryRevision();
        final scroll = ScrollController();
        final metrics = LyricViewportMetrics()..reset(200);
        for (var index = 0; index < 200; index++) {
          metrics.recordHeight(index, 80.0 + (index % 3) * 20);
        }
        var beforeHeight = 0.0;
        final seen = <int>{};
        await tester.pumpWidget(
          MaterialApp(
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                height: 240,
                child: ValueListenableBuilder<bool>(
                  valueListenable: active,
                  builder: (context, singing, child) {
                    metrics.recordHeight(
                      0,
                      80 + beforeHeight + (singing ? 50 : 0),
                    );
                    return ValueListenableBuilder<int>(
                      valueListenable: revision,
                      builder: (context, value, child) => ListView.builder(
                        controller: scroll,
                        itemCount: metrics.lineCount,
                        itemExtentBuilder: (index, dimensions) =>
                            metrics.heightAt(index),
                        itemBuilder: (context, index) {
                          seen.add(index);
                          if (index != 0) {
                            return SizedBox(
                              key: ValueKey('row-$index'),
                              height: metrics.heightAt(index),
                            );
                          }
                          return LyricGroupView(
                            group: const NativeLyricGroup(0, [
                              NativeLyricBackground(1, true),
                              NativeLyricBackground(2, false),
                            ]),
                            heights: const [80, 40, 50],
                            active: singing,
                            playing: true,
                            parameters: const NativeLyricSpringParameters(),
                            resumeRevision: 0,
                            alignment: TextAlign.right,
                            onHeightChanged: (height) {
                              beforeHeight = height - 80 - (singing ? 50 : 0);
                              if (metrics.recordHeight(0, height)) {
                                revision.invalidate();
                              }
                            },
                            lineBuilder: (line) => ColoredBox(
                              key: ValueKey('ink-$line'),
                              color: Colors.blue,
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        active.value = true;
        await tester.pump();
        await tester.pump();
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(Duration(milliseconds: frameMs));
          final height = tester.getSize(find.byType(LyricGroupView)).height;
          expect(height, closeTo(metrics.heightAt(0), .51));
          expect(
            tester.getSize(find.byKey(const ValueKey('ink-0'))).height,
            closeTo(80, .51),
          );
          expect(
            tester.getTopLeft(find.byKey(const ValueKey('row-1'))).dy,
            closeTo(height, .51),
          );
          expect(tester.takeException(), isNull);
        }
        expect(metrics.heightAt(0), inExclusiveRange(130, 171));
        final retainedBefore = metrics.heightAt(0) - 130;
        active.value = false;
        await tester.pump();
        expect(metrics.heightAt(0), closeTo(80 + retainedBefore, .51));
        await tester.pumpAndSettle();
        expect(metrics.heightAt(0), closeTo(80, .51));
        final target =
            metrics.centerBeforePadding(150) - metrics.heightAt(150) / 2;
        scroll.jumpTo(target);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('row-150')), findsOneWidget);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('row-150'))).dy,
          closeTo(0, .51),
        );
        expect(seen.length, lessThan(20));
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
        revision.dispose();
        active.dispose();
      },
    );
  }
}
