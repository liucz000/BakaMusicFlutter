import 'dart:ffi';
import 'dart:convert';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';

import '../data/lyric/lyric_line.dart';
import '../rust/native_library.dart';

/// Only bounded, allocation-free Rust functions run on the UI isolate.
/// Plugin requests and parsing continue to run in background isolates.
class NativeLyricMath {
  static final secondaryAlpha = _lib
      .lookupFunction<
        Double Function(Double, Double, Bool),
        double Function(double, double, bool)
      >('baka_lyric_secondary_alpha', isLeaf: true);
  static final maskAlpha = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Bool, Bool),
        double Function(double, double, double, bool, bool)
      >('baka_lyric_mask_alpha', isLeaf: true);
  static final interludeFrame = _lib
      .lookupFunction<
        Bool Function(Pointer<Uint8>, Bool, Pointer<Double>),
        bool Function(Pointer<Uint8>, bool, Pointer<Double>)
      >('baka_lyric_interlude_frame', isLeaf: true);
  static final interludeMotion = _lib
      .lookupFunction<
        Double Function(Double, Double, Int32),
        double Function(double, double, int)
      >('baka_lyric_interlude_motion', isLeaf: true);
  static final lineAlpha = _lib
      .lookupFunction<
        Double Function(Bool, Bool, Bool, Int32),
        double Function(bool, bool, bool, int)
      >('baka_lyric_line_alpha', isLeaf: true);
  static final sublineMotion = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Int32),
        double Function(double, double, double, int)
      >('baka_lyric_subline_motion', isLeaf: true);
  static final nonDynamic = _lib
      .lookupFunction<
        Bool Function(Pointer<Int32>, UintPtr),
        bool Function(Pointer<Int32>, int)
      >('baka_lyric_non_dynamic', isLeaf: true);
  static final groupOpacity = _lib
      .lookupFunction<Double Function(Bool, Bool), double Function(bool, bool)>(
        'baka_lyric_group_opacity',
        isLeaf: true,
      );
  static final edgeBlur = _lib
      .lookupFunction<
        Double Function(Double, Double, Int32),
        double Function(double, double, int)
      >('baka_lyric_edge_blur', isLeaf: true);
  static final groupBlur = _lib
      .lookupFunction<
        Double Function(Int32, Int32, Int32, Bool, Bool, Bool),
        double Function(int, int, int, bool, bool, bool)
      >('baka_lyric_group_blur', isLeaf: true);
  static final offsetPosition = _lib
      .lookupFunction<
        Int64 Function(Int64, Int64, Bool),
        int Function(int, int, bool)
      >('baka_lyric_offset_position', isLeaf: true);
  static final _glyphPlans = Expando<List<dynamic>>('native lyric glyph plans');
  static final _glyphPlan = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_lyric_glyph_plan');
  static final _free = _lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  static List<dynamic> glyphPlan(LyricLine line) {
    final cached = _glyphPlans[line];
    if (cached != null) return cached;
    final input = jsonEncode({
      'text': line.text,
      'words': [
        for (final w in line.words ?? <LyricWord>[])
          {
            'text': w.text,
            'start': w.startTime.inMicroseconds,
            'duration': w.duration.inMicroseconds,
          },
      ],
    }).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _glyphPlan(input);
      if (output == nullptr) {
        throw StateError('Native lyric glyph planning failed');
      }
      final plan = jsonDecode(output.toDartString()) as List<dynamic>;
      _glyphPlans[line] = plan;
      return plan;
    } finally {
      calloc.free(input);
      if (output != nullptr) _free(output);
    }
  }

  static final masks = _lib
      .lookupFunction<
        Void Function(Pointer<Double>, UintPtr, Double, Pointer<Double>),
        void Function(Pointer<Double>, int, double, Pointer<Double>)
      >('baka_lyric_masks', isLeaf: true);
  static final wordFrames = _lib
      .lookupFunction<
        Void Function(
          Pointer<Double>,
          UintPtr,
          Double,
          Double,
          Double,
          Pointer<Double>,
        ),
        void Function(
          Pointer<Double>,
          int,
          double,
          double,
          double,
          Pointer<Double>,
        )
      >('baka_lyric_word_frames', isLeaf: true);
  static final desktopClock = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Double),
        double Function(double, double, double, double)
      >('baka_desktop_lyric_clock', isLeaf: true);
  static final spring = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Double, Int32),
        double Function(double, double, double, double, int)
      >('baka_lyric_spring', isLeaf: true);
  static final followSpring = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Double, Double, Double, Int32),
        double Function(double, double, double, double, double, double, int)
      >('baka_lyric_follow_spring', isLeaf: true);
  static final lineScale = _lib
      .lookupFunction<
        Double Function(Double, Double, Double, Bool, Bool, Bool, Int32),
        double Function(double, double, double, bool, bool, bool, int)
      >('baka_lyric_line_scale', isLeaf: true);
  static final backgroundMotion = _lib
      .lookupFunction<
        Double Function(Double, Int32),
        double Function(double, int)
      >('baka_lyric_background_motion', isLeaf: true);
  static final followNew = _lib
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Double>, UintPtr, Pointer<Int32>),
        Pointer<Uint8> Function(Pointer<Double>, int, Pointer<Int32>)
      >('baka_lyric_follow_new');
  static final followFrame = _lib
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Double,
          Bool,
          Pointer<Uint8>,
          UintPtr,
          Pointer<Double>,
        ),
        int Function(
          Pointer<Uint8>,
          double,
          bool,
          Pointer<Uint8>,
          int,
          Pointer<Double>,
        )
      >('baka_lyric_follow_frame', isLeaf: true);
  static final followFree = _lib
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('baka_lyric_follow_free');
  static final followCurrentLine = _lib
      .lookupFunction<
        Int32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)
      >('baka_lyric_follow_current_line', isLeaf: true);
  static final _lib = bakaNativeLibrary;
  static final timeline = _lib
      .lookupFunction<
        Int32 Function(Pointer<Double>, UintPtr, Double, Pointer<Uint8>),
        int Function(Pointer<Double>, int, double, Pointer<Uint8>)
      >('baka_lyric_timeline', isLeaf: true);
  static final motion = _lib
      .lookupFunction<
        Double Function(Double, Double, Int32),
        double Function(double, double, int)
      >('baka_lyric_motion', isLeaf: true);
}

