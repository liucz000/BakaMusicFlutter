import '../data/lyric/lyric_line.dart';

/// Shared wire format; all persistence has a single owner in the main engine.
class DesktopLyricSettings {
  const DesktopLyricSettings({
    this.enabled = false,
    this.locked = false,
    this.wordByWord = true,
    this.fontSize = 24,
    this.opacity = .35,
    this.width = .9,
    this.translation = true,
    this.romanization = false,
    this.hideWhenPaused = false,
    this.color = 0xFF8CE9FF,
    this.unsungColor = 0xFFFFFFFF,
    this.backgroundColor = 0xFF000000,
    this.customPresets = const {},
    this.colorEditorTab = 0,
  });
  final bool enabled, locked, translation, romanization, hideWhenPaused;
  final bool wordByWord;
  final double fontSize, opacity, width;
  final int color, unsungColor, backgroundColor;
  final Map<String, DesktopLyricPreset> customPresets;
  final int colorEditorTab;

  /// Notification taps unlock an active overlay before toggling visibility.
  Map<String, dynamic> get notificationTapChanges => enabled && locked
      ? {'locked': false}
      : {'enabled': !enabled, 'locked': false};

  factory DesktopLyricSettings.fromMap(Map<dynamic, dynamic> m) {
    double number(String key, double fallback, double min, double max) {
      final n = m[key];
      return n is num && n.isFinite ? n.toDouble().clamp(min, max) : fallback;
    }

    return DesktopLyricSettings(
      colorEditorTab: m['colorEditorTab'] is int
          ? (m['colorEditorTab'] as int).clamp(0, 2)
          : 0,
      backgroundColor: m['backgroundColor'] is int
          ? (m['backgroundColor'] as int) | 0xFF000000
          : 0xFF000000,
      customPresets: Map.unmodifiable({
        if (m['customPresets'] is Map)
          for (final entry in (m['customPresets'] as Map).entries)
            if (int.tryParse(entry.key.toString()) case final int index)
              if (index >= 0 &&
                  index < desktopLyricColorPresets.length &&
                  entry.value is Map)
                '$index': DesktopLyricPreset.fromMap(
                  entry.value as Map,
                  desktopLyricColorPresets[index],
                ),
      }),
      enabled: m['enabled'] == true,
      locked: m['locked'] == true,
      wordByWord: m['wordByWord'] != false,
      fontSize: number('fontSize', 24, 8, 44),
      opacity: number('opacity', .35, 0, .85),
      width: number('width', .9, .25, 1),
      translation: m['translation'] != false,
      romanization: m['romanization'] == true,
      hideWhenPaused: m['hideWhenPaused'] == true,
      color: m['color'] is int ? (m['color'] as int) | 0xFF000000 : 0xFF8CE9FF,
      unsungColor: m['unsungColor'] is int
          ? (m['unsungColor'] as int) | 0xFF000000
          : 0xFFFFFFFF,
    );
  }
  Map<String, dynamic> toMap() => {
    'backgroundColor': backgroundColor,
    'colorEditorTab': colorEditorTab,
    'customPresets': customPresets.map(
      (key, value) => MapEntry(key, value.toMap()),
    ),
    'enabled': enabled,
    'locked': locked,
    'wordByWord': wordByWord,
    'fontSize': fontSize,
    'opacity': opacity,
    'width': width,
    'translation': translation,
    'romanization': romanization,
    'hideWhenPaused': hideWhenPaused,
    'color': color,
    'unsungColor': unsungColor,
  };
  DesktopLyricSettings patch(Map<dynamic, dynamic> changes) =>
      DesktopLyricSettings.fromMap({...toMap(), ...changes});
}

/// Lossless AMLL transport; no parsing or timing policy at this boundary.
Map<String, dynamic> desktopLyricLine(LyricLine line) {
  Map<String, dynamic> word(LyricWord w) => {
    'text': w.text,
    'startTime': w.startTime.inMicroseconds / 1e6,
    'endTime': w.endTime.inMicroseconds / 1e6,
    'romanWord': w.romanWord,
    'ruby': w.ruby.map(word).toList(),
  };
  return {
    'time': line.startTime.inMicroseconds / 1e6,
    'duration': line.lineDuration?.inMicroseconds == null
        ? 3.0
        : line.lineDuration!.inMicroseconds / 1e6,
    'lrc': line.text,
    'translation': line.translation,
    'romanization': line.romanization,
    'isBG': line.isBG,
    'isDuet': line.isDuet,
    'hasWordTimeline': line.hasWordByWord,
    'words': line.words?.map(word).toList(),
    'hasRomanizationWordTimeline': line.romanizationWords.isNotEmpty,
    'romanizationWords': line.romanizationWords.map(word).toList(),
  };
}

class DesktopLyricPreset {
  const DesktopLyricPreset({
    required this.name,
    required this.sung,
    required this.unsung,
    this.background = 0xFF000000,
  });
  final String name;
  final int sung, unsung, background;
  factory DesktopLyricPreset.fromMap(Map m, DesktopLyricPreset fallback) {
    int color(String key, int value) =>
        m[key] is int ? (m[key] as int) | 0xFF000000 : value;
    return DesktopLyricPreset(
      name: fallback.name,
      sung: color('color', fallback.sung),
      unsung: color('unsungColor', fallback.unsung),
      background: color('backgroundColor', fallback.background),
    );
  }
  Map<String, dynamic> toMap() => {
    'color': sung,
    'unsungColor': unsung,
    'backgroundColor': background,
  };
}

const desktopLyricColorPresets = [
  DesktopLyricPreset(name: '冰蓝 / 白色', sung: 0xFF8CE9FF, unsung: 0xFFFFFFFF),
  DesktopLyricPreset(name: '金黄 / 淡蓝', sung: 0xFFFFD54F, unsung: 0xFF90CAF9),
  DesktopLyricPreset(name: '青绿 / 粉红', sung: 0xFF69F0AE, unsung: 0xFFF48FB1),
  DesktopLyricPreset(name: '粉红 / 天蓝', sung: 0xFFFF80AB, unsung: 0xFF80D8FF),
  DesktopLyricPreset(name: '白色 / 橙色', sung: 0xFFFFFFFF, unsung: 0xFFFFAB40),
];
