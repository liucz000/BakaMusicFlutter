// 歌词解析器。自 CyreneMusic `lib/utils/lyric_parser.dart` 复制，
// 带上 PORTING.md §4 的修复：
//   1. findCurrentLineIndex 由 O(n) 线性扫描改为二分
//   2. 翻译匹配由 Duration 精确相等改为 ±50ms 容差（差 1ms 丢翻译）
//   3. [offset:] 标签解析并应用到全部行与逐字时间
//   4. YRC/QRC 逐字正则方向保持上游已正确的版本（YRC 时间在前，QRC 文本在前）
//   5. _heightCache 归 LyricViewport 管（PORTING §5），不在解析层

import 'dart:developer' as developer;

import 'lyric_line.dart';

/// 歌词解析器
class LyricParser {
  /// LRC 时间戳（含毫秒变体），剥离用。
  static final _timestampPattern = RegExp(
    r'\[\d+:\d+\.\d+\]|\[\d+:\d+:\d+\]|\[\d+:\d+\]',
  );

  /// [offset:+/-ms] —— 正值表示歌词提前（整体减去 offset）。
  static final _offsetPattern = RegExp(r'\[offset:([+-]?\d+)\]');

  /// 统一入口：嗅探 rawLrc 格式并解析。
  ///
  /// 各插件 getLyric 都返回 `{rawLrc, translation?, romanization?}`，
  /// 内容格式按平台不同（QRC/YRC/增强 LRC/KRC 解析后/LRC）。
  /// - QRC 与 YRC 的行头都是 `[start,dur]`，字级标签方向不同——先按
  ///   YRC（时间在前）试，解不出逐字再按 QRC（文本在前）。
  /// - 增强型 LRC（A2）：行头时间戳 + 行内 `<mm:ss.xxx>` 词级标签
  ///   （酷我逐字接口就是这个格式）。
  static List<LyricLine> parseAuto(String rawLrc, {String? translation}) {
    if (rawLrc.isEmpty) return const [];
    // Detect per physical line: plugins may mix credits/LRC with QRC/YRC.
    final offset = parseOffset(rawLrc);
    final result = <LyricLine>[];
    for (final raw in rawLrc.replaceAll('\ufeff', '').split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final tagged = '[offset:${offset.inMilliseconds}]\n$line';
      if (RegExp(r'^\[\d+,\d+\]').hasMatch(line)) {
        final body = line.substring(line.indexOf(']') + 1);
        result.addAll(
          RegExp(r'^\s*\(\d+,\d+,\d+\)').hasMatch(body)
              ? parseNeteaseYrcLyric(tagged, translation: translation)
              : body.contains(RegExp(r'<\d+,\d+,\d+>'))
              ? _parseKrcLine(line, offset, translation)
              : parseQQQrcLyric(tagged, translation: translation),
        );
      } else if (RegExp(r'<\d+:\d+(?:\.\d+)?>').hasMatch(line)) {
        result.addAll(parseEnhancedLrc(tagged, translation: translation));
      } else {
        result.addAll(parseNeteaseLyric(tagged, translation: translation));
      }
    }
    result.sort((a, b) => a.startTime.compareTo(b.startTime));
    // Bound synthetic enhanced-LRC final words to the following line.
    for (var i = 0; i + 1 < result.length; i++) {
      final line = result[i];
      final words = line.words;
      if (words == null || words.isEmpty) continue;
      final last = words.last;
      final end = result[i + 1].startTime;
      if (last.duration == const Duration(seconds: 5) &&
          end > last.startTime &&
          end < last.endTime) {
        result[i] = LyricLine(
          startTime: line.startTime,
          text: line.text,
          translation: line.translation,
          lineDuration: end - line.startTime,
          words: [
            ...words.take(words.length - 1),
            LyricWord(
              startTime: last.startTime,
              duration: end - last.startTime,
              text: last.text,
            ),
          ],
        );
      }
    }
    return result;
  }