class NativeLyricFrame {
  NativeLyricFrame(List<double> boxes, List<double> words)
    : boxCount = boxes.length ~/ 9,
      wordCount = words.length ~/ 2 {
    _boxes = calloc<Double>(boxes.length);
    _words = calloc<Double>(words.length);
    masks = calloc<Double>(boxCount * 5);
    motions = calloc<Double>(wordCount * 3);
    _boxes.asTypedList(boxes.length).setAll(0, boxes);
    _words.asTypedList(words.length).setAll(0, words);
  }
  final int boxCount, wordCount;
  late final Pointer<Double> _boxes, _words, masks, motions;
  void update(Duration time, double amplitude, double activity) {
    NativeLyricMath.masks(
      _boxes,
      boxCount,
      time.inMicroseconds.toDouble(),
      masks,
    );
    NativeLyricMath.wordFrames(
      _words,
      wordCount,
      time.inMicroseconds.toDouble(),
      amplitude,
      activity,
      motions,
    );
  }

  void dispose() {
    calloc.free(_boxes);
    calloc.free(_words);
    calloc.free(masks);
    calloc.free(motions);
  }
}

class NativeLyricSpringParameters {
  const NativeLyricSpringParameters({this.stiffness = 90, this.damping = 15});
  final double stiffness, damping;
  @override
  bool operator ==(Object other) =>
      other is NativeLyricSpringParameters &&
      stiffness == other.stiffness &&
      damping == other.damping;
  @override
  int get hashCode => Object.hash(stiffness, damping);
}

// Flutter queries x/dx again when checking completion in the same tick. The
// simulation inputs are immutable, so retain one sample per query kind. Keep
// independent keys for out-of-order reads, and distinguish signed zero.
mixin _CachedNativeSimulation on Simulation {
  double _xTime = double.nan, _dxTime = double.nan;
  double _x = 0, _dx = 0;

  double _sampleX(double time);
  double _sampleDx(double time);

  @override
  double x(double time) {
    if (time != _xTime || (time == 0 && time.isNegative != _xTime.isNegative)) {
      _x = _sampleX(time);
      _xTime = time;
    }
    return _x;
  }

  @override
  double dx(double time) {
    if (time != _dxTime ||
        (time == 0 && time.isNegative != _dxTime.isNegative)) {
      _dx = _sampleDx(time);
      _dxTime = time;
    }
    return _dx;
  }
}

