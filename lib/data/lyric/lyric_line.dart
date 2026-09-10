// 逐字歌词模型。自 CyreneMusic `lib/models/lyric_line.dart` 原样复制
// （PORTING.md §4.1：88 行纯数据，parseTime 已正确处理 [mm:ss:SS] 两位
// 百分之一秒的坑），仅去掉行尾空行。

/// 逐字歌词中的单个字/词
class LyricWord {
  final Duration startTime;
  final Duration duration;
  final String text;
  final List<LyricWord> ruby;
  final String? romanWord;

  LyricWord({
    required this.startTime,
    required this.duration,
    required this.text,
    this.ruby = const [],
    this.romanWord,
  });

  factory LyricWord.fromAmll(Map<String, dynamic> json) {
    Duration time(Object? v) =>
        Duration(microseconds: (((v as num?) ?? 0) * 1000000).round());
    return LyricWord(
      startTime: time(json['startTime']),
      duration: time(json['endTime']) - time(json['startTime']),
      text: json['text'] as String? ?? '',
      romanWord: json['romanWord'] as String?,
      ruby:
          (json['ruby'] as List?)
              ?.map(
                (v) => LyricWord.fromAmll(Map<String, dynamic>.from(v as Map)),
              )
              .toList() ??
          const [],
    );
  }

  /// 结束时间
  Duration get endTime => startTime + duration;
}

/// 歌词行模型
class LyricLine {
  final Duration startTime;
  final String text;
  final String? romanization;
  final List<LyricWord> romanizationWords;
  final bool isBG;
  final bool isDuet;
  final String? translation; // 翻译歌词
  final List<LyricWord>? words; // 逐字歌词（可选）
  final Duration? lineDuration; // 行持续时间（可选，用于YRC格式）

  LyricLine({
    required this.startTime,
    required this.text,
    this.translation,
    this.romanization,
    this.romanizationWords = const [],
    this.isBG = false,
    this.isDuet = false,
    this.words,
    this.lineDuration,
  });

  /// Desktop AMLL parser boundary uses seconds, Flutter uses Duration.
  factory LyricLine.fromAmll(Map<String, dynamic> json) {
    Duration time(Object? value) =>
        Duration(microseconds: (((value as num?) ?? 0) * 1000000).round());
    final words = json['words'] as List?;
    return LyricLine(
      startTime: time(json['time']),
      text: json['lrc'] as String? ?? '',
      translation: json['translation'] as String?,
      romanization: json['romanization'] as String?,
      romanizationWords: json['hasRomanizationWordTimeline'] == true
          ? (json['romanizationWords'] as List?)
                    ?.map(
                      (v) => LyricWord.fromAmll(
                        Map<String, dynamic>.from(v as Map),
                      ),
                    )
                    .toList() ??
                const []
          : const [],
      isBG: json['isBG'] == true,
      isDuet: json['isDuet'] == true || json['isDuetPartner'] == true,
      lineDuration: json['endTime'] != null
          ? time(json['endTime']) - time(json['time'])
          : time(json['duration']),
      words: json['hasWordTimeline'] == true && words != null
          ? [
              for (final word in words)
                LyricWord.fromAmll(Map<String, dynamic>.from(word as Map)),
            ]
          : null,
    );
  }

  /// 是否包含逐字歌词
  bool get hasWordByWord => words != null && words!.isNotEmpty;

  /// 从时间戳字符串解析 Duration
  static Duration? parseTime(String timeStr) {
    try {
      // LRC 格式支持: [mm:ss.xx], [mm:ss.xxx], 以及部分平台的 [mm:ss:SS]
      // 先尝试匹配常见的小数点毫秒格式
      final dotRegex = RegExp(r'\[(\d+):(\d+)\.(\d+)\]');
      final dotMatch = dotRegex.firstMatch(timeStr);
      if (dotMatch != null) {
        final minutes = int.parse(dotMatch.group(1)!);
        final seconds = int.parse(dotMatch.group(2)!);
        final milliseconds = int.parse(
          dotMatch.group(3)!.padRight(3, '0').substring(0, 3),
        );
        return Duration(
          minutes: minutes,
          seconds: seconds,
          milliseconds: milliseconds,
        );
      }

      // 再尝试匹配冒号作为分隔的毫秒格式 [mm:ss:SS] 或 [mm:ss:SSS]
      final colonRegex = RegExp(r'\[(\d+):(\d+):(\d+)\]');
      final colonMatch = colonRegex.firstMatch(timeStr);
      if (colonMatch != null) {
        final minutes = int.parse(colonMatch.group(1)!);
        final seconds = int.parse(colonMatch.group(2)!);
        final msToken = colonMatch.group(3)!;
        // 一些源返回两位“百分之一秒”，需要转换为毫秒
        // 两位 -> 1/100秒；三位 -> 毫秒；其他长度按右填充到3位处理
        int milliseconds;
        if (msToken.length == 2) {
          // 例如 26 -> 260ms（约等于 26/100 秒）
          milliseconds = int.parse(msToken) * 10;
        } else {
          milliseconds = int.parse(msToken.padRight(3, '0').substring(0, 3));
        }
        return Duration(
          minutes: minutes,
          seconds: seconds,
          milliseconds: milliseconds,
        );
      }

      // 兼容无毫秒的纯时间戳 [mm:ss]
      final noMsRegex = RegExp(r'\[(\d+):(\d+)\]');
      final noMsMatch = noMsRegex.firstMatch(timeStr);
      if (noMsMatch != null) {
        final minutes = int.parse(noMsMatch.group(1)!);
        final seconds = int.parse(noMsMatch.group(2)!);
        return Duration(minutes: minutes, seconds: seconds);
      }
    } catch (e) {
      // 解析失败
    }
    return null;
  }

  @override
  String toString() {
    return '${startTime.inSeconds}s: $text';
  }
}