  static List<LyricLine> _parseKrcLine(
    String line,
    Duration offset,
    String? translation,
  ) {
    final header = RegExp(r'^\[(\d+),(\d+)\]').firstMatch(line)!;
    final start = int.parse(header[1]!);
    final body = line.substring(header.end);
    final tags = RegExp(r'<(\d+),(\d+),\d+>').allMatches(body).toList();
    final words = <LyricWord>[];
    for (var i = 0; i < tags.length; i++) {
      final tag = tags[i];
      words.add(
        LyricWord(
          startTime:
              Duration(milliseconds: start + int.parse(tag[1]!)) - offset,
          duration: Duration(milliseconds: int.parse(tag[2]!)),
          text: body.substring(
            tag.end,
            i + 1 < tags.length ? tags[i + 1].start : body.length,
          ),
        ),
      );
    }
    return [
      LyricLine(
        startTime: Duration(milliseconds: start) - offset,
        text: words.map((w) => w.text).join().trim(),
        words: words,
        lineDuration: Duration(milliseconds: int.parse(header[2]!)),
        translation: translationFor(
          parseTranslationLines(translation),
          Duration(milliseconds: start),
        ),
      ),
    ];
  }

  /// 解析增强型 LRC（A2）：`[00:00.000]<00:00.000>Hello<00:00.102> <...>`
  /// 词级标签给出每个词的起始时间；词时长 = 下一词起点 − 本词起点，
  /// 末词到行尾由行 duration 兜底（下一行起点，由调用方排序后裁剪，
  /// 这里先粗略给到行内最后一个标签 + 2 秒）。
  static List<LyricLine> parseEnhancedLrc(String lyric, {String? translation}) {
    if (lyric.isEmpty) return const [];

    final offset = parseOffset(lyric);
    final translations = parseTranslationLines(translation);
    final wordTag = RegExp(r'<(\d+):(\d+(?:\.\d+)?)>');
    final lines = <LyricLine>[];

    for (final line in lyric.split('\n')) {
      final lineTime = LyricLine.parseTime(line);
      if (lineTime == null) continue;

      final content = line.substring(line.indexOf(']') + 1);
      // 标签修饰其后的文本：首段用行时间，其后每段用前置标签的时间。
      final matches = wordTag.allMatches(content).toList();
      final segments = <(String, Duration)>[];
      var cursor = 0;
      var currentTime = lineTime;
      for (final m in matches) {
        final text = content.substring(cursor, m.start);
        if (text.isNotEmpty) segments.add((text, currentTime));
        currentTime = Duration(
          minutes: int.parse(m.group(1)!),
          milliseconds: ((double.parse(m.group(2)!)) * 1000).round(),
        );
        cursor = m.end;
      }
      final trailing = content.substring(cursor);
      if (trailing.isNotEmpty) segments.add((trailing, currentTime));

      final words = <LyricWord>[];
      final textBuffer = StringBuffer();
      for (var i = 0; i < segments.length; i++) {
        final (text, segStart) = segments[i];
        final segStartAdjusted = segStart - offset;
        var segEndAdjusted = segStartAdjusted + const Duration(seconds: 5);
        if (i + 1 < segments.length) {
          segEndAdjusted = segments[i + 1].$2 - offset;
        }
        final duration = segEndAdjusted - segStartAdjusted;
        // Preserve text even for simultaneous/zero-duration tags.
        words.add(
          LyricWord(
            startTime: segStartAdjusted,
            duration: duration < Duration.zero ? Duration.zero : duration,
            text: text,
          ),
        );
        textBuffer.write(text);
      }

      final fullText = textBuffer.toString().trim();
      if (fullText.isEmpty) continue;
      final adjustedLine = lineTime - offset;
      // 行 duration：末词结束 − 行起点；无词则保持空。
      Duration? lineDuration;
      if (words.isNotEmpty) {
        lineDuration = words.last.endTime - adjustedLine;
      }
      lines.add(
        LyricLine(
          startTime: adjustedLine,
          text: fullText,
          translation: translationFor(translations, lineTime),
          words: words.isNotEmpty ? words : null,
          lineDuration: lineDuration,
        ),
      );
    }

    lines.sort((a, b) => a.startTime.compareTo(b.startTime));
    // 末词兜底 5s 裁剪到下一行起点（行尾不该拖着 5 秒的填充），
    // 同时行 duration 收敛为「末词结束 − 行起点」。
    for (var i = 0; i < lines.length - 1; i++) {
      final words = lines[i].words;
      if (words == null || words.isEmpty) continue;
      final nextStart = lines[i + 1].startTime;
      final last = words.last;
      final trimmed = nextStart - last.startTime;
      if (trimmed <= Duration.zero || trimmed >= last.duration) continue;
      lines[i] = LyricLine(
        startTime: lines[i].startTime,
        text: lines[i].text,
        translation: lines[i].translation,
        words: [
          ...words.sublist(0, words.length - 1),
          LyricWord(
            startTime: last.startTime,
            duration: trimmed,
            text: last.text,
          ),
        ],
        lineDuration: nextStart - lines[i].startTime,
      );
    }
    return lines;
  }

