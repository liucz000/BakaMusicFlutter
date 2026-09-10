// 卡拉OK填充的进度计算与重绘阈值（PORTING §2.2 的数值决策，上游调过不要改）：
//   重绘阈值：ASCII 0.001（按字母切分粒度细）/ CJK 0.005（整字填充放大 5 倍省重绘）
//   进度外推上限：500ms（在 LyricClock 里）

import 'package:characters/characters.dart';

import '../data/lyric/lyric_line.dart';

/// 重绘阈值：变化小于阈值时不重绘。ASCII 按字母切，粒度细；CJK 整字，放大 5 倍。
double redrawThreshold(String text) {
  final hasAscii = text.codeUnits.any((c) => c < 0x2E80);
  return hasAscii ? 0.001 : 0.005;
}

/// 整行进度 0..1。行 duration 缺失时用下一行起点兜底由调用方处理，
/// 这里只做纯计算：无 duration 返回 -1 表示「无法逐行计时」。
double lineProgressOf(LyricLine line, Duration position) {
  final duration = line.lineDuration;
  if (duration == null || duration <= Duration.zero) return -1;
  final sinceMs = (position - line.startTime).inMilliseconds;
  final durationMs = duration.inMilliseconds;
  if (sinceMs <= 0) return 0;
  if (sinceMs >= durationMs) return 1;
  return sinceMs / durationMs;
}

/// 当前正在唱的词下标；不在任何词的时间窗内返回 -1。
int currentWordIndex(LyricLine line, Duration position) {
  final words = line.words;
  if (words == null) return -1;
  for (var i = 0; i < words.length; i++) {
    if (position >= words[i].startTime && position < words[i].endTime) {
      return i;
    }
  }
  return -1;
}

/// 单词进度 0..1。
double wordProgress(LyricWord word, Duration position) {
  final sinceMs = (position - word.startTime).inMilliseconds;
  final durationMs = word.duration.inMilliseconds;
  if (durationMs <= 0) return position >= word.startTime ? 1 : 0;
  if (sinceMs <= 0) return 0;
  if (sinceMs >= durationMs) return 1;
  return sinceMs / durationMs;
}

/// 整行聚合进度（KaraokeFill 的 ShaderMask 用）：
/// 已唱完的词贡献满进度，当前词贡献部分进度。
double aggregateLineProgress(LyricLine line, Duration position) {
  final words = line.words;
  if (words == null || words.isEmpty) return lineProgressOf(line, position);
  var sungChars = 0.0;
  var totalChars = 0;
  for (final word in words) {
    // 用字符数而不是字节数，中英文权重一致；部分进度用小数累加，
    // round 会把两字词的中间进度舍成 0。
    totalChars += word.text.characters.length;
    sungChars += word.text.characters.length * wordProgress(word, position);
  }
  if (totalChars == 0) return 0;
  return (sungChars / totalChars).clamp(0.0, 1.0);
}
