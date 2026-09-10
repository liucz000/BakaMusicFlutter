part of 'native_lyric_text.dart';

/// Immutable document + presentation preferences. No line activity/layout state
/// lives here: both windows use the same Rust document state machine.
class NativeLyricDocumentData {
  NativeLyricDocumentData({
    required this.lines,
    required this.position,
    this.options = const {},
  });
  final List<LyricLine> lines;
  final ValueListenable<Duration> position;
  final Map<String, Object?> options;
  static final _encoded = Expando<List<Object?>>('native lyric documents');
  List<Object?> get wireLines => _encoded[lines] ??= [
    for (final line in lines)
      {
        'text': line.text,
        'start': line.startTime.inMicroseconds,
        if (line.lineDuration != null && line.lineDuration! > Duration.zero)
          'duration': line.lineDuration!.inMicroseconds,
        'bg': line.isBG,
        'duet': line.isDuet,
        'words': (line.words ?? []).map(_word).toList(),
        'translation': line.translation,
        'romanization': line.romanization,
        'romanizationWords': line.romanizationWords.map(_word).toList(),
      },
  ];
  static Map<String, Object?> _word(LyricWord w) => {
    'text': w.text,
    'start': w.startTime.inMicroseconds,
    'duration': w.duration.inMicroseconds,
    'ruby': w.ruby.map(_word).toList(),
  };
}

class NativeLyricDocumentStatus {
  const NativeLyricDocumentStatus({
    this.anchor = -1,
    this.selected = -1,
    this.manual = false,
    this.selectedTime = Duration.zero,
    this.stackHeight = 0,
  });
  final int anchor, selected;
  final bool manual;
  final Duration selectedTime;
  final double stackHeight;
}

/// Gesture commands, and a read-only projection of Rust state for UI controls.
class NativeLyricDocumentController
    extends ValueNotifier<NativeLyricDocumentStatus> {
  NativeLyricDocumentController() : super(const NativeLyricDocumentStatus());
  _NativeLyricViewportState? _owner;
  void beginDrag() => _owner?._documentEvent(4, 0);
  void drag(double dy) => _owner?._documentEvent(1, dy);
  void endDrag() => _owner?._documentEvent(5, 0);
  void select(double y) => _owner?._documentEvent(2, y);
  void follow() => _owner?._documentEvent(3, 0);
}
