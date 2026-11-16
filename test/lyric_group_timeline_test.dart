import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

LyricLine line(int start, int end, {bool background = false, int? wordStart}) =>
    LyricLine(
      startTime: Duration(milliseconds: start),
      lineDuration: Duration(milliseconds: end - start),
      text: '$start',
      isBG: background,
      words: wordStart == null
          ? null
          : [
              LyricWord(
                text: '$start',
                startTime: Duration(milliseconds: wordStart),
                duration: const Duration(milliseconds: 100),
              ),
            ],
    );

void main() {
  test('native non-dynamic mode is document-wide and resets with grouping', () {
    final timeline = NativeLyricFollowTimeline();
    addTearDown(timeline.dispose);
    LyricLine row(int count, {bool background = false}) => LyricLine(
      startTime: Duration.zero,
      text: 'plain',
      isBG: background,
      words: List.generate(
        count,
        (index) => LyricWord(
          text: 'word',
          startTime: Duration.zero,
          duration: const Duration(seconds: 1),
        ),
      ),
    );
    timeline.setLines([row(0), row(1)]);
    expect(timeline.isNonDynamic, isTrue);
    expect(NativeLyricMath.groupOpacity(true, false), .2);
    expect(NativeLyricMath.groupOpacity(true, true), .85);
    timeline.setLines([row(1), row(2, background: true)]);
    expect(timeline.isNonDynamic, isFalse);
    expect(NativeLyricMath.groupOpacity(false, false), 1);
    expect(NativeLyricMath.groupOpacity(false, true), .85);
    timeline.setLines([]);
    expect(timeline.isNonDynamic, isTrue);
    expect(timeline.groups, isEmpty);
  });
  test('PC buffers retain ended overlaps until another group is added', () {
    final timeline = NativeLyricFollowTimeline();
    addTearDown(timeline.dispose);
    timeline.setLines([line(0, 500), line(200, 1000), line(800, 1200)]);
    expect(timeline.at(Duration.zero).active, {0});
    expect(timeline.at(const Duration(milliseconds: 200)).anchor, 0);
    expect(timeline.at(const Duration(milliseconds: 200)).currentLine, 1);
    final ended = timeline.at(const Duration(milliseconds: 500));
    expect(ended.active, {0, 1});
    expect(ended.hot, {1});
    expect(ended.anchor, 0);
    expect(ended.currentLine, 1);
    final incoming = timeline.at(const Duration(milliseconds: 800));
    expect(incoming.active, {1, 2});
    expect(incoming.anchor, 1);
    expect(incoming.currentLine, 2);
    final seek = timeline.at(const Duration(milliseconds: 500), seeking: true);
    expect(seek.active, {1});
    expect(seek.anchor, 1);
    expect(seek.currentLine, 1);
  });

  test(
    'background metadata and frame anchors use the same native grouping',
    () {
      final timeline = NativeLyricFollowTimeline();
      addTearDown(timeline.dispose);
      timeline.setLines([
        line(0, 1000, wordStart: 200),
        line(0, 500, background: true, wordStart: 100),
        line(300, 800, background: true, wordStart: 300),
        line(1000, 2000),
      ]);
      expect(timeline.groups.length, 2);
      expect(timeline.groups.first.main, 0);
      expect(timeline.groups.first.backgrounds.map((row) => row.line), [1, 2]);
      expect(timeline.groups.first.backgrounds.map((row) => row.before), [
        true,
        false,
      ]);
      expect(timeline.at(const Duration(milliseconds: 900)).active, {0, 1, 2});
      final next = timeline.at(const Duration(milliseconds: 1000));
      expect(next.anchor, 3);
      expect(next.groupAnchor, 1);
      expect(next.active, {3});
      timeline.setLines([line(0, 100, background: true)]);
      expect(timeline.groups.single.main, 0);
      expect(timeline.groups.single.backgrounds, isEmpty);
      timeline.dispose();
      expect(timeline.at(Duration.zero).anchor, -1);
    },
  );

  test('ordinary plain main lyrics are not cut short by a background line', () {
    final timeline = NativeLyricFollowTimeline();
    addTearDown(timeline.dispose);
    timeline.setLines([
      LyricLine(startTime: Duration.zero, text: 'main'),
      line(200, 400, background: true),
      line(1000, 2000),
    ]);
    expect(timeline.at(const Duration(milliseconds: 900)).active, {0, 1});
  });

  test('native tempo and explicit seeking select the PC spring parameters', () {
    final timeline = NativeLyricFollowTimeline();
    addTearDown(timeline.dispose);
    timeline.setLines([line(0, 100), line(100, 900), line(900, 1900)]);
    expect(
      timeline.at(Duration.zero).spring,
      const NativeLyricSpringParameters(),
    );
    final fast = timeline.at(const Duration(milliseconds: 100)).spring;
    expect(fast.stiffness, closeTo(220, .00001));
    final slow = timeline.at(const Duration(milliseconds: 900)).spring;
    expect(slow.stiffness, closeTo(170, .00001));
    expect(
      timeline.at(const Duration(milliseconds: 950), seeking: true).spring,
      const NativeLyricSpringParameters(),
    );
    final spring = NativeLyricSpring(10, 200, 30, parameters: fast);
    expect(spring.x(0), closeTo(10, .00001));
    expect(spring.dx(0), closeTo(30, .00001));
    expect(spring.isDone(3), isTrue);
    expect(
      spring.x(.1),
      isNot(closeTo(NativeLyricSpring(10, 200, 30).x(.1), .1)),
    );
  });
}