  /// 解析 [offset:] 标签；无标签返回零。
  static Duration parseOffset(String lyric) {
    final match = _offsetPattern.firstMatch(lyric);
    if (match == null) return Duration.zero;
    return Duration(milliseconds: int.parse(match.group(1)!));
  }

  /// 剥离时间戳取正文。
  static String stripTimestamp(String line) =>
      line.replaceAll(_timestampPattern, '').trim();

  /// 解析翻译歌词为 (时间, 文本) 列表（保持原序，供容差匹配）。
  static List<(Duration, String)> parseTranslationLines(String? translation) {
    if (translation == null || translation.isEmpty) return const [];
    final result = <(Duration, String)>[];
    for (final line in translation.split('\n')) {
      for (final stamp in _timestampPattern.allMatches(line)) {
        final time = LyricLine.parseTime(stamp[0]!);
        if (time != null) {
          final text = stripTimestamp(line);
          if (text.isNotEmpty) {
            result.add((time - parseOffset(translation), text));
          }
        }
      }
    }
    return result;
  }

  /// 修复 #2：±50ms 容差取最近翻译（原实现精确相等，差 1ms 丢翻译）。
  static String? translationFor(
    List<(Duration, String)> translations,
    Duration time,
  ) {
    (Duration, String)? nearest;
    var nearestDelta = const Duration(days: 1);
    for (final entry in translations) {
      final delta = (entry.$1 - time).abs();
      if (delta < nearestDelta) {
        nearestDelta = delta;
        nearest = entry;
      }
    }
    if (nearest != null && nearestDelta <= const Duration(milliseconds: 50)) {
      return nearest.$2;
    }
    return null;
  }

  /// 解析网易云音乐 YRC 格式逐字歌词
  /// YRC格式示例: [22310,4300](22310,2880,0)都 (25190,310,0)是(25500,290,0)勇
  static List<LyricLine> parseNeteaseYrcLyric(
    String yrcLyric, {
    String? translation,
  }) {
    if (yrcLyric.isEmpty) return [];

    final offset = parseOffset(yrcLyric);
    final translations = parseTranslationLines(translation);
    final lines = <LyricLine>[];

    for (final line in yrcLyric.split('\n')) {
      if (line.trim().isEmpty) continue;

      try {
        // 跳过元数据行（JSON格式）
        if (line.startsWith('[{')) continue;

        // YRC格式: [startTime,duration](word1Time,word1Duration,0)word1 ...
        final lineTimeMatch = RegExp(r'^\[(\d+),(\d+)\]').firstMatch(line);
        if (lineTimeMatch == null) continue;

        final lineStartMs = int.parse(lineTimeMatch.group(1)!);
        final lineDurationMs = int.parse(lineTimeMatch.group(2)!);
        // 修复 #3：offset 应用到行与逐字时间
        final lineStartTime = Duration(milliseconds: lineStartMs) - offset;
        final lineDuration = Duration(milliseconds: lineDurationMs);

        final words = <LyricWord>[];
        final textBuffer = StringBuffer();

        // 时间在前的字级标签
        final body = line.substring(lineTimeMatch.end);
        final tags = RegExp(r'\((\d+),(\d+),\d+\)').allMatches(body).toList();
        if (tags.isEmpty) textBuffer.write(body);
        if (tags.isNotEmpty) {
          textBuffer.write(body.substring(0, tags.first.start));
        }
        for (var i = 0; i < tags.length; i++) {
          final tag = tags[i];
          final text = body.substring(
            tag.end,
            i + 1 < tags.length ? tags[i + 1].start : body.length,
          );
          words.add(
            LyricWord(
              startTime: Duration(milliseconds: int.parse(tag[1]!)) - offset,
              duration: Duration(milliseconds: int.parse(tag[2]!)),
              text: text,
            ),
          );
          textBuffer.write(text);
        }

        final fullText = textBuffer.toString().trim();
        if (fullText.isNotEmpty) {
          lines.add(
            LyricLine(
              startTime: lineStartTime,
              text: fullText,
              translation: translationFor(
                translations,
                Duration(milliseconds: lineStartMs),
              ),
              words: words.isNotEmpty ? words : null,
              lineDuration: lineDuration,
            ),
          );
        }
      } catch (e) {
        developer.log('YRC解析失败: $line, 错误: $e');
        continue;
      }
    }

    lines.sort((a, b) => a.startTime.compareTo(b.startTime));
    return lines;
  }

