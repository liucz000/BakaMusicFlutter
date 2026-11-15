import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../data/lyric/lyric_line.dart';
import '../rust/native_library.dart';

/// One native plan per lyric revision. Frames use a reusable numeric buffer;
/// there is no per-frame JSON, parsing, timer, randomization or Dart timeline.
class RealtimePvModel {
  static const frameHeaderSize = 69;
  static const glyphMotionWidth = 14;
  static const graphicsHeaderSize = 6;
  static const graphicsCommandWidth = 12;
  static const graphicsCapacity = 512;
  RealtimePvModel({
    required List<LyricLine> lines,
    required String seed,
    required Duration duration,
  }) {
    final input = jsonEncode({
      'seed': seed,
      'duration': duration.inMicroseconds,
      'lines': [
        for (final line in lines)
          {
            'text': line.text,
            'start': line.startTime.inMicroseconds,
            'duration': line.lineDuration?.inMicroseconds,
            'bg': line.isBG,
            'duet': line.isDuet,
            'words': [
              for (final word in line.words ?? <LyricWord>[])
                {
                  'text': word.text,
                  'start': word.startTime.inMicroseconds,
                  'duration': word.duration.inMicroseconds,
                },
            ],
          },
      ],
    }).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      _handle = _new(input);
      if (_handle == nullptr) throw StateError('PV plan creation failed');
      output = _plan(_handle);
      if (output == nullptr) throw StateError('PV plan reading failed');
      final data = jsonDecode(output.toDartString()) as Map<String, dynamic>;
      if (data['glyph_width'] != glyphMotionWidth ||
          data['graphics_format'] != 1) {
        throw StateError('Incompatible PV glyph frame');
      }
      palettes = [
        for (final colors in data['palettes'] as List)
          (colors as List).cast<int>(),
      ];
      stride = data['stride'] as int;
      motionOffset = data['motion_offset'] as int;
      graphicsOffset = data['graphics_offset'] as int;
      graphicsSize = data['graphics_size'] as int;
      unsynced = data['unsynced'] == true;
      cuts = [
        for (final cut in data['cuts'] as List)
          RealtimePvCut(cut as Map<String, dynamic>, lines),
      ];
      _buffer = calloc<Double>(stride * 4);
      _bufferView = _buffer.asTypedList(stride * 4);
    } catch (_) {
      if (_handle != nullptr) _free(_handle);
      _handle = nullptr;
      rethrow;
    } finally {
      calloc.free(input);
      if (output != nullptr) _stringFree(output);
    }
  }

  Pointer<Uint8> _handle = nullptr;
  Pointer<Double> _buffer = nullptr;
  late final List<double> _bufferView;
  late final int stride;
  late final List<List<int>> palettes;
  late final int motionOffset;
  late final int graphicsOffset, graphicsSize;
  late final bool unsynced;
  late final List<RealtimePvCut> cuts;

  /// Retained foreground lookup; does not overwrite the borrowed frame buffer.
  int primaryAt(Duration position) {
    if (_handle == nullptr) throw StateError('Disposed PV model');
    return _primary(_handle, position.inMicroseconds.toDouble());
  }

  List<double> frame(
    Duration position, {
    required bool reduced,
    Duration? audioPosition,
  }) {
    if (_handle == nullptr) throw StateError('Disposed PV model');
    final count = stride * 4;
    if (_frame(
          _handle,
          position.inMicroseconds.toDouble(),
          (audioPosition ?? position).inMicroseconds.toDouble(),
          reduced,
          _buffer,
          count,
        ) <
        0) {
      throw StateError('PV frame failed');
    }
    return _bufferView;
  }

  void dispose() {
    if (_handle == nullptr) return;
    _free(_handle);
    calloc.free(_buffer);
    _handle = nullptr;
    _buffer = nullptr;
  }

  void setGeometry(int cut, List<double> geometry) {
    if (_handle == nullptr) throw StateError('Disposed PV model');
    final input = calloc<Double>(geometry.length);
    try {
      input.asTypedList(geometry.length).setAll(0, geometry);
      if (_geometry(_handle, cut, input, geometry.length) != 0) {
        throw StateError('Invalid PV shaped geometry');
      }
    } finally {
      calloc.free(input);
    }
  }

  static final _geometry = bakaNativeLibrary
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, UintPtr, Pointer<Double>, UintPtr),
        int Function(Pointer<Uint8>, int, Pointer<Double>, int)
      >('baka_pv_geometry');

  static final _new = bakaNativeLibrary
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Utf8>),
        Pointer<Uint8> Function(Pointer<Utf8>)
      >('baka_pv_new');
  static final _plan = bakaNativeLibrary
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Uint8>),
        Pointer<Utf8> Function(Pointer<Uint8>)
      >('baka_pv_plan');
  static final _frame = bakaNativeLibrary
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Double,
          Double,
          Bool,
          Pointer<Double>,
          UintPtr,
        ),
        int Function(Pointer<Uint8>, double, double, bool, Pointer<Double>, int)
      >('baka_pv_frame', isLeaf: true);
  static final _primary = bakaNativeLibrary
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Double),
        int Function(Pointer<Uint8>, double)
      >('baka_pv_primary', isLeaf: true);
  static final _free = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('baka_pv_free');
  static final _stringFree = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
}

class RealtimePvAudio {
  static final acquire = bakaNativeLibrary
      .lookupFunction<Void Function(), void Function()>(
        'baka_pv_audio_acquire',
      );
  static final release = bakaNativeLibrary
      .lookupFunction<Void Function(), void Function()>(
        'baka_pv_audio_release',
      );
}

class RealtimePvCut {
  RealtimePvCut(Map<String, dynamic> data, List<LyricLine> lines)
    : line = lines[data['line'] as int],
      layout = data['layout'] as int,
      palette = data['palette'] as int,
      previous = data['previous'] as int?,
      entrance = data['entrance'] as int,
      graphics = data['graphics'] == true,
      hold = data['hold'] as int,
      exit = data['exit'] as int,
      camera = data['camera'] as int,
      shapes = [
        for (final shape in data['shapes'] as List)
          (
            (shape[0] as num).toInt(),
            (shape[1] as num).toInt(),
            (shape[2] as num).toInt(),
          ),
      ],
      glyphs = [
        for (final glyph in data['glyphs'] as List)
          ((glyph[0] as num).toInt(), (glyph[1] as num).toInt()),
      ];

  final LyricLine line;
  final int layout, palette;
  final int? previous;
  final int entrance;
  final bool graphics;
  final int hold;
  final int exit;
  final int camera;
  final List<(int, int, int)> shapes;
  final List<(int, int)> glyphs;
}