class NativeLyricSpring extends Simulation with _CachedNativeSimulation {
  NativeLyricSpring(
    this.start,
    this.target,
    this.velocity, {
    this.delay = 0,
    this.parameters = const NativeLyricSpringParameters(),
  });
  final double start, target, velocity, delay;
  final NativeLyricSpringParameters parameters;
  @override
  double _sampleX(double time) => time < delay
      ? start
      : NativeLyricMath.followSpring(
          time - delay,
          start,
          target,
          velocity,
          parameters.stiffness,
          parameters.damping,
          0,
        );
  @override
  double _sampleDx(double time) => time < delay
      ? 0
      : NativeLyricMath.followSpring(
          time - delay,
          start,
          target,
          velocity,
          parameters.stiffness,
          parameters.damping,
          1,
        );
  @override
  bool isDone(double time) =>
      time >= delay && (x(time) - target).abs() < .25 && dx(time).abs() < .25;
}

class NativeLyricScaleSpring extends Simulation with _CachedNativeSimulation {
  NativeLyricScaleSpring(
    this.start,
    this.velocity, {
    required this.active,
    required this.playing,
    required this.background,
  });
  final double start, velocity;
  final bool active, playing, background;
  late final double target = NativeLyricMath.lineScale(
    0,
    start,
    velocity,
    active,
    playing,
    background,
    2,
  );
  @override
  double _sampleX(double time) => NativeLyricMath.lineScale(
    time,
    start,
    velocity,
    active,
    playing,
    background,
    0,
  );
  @override
  double _sampleDx(double time) => NativeLyricMath.lineScale(
    time,
    start,
    velocity,
    active,
    playing,
    background,
    1,
  );
  @override
  bool isDone(double time) =>
      (x(time) - target).abs() < .0001 && dx(time).abs() < .0001;
}

class NativeLyricSublineSimulation extends Simulation {
  NativeLyricSublineSimulation(this.start, this.target);
  final double start, target;
  @override
  double x(double time) =>
      NativeLyricMath.sublineMotion(time, start, target, 0);
  @override
  double dx(double time) =>
      NativeLyricMath.sublineMotion(time, start, target, 1);
  @override
  bool isDone(double time) =>
      time >= NativeLyricMath.sublineMotion(0, start, target, 2);
}

class NativeLyricBackground {
  const NativeLyricBackground(this.line, this.before);
  final int line;
  final bool before;
}

class NativeLyricGroup {
  const NativeLyricGroup(this.main, this.backgrounds);
  final int main;
  final List<NativeLyricBackground> backgrounds;
}

class NativeLyricTimeline {
  Pointer<Double> _input = nullptr;
  Pointer<Uint8> _flags = nullptr;
  int _count = 0;
  void setLines(List<LyricLine> lines) {
    dispose();
    _count = lines.length;
    if (_count == 0) return;
    _input = calloc<Double>(_count * 3);
    _flags = calloc<Uint8>(_count);
    for (var i = 0; i < _count; i++) {
      final l = lines[i];
      _input[i * 3] = l.startTime.inMicroseconds / 1000000;
      _input[i * 3 + 1] =
          (l.startTime +
                  (l.lineDuration ??
                      (i + 1 < _count
                          ? lines[i + 1].startTime - l.startTime
                          : const Duration(seconds: 3))))
              .inMicroseconds /
          1000000;
      _input[i * 3 + 2] = l.isBG ? 1 : 0;
    }
  }

  ({int anchor, Set<int> active}) at(Duration position) {
    if (_count == 0) return (anchor: -1, active: <int>{});
    final anchor = NativeLyricMath.timeline(
      _input,
      _count,
      position.inMicroseconds / 1000000,
      _flags,
    );
    return (
      anchor: anchor,
      active: {
        for (var i = 0; i < _count; i++)
          if (_flags[i] != 0) i,
      },
    );
  }

  void dispose() {
    if (_input != nullptr) calloc.free(_input);
    if (_flags != nullptr) calloc.free(_flags);
    _input = nullptr;
    _flags = nullptr;
    _count = 0;
  }
}

class NativeLyricInterlude {
  const NativeLyricInterlude(
    this.nextGroup,
    this.start,
    this.end,
    this.nextLine,
  );
  final int nextGroup, nextLine;
  final double start, end;
  @override
  bool operator ==(Object other) =>
      other is NativeLyricInterlude &&
      nextGroup == other.nextGroup &&
      nextLine == other.nextLine &&
      start == other.start &&
      end == other.end;
  @override
  int get hashCode => Object.hash(nextGroup, start, end, nextLine);
}

class NativeLyricFollowTimeline {
  Pointer<Uint8> _handle = nullptr;
  Pointer<Uint8> _flags = nullptr;
  Pointer<Double> _output = nullptr;
  int _count = 0;
  List<NativeLyricGroup> groups = const [];
  bool isNonDynamic = true;
  Pointer<Double> _interludeOutput = nullptr;
  Uint8List _flagView = Uint8List(0);
  Uint8List _previousFlags = Uint8List(0);
  Set<int> _active = const {};
  Set<int> _hot = const {};