  /// 解析 LRC 格式歌词（网易/通用）。
  static List<LyricLine> parseNeteaseLyric(
    String lyric, {
    String? translation,
    String? yrcLyric,
    String? yrcTranslation,
  }) {
    // 有 YRC 逐字则优先；ytlrc 时间戳与 YRC 匹配，优先于 tlyric
    if (yrcLyric != null && yrcLyric.isNotEmpty) {
      final effectiveTranslation =
          (yrcTranslation != null && yrcTranslation.isNotEmpty)
          ? yrcTranslation
          : translation;
      final yrcLines = parseNeteaseYrcLyric(
        yrcLyric,
        translation: effectiveTranslation,
      );
      if (yrcLines.isNotEmpty) return yrcLines;
    }

    if (lyric.isEmpty) return const [];

    final offset = parseOffset(lyric);
    final translations = parseTranslationLines(translation);
    final lines = <LyricLine>[];

    for (final line in lyric.split('\n')) {
      for (final stamp in _timestampPattern.allMatches(line)) {
        final time = LyricLine.parseTime(stamp[0]!);
        if (time != null) {
          final text = stripTimestamp(line);
          if (text.isNotEmpty) {
            final adjusted = time - offset;
            lines.add(
              LyricLine(
                startTime: adjusted,
                text: text,
                translation: translationFor(translations, time),
              ),
            );
          }
        }
      }
    }
    lines.sort((a, b) => a.startTime.compareTo(b.startTime));
    return lines;
  }

