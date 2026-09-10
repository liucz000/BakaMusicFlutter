// 歌词管线测试：解析器 5 修复 + LyricClock 外推语义。
// 样例取自真实格式（wy YRC / qq QRC / 通用 LRC）。

import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/data/lyric/lyric_parser.dart';
import 'package:baka_music/lyric/karaoke_progress.dart';
import 'package:baka_music/lyric/lyric_clock.dart';

void main() {
  group('LyricParser.parseNeteaseYrcLyric', () {
    const yrc =
        '[{meta}]\n'
        '[19000,3000](19000,1000,0)晴天 (20000,1000,0)wait (21000,1000,0)呀\n'
        '[23000,2000](23000,2000,0)第二行\n';
    const trans = '[00:19.00]Sunny Day\n[00:23.00]Line Two\n';

    test('translation map covers all lines', () {
      final lines = LyricParser.parseNeteaseYrcLyric(yrc, translation: trans);
      expect(lines[0].translation, 'Sunny Day');
      expect(lines[1].translation, 'Line Two');
    });

    test('parses words time-first and keeps spaces', () {
      final lines = LyricParser.parseNeteaseYrcLyric(yrc);
      expect(lines.length, 2);
      expect(lines[0].words!.length, 3);
      expect(lines[0].words![0].text, '晴天 ');
      expect(lines[0].text, '晴天 wait 呀');
      expect(lines[0].lineDuration, const Duration(milliseconds: 3000));
    });

    test('translation matches with 50ms tolerance (fix #2)', () {
      // 翻译时间戳 19.00 vs 行起点 19.000 → 精确相等本来就能命中；
      // 用 19.02 制造 20ms 偏差，精确相等实现会丢。
      const trans2 = '[00:19.02]Sunny Day\n';
      final lines = LyricParser.parseNeteaseYrcLyric(yrc, translation: trans2);
      expect(lines[0].translation, 'Sunny Day');
      expect(lines[1].translation, isNull);
    });

    test('offset tag shifts all times earlier (fix #3)', () {
      const withOffset = '[offset:1000]\n[yrc]\n[19000,3000](19000,1000,0)晴天\n';
      final lines = LyricParser.parseNeteaseYrcLyric(withOffset);
      expect(lines.single.startTime, const Duration(seconds: 18));
      expect(
        lines.single.words!.single.startTime,
        const Duration(milliseconds: 18000),
      );
    });
  });

  group('LyricParser.parseQQQrcLyric', () {
    // QRC：文本在前，时间在后；相对时间自动识别
    const qrc = '[0,1000]AB(0,400)CD(400,600)呃\n';

    test('parses words text-first with relative offsets', () {
      final lines = LyricParser.parseQQQrcLyric(qrc);
      expect(lines.length, 1);
      expect(lines[0].text, 'ABCD呃');
      final words = lines[0].words!;
      expect(words[0].startTime, Duration.zero);
      expect(words.length, 2);
      expect(words[0].text, 'AB');
      expect(words[1].startTime, const Duration(milliseconds: 400));
    });

    test('skips lrc metadata lines', () {
      final lines = LyricParser.parseQQQrcLyric('[ti:title]\n$qrc');
      expect(lines.length, 1);
    });
  });

  group('LyricParser.parseNeteaseLyric (LRC)', () {
    test('parses lrc with translation', () {
      const lrc = '[00:01.00]first\n[00:05.00]second\n';
      const trans = '[00:01.00]第一句\n';
      final lines = LyricParser.parseNeteaseLyric(lrc, translation: trans);
      expect(lines.length, 2);
      expect(lines[0].translation, '第一句');
      expect(lines[1].translation, isNull);
    });

    test('handles colon-millis variant [mm:ss:SS]', () {
      const lrc = '[00:01:26]two-digit-hundredths\n';
      final lines = LyricParser.parseNeteaseLyric(lrc);
      expect(
        lines.single.startTime,
        const Duration(seconds: 1, milliseconds: 260),
      );
    });
  });

  group('LyricParser.parseEnhancedLrc (kw A2 format)', () {
    const enhanced =
        '[ver:v1.0]\n'
        '[00:00.000]<00:00.000>Hello<00:00.102> <00:00.204>(you)\n'
        '[00:01.640]<00:01.640>Lyrics<00:01.875> by\n';

    test('parses word tags into words and strips them from text', () {
      final lines = LyricParser.parseEnhancedLrc(enhanced);
      expect(lines.length, 2);
      expect(lines[0].text, 'Hello (you)');
      final words = lines[0].words!;
      expect(words.length, 3);
      expect(words[0].text, 'Hello');
      expect(words[0].startTime, Duration.zero);
      expect(words[1].startTime, const Duration(milliseconds: 102));
      expect(words[0].duration, const Duration(milliseconds: 102));
      // 行 duration = 末词结束 − 行起点
      // 末词裁剪到下一行起点 1640ms → 行 duration = 1640 − 0
      expect(lines[0].lineDuration, const Duration(milliseconds: 1640));
    });

    test('parseAuto routes enhanced lrc by tag sniffing', () {
      final lines = LyricParser.parseAuto(enhanced);
      expect(lines.first.hasWordByWord, isTrue);
    });
  });

  group('LyricParser.findCurrentLineIndex (fix #1: binary search)', () {
    final lines = LyricParser.parseNeteaseLyric(
      '[00:10.00]a\n[00:20.00]b\n[00:30.00]c\n[00:40.00]d\n',
    );

    test('before first line', () {
      expect(
        LyricParser.findCurrentLineIndex(lines, const Duration(seconds: 5)),
        -1,
      );
    });

    test('exact hits and between lines', () {
      expect(
        LyricParser.findCurrentLineIndex(lines, const Duration(seconds: 10)),
        0,
      );
      expect(
        LyricParser.findCurrentLineIndex(lines, const Duration(seconds: 25)),
        1,
      );
      expect(
        LyricParser.findCurrentLineIndex(lines, const Duration(minutes: 1)),
        3,
      );
    });
  });

  group('LyricClock.extrapolatePosition', () {
    final t0 = DateTime(2026, 1, 1);

    test('advances by elapsed while playing', () {
      final out = extrapolatePosition(
        lastPosition: const Duration(seconds: 10),
        lastSync: t0,
        now: t0.add(const Duration(milliseconds: 200)),
        isPlaying: true,
      );
      expect(out, const Duration(milliseconds: 10200));
    });

    test('holds at 500ms cap instead of jumping backwards', () {
      final out = extrapolatePosition(
        lastPosition: const Duration(seconds: 10),
        lastSync: t0,
        now: t0.add(const Duration(milliseconds: 800)),
        isPlaying: true,
      );
      expect(out, const Duration(milliseconds: 10500));
    });

    test('does not advance while paused', () {
      final out = extrapolatePosition(
        lastPosition: const Duration(seconds: 10),
        lastSync: t0,
        now: t0.add(const Duration(milliseconds: 200)),
        isPlaying: false,
      );
      expect(out, const Duration(seconds: 10));
    });

    test('never goes backwards on clock jitter', () {
      final out = extrapolatePosition(
        lastPosition: const Duration(seconds: 10),
        lastSync: t0,
        now: t0.subtract(const Duration(milliseconds: 50)),
        isPlaying: true,
      );
      expect(out, const Duration(seconds: 10));
    });
  });

  group('karaoke progress', () {
    final line = LyricParser.parseQQQrcLyric('[0,1000]AB(0,400)CD(400,600)呃\n')
        .single;

    test('word progress clamps 0..1', () {
      expect(wordProgress(line.words![0], Duration.zero), 0);
      expect(
        wordProgress(line.words![0], const Duration(milliseconds: 200)),
        0.5,
      );
      expect(wordProgress(line.words![0], const Duration(seconds: 10)), 1);
    });

    test('aggregate weights by visible chars', () {
      // 'AB ' 3字 + 'CD' 2字 = 5；t=750ms 时 AB 满权重(3) + CD 一半(1) = 4/5
      expect(
        aggregateLineProgress(line, const Duration(milliseconds: 500)),
        closeTo((2 + (100.0 / 600) * 2) / 4, 1e-9),
      );
    });

    test('redraw threshold: ascii fine, cjk coarse', () {
      expect(redrawThreshold('abc'), 0.001);
      expect(redrawThreshold('晴天'), 0.005);
    });
  });
}