  void setLines(List<LyricLine> lines) {
    dispose();
    _count = lines.length;
    if (_count == 0) return;
    final input = calloc<Double>(_count * 4);
    final mapping = calloc<Int32>(_count * 2);
    try {
      for (var index = 0; index < _count; index++) {
        final line = lines[index];
        mapping[index] = line.words?.length ?? 0;
        final start = line.startTime.inMicroseconds / 1000000;
        input[index * 4] = start;
        input[index * 4 + 1] = line.lineDuration == null
            ? start - 1
            : start + line.lineDuration!.inMicroseconds / 1000000;
        input[index * 4 + 2] = line.isBG ? 1 : 0;
        input[index * 4 + 3] = line.words?.isNotEmpty == true
            ? line.words!.first.startTime.inMicroseconds / 1000000
            : start;
      }
      isNonDynamic = NativeLyricMath.nonDynamic(mapping, _count);
      _handle = NativeLyricMath.followNew(input, _count, mapping);
      if (_handle == nullptr) throw StateError('Native lyric grouping failed');
      _flags = calloc<Uint8>(_count);
      _flagView = _flags.asTypedList(_count);
      _output = calloc<Double>(3);
      _interludeOutput = calloc<Double>(4);
      final backgrounds = <int, List<NativeLyricBackground>>{};
      for (var index = 0; index < _count; index++) {
        final main = mapping[index * 2];
        final members = backgrounds.putIfAbsent(main, () => []);
        if (index != main) {
          members.add(NativeLyricBackground(index, mapping[index * 2 + 1] < 0));
        }
      }
      groups = List.unmodifiable([
        for (final entry in backgrounds.entries)
          NativeLyricGroup(entry.key, List.unmodifiable(entry.value)),
      ]);
    } catch (_) {
      dispose();
      rethrow;
    } finally {
      calloc.free(input);
      calloc.free(mapping);
    }
  }

  ({
    int anchor,
    int groupAnchor,
    int currentLine,
    Set<int> active,
    Set<int> hot,
    NativeLyricSpringParameters spring,
    NativeLyricInterlude? interlude,
  })
  at(Duration position, {bool seeking = false, bool? restartInterlude}) {
    if (_handle == nullptr) {
      return (
        anchor: -1,
        groupAnchor: -1,
        currentLine: -1,
        active: <int>{},
        hot: <int>{},
        spring: const NativeLyricSpringParameters(),
        interlude: null,
      );
    }
    final anchor = NativeLyricMath.followFrame(
      _handle,
      position.inMicroseconds / 1000000,
      seeking,
      _flags,
      _count,
      _output,
    );
    // Rust still updates flags on every call, including seeks and retained
    // overlaps. Reuse only equal snapshots; time alone cannot identify them.
    if (!listEquals(_flagView, _previousFlags)) {
      final active = <int>{};
      final hot = <int>{};
      for (var index = 0; index < _count; index++) {
        final flags = _flagView[index];
        if (flags & 1 != 0) active.add(index);
        if (flags & 2 != 0) hot.add(index);
      }
      _previousFlags = Uint8List.fromList(_flagView);
      _active = Set.unmodifiable(active);
      _hot = Set.unmodifiable(hot);
    }
    return (
      anchor: anchor,
      currentLine: NativeLyricMath.followCurrentLine(_handle),
      groupAnchor: anchor < 0 ? -1 : _output[0].toInt(),
      interlude:
          NativeLyricMath.interludeFrame(
            _handle,
            restartInterlude ?? seeking,
            _interludeOutput,
          )
          ? NativeLyricInterlude(
              _interludeOutput[0].toInt(),
              _interludeOutput[1],
              _interludeOutput[2],
              _interludeOutput[3].toInt(),
            )
          : null,
      active: _active,
      hot: _hot,
      spring: NativeLyricSpringParameters(
        stiffness: _output[1],
        damping: _output[2],
      ),
    );
  }

  void dispose() {
    if (_handle != nullptr) NativeLyricMath.followFree(_handle);
    _flagView = Uint8List(0);
    _previousFlags = Uint8List(0);
    _active = const {};
    _hot = const {};
    if (_flags != nullptr) calloc.free(_flags);
    if (_output != nullptr) calloc.free(_output);
    if (_interludeOutput != nullptr) calloc.free(_interludeOutput);
    _handle = nullptr;
    _flags = nullptr;
    _output = nullptr;
    _interludeOutput = nullptr;
    _count = 0;
    groups = const [];
    isNonDynamic = true;
  }
}