  /// 解析 QQ 音乐 QRC 格式逐字歌词
  /// QRC格式示例: [0,354]Tiny (0,27)Giant (27,27)小(55,27)巨(82,27)星
  static List<LyricLine> parseQQQrcLyric(
    String qrcLyric, {
    String? translation,
  }) {
    if (qrcLyric.isEmpty) return [];

    final offset = parseOffset(qrcLyric);
    final translations = parseTranslationLines(translation);
    final lines = <LyricLine>[];

    for (final line in qrcLyric.split('\n')) {
      if (line.trim().isEmpty) continue;

      try {
        // 跳过 LRC 元数据行
        if (line.startsWith('[ti:') ||
            line.startsWith('[ar:') ||
            line.startsWith('[al:') ||
            line.startsWith('[by:') ||
            line.startsWith('[offset:')) {
          continue;
        }

        final lineTimeMatch = RegExp(r'^\[(\d+),(\d+)\]').firstMatch(line);
        if (lineTimeMatch == null) continue;

        final lineStartMs = int.parse(lineTimeMatch.group(1)!);
        final lineDurationMs = int.parse(lineTimeMatch.group(2)!);
        final lineStartTime = Duration(milliseconds: lineStartMs) - offset;
        final lineDuration = Duration(milliseconds: lineDurationMs);

        final words = <LyricWord>[];
        final textBuffer = StringBuffer();

        final contentAfterTimestamp = line.substring(lineTimeMatch.end);

        // QRC：文本在前，时间在后。第三段标志位部分源会省略（两段式）。
        final wordPattern = RegExp(r'([\s\S]*?)\((\d+),(\d+)(?:,\d+)?\)');
        final firstTag = RegExp(r'\((\d+),\d+(?:,\d+)?\)')
            .firstMatch(contentAfterTimestamp);
        final relative =
            firstTag != null && int.parse(firstTag[1]!) < lineStartMs;
        for (final match in wordPattern.allMatches(contentAfterTimestamp)) {
          final wordText = match.group(1)!;
          final timeValue1 = int.parse(match.group(2)!);
          final wordDurationMs = int.parse(match.group(3)!);

          // 自动识别相对/绝对时间
          Duration wordStartTime;
          if (relative) {
            wordStartTime =
                Duration(milliseconds: lineStartMs + timeValue1) - offset;
          } else {
            wordStartTime = Duration(milliseconds: timeValue1) - offset;
          }

          if (wordText.isNotEmpty) {
            words.add(
              LyricWord(
                startTime: wordStartTime,
                duration: Duration(milliseconds: wordDurationMs),
                text: wordText,
              ),
            );
            textBuffer.write(wordText);
          }
        }

        if (words.isEmpty) {
          textBuffer.write(
            contentAfterTimestamp.replaceAll(
              RegExp(r'\(\d+,\d+(?:,\d+)?\)'),
              '',
            ),
          );
        } else {
          // 行尾残余文本：部分源的最后一个字不带时间标签，不能丢。
          final wordTag = RegExp(r'\((\d+),(\d+)(?:,\d+)?\)');
          var lastEnd = 0;
          for (final m in wordTag.allMatches(contentAfterTimestamp)) {
            lastEnd = m.end;
          }
          if (lastEnd < contentAfterTimestamp.length) {
            final trailing = contentAfterTimestamp
                .substring(lastEnd)
                .replaceAll(wordTag, '')
                .trim();
            if (trailing.isNotEmpty) textBuffer.write(trailing);
          }
        }

        final fullText = textBuffer.toString().trim();
        if (fullText.isNotEmpty) {
          lines.add(
            LyricLine(
              startTime: lineStartTime,
              text: fullText,
              translation: translationFor(
                translations,
                Duration(milliseconds: lineStartMs),
              ),
              words: words.isNotEmpty ? words : null,
              lineDuration: lineDuration,
            ),
          );
        }
      } catch (e) {
        developer.log('QRC解析失败: $line, 错误: $e');
        continue;
      }
    }

    lines.sort((a, b) => a.startTime.compareTo(b.startTime));
    return lines;
  }

  /// 解析 QQ 歌词：QRC 优先，回退通用 LRC。
  static List<LyricLine> parseQQLyric(
    String lyric, {
    String? translation,
    String? qrcLyric,
    String? qrcTranslation,
  }) {
    if (qrcLyric != null && qrcLyric.isNotEmpty) {
      final effectiveTranslation =
          (qrcTranslation != null && qrcTranslation.isNotEmpty)
          ? qrcTranslation
          : translation;
      final qrcLines = parseQQQrcLyric(
        qrcLyric,
        translation: effectiveTranslation,
      );
      if (qrcLines.isNotEmpty) return qrcLines;
    }
    return parseNeteaseLyric(lyric, translation: translation);
  }

  /// 解析酷狗歌词（KRC 已在插件侧解为带时间戳文本，同 LRC 通路）。
  static List<LyricLine> parseKugouLyric(String lyric, {String? translation}) {
    return parseNeteaseLyric(lyric, translation: translation);
  }

  /// 修复 #1：二分查找当前行索引（原 O(n) 倒序扫，歌词行数 × 每帧调用）。
  /// 返回最大的 i 使 lyrics[i].startTime <= currentTime；无则 -1。
  static int findCurrentLineIndex(
    List<LyricLine> lyrics,
    Duration currentTime,
  ) {
    var lo = 0;
    var hi = lyrics.length - 1;
    var result = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lyrics[mid].startTime <= currentTime) {
        result = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return result;
  }

  /// 获取当前显示的歌词（带前后几行）
  static List<LyricLine> getCurrentDisplayLines(
    List<LyricLine> lyrics,
    int currentIndex, {
    int beforeCount = 3,
    int afterCount = 5,
  }) {
    if (lyrics.isEmpty || currentIndex < 0) return [];

    final startIndex = (currentIndex - beforeCount).clamp(0, lyrics.length);
    final endIndex = (currentIndex + afterCount + 1).clamp(0, lyrics.length);

    return lyrics.sublist(startIndex, endIndex);
  }
}
