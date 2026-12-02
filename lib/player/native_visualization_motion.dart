import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../rust/native_library.dart';

/// Native FFT mapping and numerical motion. Returned views belong to this
/// instance and are overwritten by its next update; use on one isolate only.
class NativeVisualizationMotion {
  NativeVisualizationMotion() {
    _handle = _new();
    if (_handle == nullptr) throw StateError('Visualizer creation failed');
    try {
      _input = calloc<Uint8>(32768);
      _output = calloc<Double>(_capacity);
    } catch (_) {
      if (_input != nullptr) calloc.free(_input);
      _free(_handle);
      _handle = nullptr;
      rethrow;
    }
  }

  static const _peakOffset = 178 + 4096 * 4;
  static const _capacity = _peakOffset + 64;
  bool _hasFrame = false;
  Pointer<Uint8> _handle = nullptr;
  Pointer<Uint8> _input = nullptr;
  Pointer<Double> _output = nullptr;
  late final Float64List _view = _output.asTypedList(_capacity);
  late final Float64List _standardLevels = Float64List.sublistView(
    _view,
    2,
    66,
  );
  late final Float64List _coverLevels = Float64List.sublistView(_view, 2, 114);
  late final Float64List _strings = Float64List.sublistView(_view, 114, 178);
  late final Float64List _peaks = Float64List.sublistView(_view, _peakOffset);

  /// Packed x, y, radius, opacity tuples, already simulated in viewport units.
  List<double> get particles =>
      Float64List.sublistView(_view, 178, 178 + _view[1].toInt() * 4);
  List<double> get strings => _strings;
  List<double> get peaks => _hasFrame ? _peaks : const [];
  List<double> get levels => _view[0] == 112 ? _coverLevels : _standardLevels;

  List<double> update(
    Uint8List fft,
    int sampleRate,
    int style,
    double seconds,
    double width,
    double height, {
    bool playing = true,
    bool newCapture = true,
  }) {
    if (_handle == nullptr) throw StateError('Disposed visualizer');
    if (fft.length > 32768) throw ArgumentError.value(fft.length, 'fft.length');
    if (newCapture) _input.asTypedList(fft.length).setAll(0, fft);
    if (_update(
          _handle,
          _input,
          newCapture ? fft.length : 0,
          sampleRate,
          style,
          seconds,
          width,
          height,
          playing,
          newCapture,
          _output,
          _capacity,
        ) !=
        0) {
      throw StateError('Visualizer update failed');
    }
    _hasFrame = true;
    return levels;
  }

  void reset() {
    if (_handle == nullptr) return;
    _reset(_handle);
    _hasFrame = false;
    _view.fillRange(0, _capacity, 0);
  }

  void dispose() {
    if (_handle == nullptr) return;
    _free(_handle);
    _handle = nullptr;
    calloc.free(_input);
    calloc.free(_output);
  }

  static final _new = bakaNativeLibrary
      .lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>(
        'baka_visualization_new',
      );
  static final _free = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('baka_visualization_free');
  static final _reset = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('baka_visualization_reset');
  static final _update = bakaNativeLibrary
      .lookupFunction<
        Int32 Function(
          Pointer<Uint8>,
          Pointer<Uint8>,
          UintPtr,
          Int32,
          Uint32,
          Double,
          Double,
          Double,
          Bool,
          Bool,
          Pointer<Double>,
          UintPtr,
        ),
        int Function(
          Pointer<Uint8>,
          Pointer<Uint8>,
          int,
          int,
          int,
          double,
          double,
          double,
          bool,
          bool,
          Pointer<Double>,
          int,
        )
      >('baka_visualization_update');
}
