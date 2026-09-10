import 'dart:ffi';
import 'dart:convert';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/physics.dart';

import '../data/lyric/lyric_line.dart';

/// Only bounded, allocation-free Rust functions run on the UI isolate.
/// Plugin requests and parsing continue to run in background isolates.
class NativeLyricMath {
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
  static final _lib = DynamicLibrary.open(
    Platform.isAndroid ? 'libbaka_ffi.so' : 'baka_ffi.dll',
  );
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

class NativeLyricSpring extends Simulation {
  NativeLyricSpring(this.start, this.target, this.velocity, {this.delay = 0});
  final double start, target, velocity, delay;
  @override
  double x(double time) => time < delay
      ? start
      : NativeLyricMath.spring(time - delay, start, target, velocity, 0);
  @override
  double dx(double time) => time < delay
      ? 0
      : NativeLyricMath.spring(time - delay, start, target, velocity, 1);
  @override
  bool isDone(double time) =>
      time >= delay && (x(time) - target).abs() < .25 && dx(time).abs() < .25;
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
