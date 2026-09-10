import 'dart:async';
import 'dart:convert';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../data/lyric/lyric_line.dart';

part 'native_lyric_viewport.dart';
part 'native_lyric_document.dart';

// RenderOpacity quantizes opacity to 8-bit alpha and skips painting at zero.
// 0.001 rounds to zero: awaiting texture consumption then deadlocks forever.
const nativeLyricWarmupOpacity = 1 / 255;

/// Rust owns typography and pixels. Flutter only positions the resulting image
/// or Android texture and exposes the lyric to accessibility services.
class NativeLyricScene {
  static final _lib = DynamicLibrary.open(
    Platform.isAndroid ? 'libbaka_ffi.so' : 'baka_ffi.dll',
  );
  static final _create = _lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_lyric_scene_create');
  static final _freeString = _lib
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  static final _free = _lib
      .lookupFunction<Void Function(Uint64), void Function(int)>(
        'baka_lyric_scene_free',
      );
  static final _pixels = _lib
      .lookupFunction<
        Int32 Function(
          Uint64,
          Double,
          Uint32,
          Uint32,
          Double,
          Double,
          Pointer<Uint8>,
          UintPtr,
        ),
        int Function(int, double, int, int, double, double, Pointer<Uint8>, int)
      >('baka_lyric_scene_pixels');

  NativeLyricScene({
    required LyricLine line,
    required TextStyle style,
    required double width,
    required TextScaler textScaler,
    required TextDirection direction,
    TextAlign textAlign = TextAlign.left,
    this.ratio = 1,
    bool measureOnly = false,
  }) {
    Map<String, Object?> word(LyricWord w) => {
      'text': w.text,
      'start': w.startTime.inMicroseconds,
      'duration': w.duration.inMicroseconds,
      'ruby': w.ruby.map(word).toList(),
    };
    final align = switch (textAlign) {
      TextAlign.start => direction == TextDirection.rtl ? 'right' : 'left',
      TextAlign.end => direction == TextDirection.rtl ? 'left' : 'right',
      _ => textAlign.name,
    };
    final input = jsonEncode({
      'text': line.text,
      'words': (line.words ?? <LyricWord>[]).map(word).toList(),
      'width': width.isFinite ? width : 8192,
      'size': textScaler.scale(style.fontSize ?? 28),
      'height': style.height ?? 1.4,
      'weight': style.fontWeight?.value ?? 400,
      'family': style.fontFamily,
      'measureOnly': measureOnly,
      'ratio': ratio,
      'align': align,
    }).toNativeUtf8();
    Pointer<Utf8> result = nullptr;
    try {
      result = _create(input);
      if (result == nullptr) throw StateError('Native lyric layout failed');
      final data = jsonDecode(result.toDartString()) as Map<String, dynamic>;
      id = data['id'] as int;
      pixelWidth = data['width'] as int;
      pixelHeight = data['height'] as int;
      height = (data['layoutHeight'] as num).toDouble();
      inkWidth = (data['inkWidth'] as num).toDouble();
      padding = (data['padding'] as num).toDouble();
    } finally {
      calloc.free(input);
      if (result != nullptr) _freeString(result);
    }
  }
  NativeLyricScene.viewport() : ratio = 1 {
    final input = '{"viewport":true}'.toNativeUtf8();
    Pointer<Utf8> result = nullptr;
    try {
      result = _create(input);
      if (result == nullptr) throw StateError('Native lyric viewport failed');
      id =
          (jsonDecode(result.toDartString()) as Map<String, dynamic>)['id']
              as int;
      pixelWidth = pixelHeight = 1;
      height = inkWidth = 1;
      padding = 0;
    } finally {
      calloc.free(input);
      if (result != nullptr) _freeString(result);
    }
  }
  late final int id;
  late int pixelWidth, pixelHeight;
  late double height, inkWidth, padding;
  double ratio;
  bool _disposed = false;
  Pointer<Uint8> _buffer = nullptr;
  int _bufferLength = 0;

  Uint8List pixels(
    Duration time,
    Color dim,
    Color bright,
    double amplitude,
    double activity,
  ) {
    if (_disposed) throw StateError('Native lyric scene was disposed');
    final length = pixelWidth * pixelHeight * 4;
    if (_bufferLength < length) {
      if (_buffer != nullptr) calloc.free(_buffer);
      _buffer = calloc<Uint8>(length);
      _bufferLength = length;
    }
    if (_pixels(
          id,
          time.inMicroseconds.toDouble(),
          dim.toARGB32(),
          bright.toARGB32(),
          amplitude * ratio,
          activity,
          _buffer,
          length,
        ) !=
        0) {
      throw StateError('Native lyric composition failed');
    }
    return Uint8List.fromList(_buffer.asTypedList(length));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _free(id);
    if (_buffer != nullptr) calloc.free(_buffer);
  }
}

/// Uses the exact same native paragraph as presentation, including ruby space.
Size measureNativeLyric({
  required String text,
  required TextStyle style,
  required TextScaler textScaler,
  required TextDirection direction,
  double width = 8192,
}) {
  final scene = NativeLyricScene(
    line: LyricLine(startTime: Duration.zero, text: text),
    style: style,
    width: width,
    textScaler: textScaler,
    direction: direction,
    measureOnly: true,
  );
  try {
    return Size(scene.inkWidth, scene.height);
  } finally {
    scene.dispose();
  }
}

class NativeLyricText extends StatefulWidget {
  const NativeLyricText({
    super.key,
    required this.line,
    required this.position,
    required this.style,
    required this.dimColor,
    required this.brightColor,
    this.textAlign = TextAlign.left,
    this.activity = 1,
    this.frozenPosition,
  });
  final LyricLine line;
  final ValueNotifier<Duration> position;
  final TextStyle style;
  final Color dimColor, brightColor;
  final TextAlign textAlign;
  final double activity;
  final Duration? frozenPosition;
  @override
  State<NativeLyricText> createState() => _NativeLyricTextState();
}

class _NativeLyricTextState extends State<NativeLyricText>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('cc.baka.music/native_lyrics');
  NativeLyricScene? _scene;
  Object? _signature;
  Object? _frameSignature;
  int? _texture;
  int? _stagedTexture;
  NativeLyricScene? _stagedScene;
  int? _textureGeneration;
  NativeLyricScene? _presentedScene;
  ui.Image? _image;
  bool _decoding = false;
  bool _dirty = false;
  double _amplitude = 0;
  bool _visible = true;
  int _generation = 0;
  _NativeLyricViewportState? _viewport;
  final _geometry = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = _NativeViewportScope.maybeOf(context);
    if (next != _viewport) {
      _viewport?._rows.remove(this);
      _viewport = next;
      next?._rows.add(this);
    }
  }

  // The previous Flutter frame may still reference these resources. Release
  // them only after a frame has submitted their replacement/removal.
  void _retire(int? texture, ui.Image? image) {
    if (texture == null && image == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      image?.dispose();
      if (texture != null) {
        unawaited(_channel.invokeMethod<void>('dispose', {'texture': texture}));
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.position.addListener(_frame);
  }

  @override
  void didUpdateWidget(NativeLyricText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_frame);
      widget.position.addListener(_frame);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible =
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (_visible) {
      _frameSignature = null;
      _frame();
    }
  }

  void _release() {
    _generation++;
    _retire(_stagedTexture, null);
    _stagedTexture = null;
    _stagedScene = null;
    final texture = _texture;
    _texture = null;
    _textureGeneration = null;
    _presentedScene = null;
    _scene?.dispose();
    _scene = null;
    _retire(texture, _image);
    _image = null;
    _frameSignature = null;
  }

  @override
  void dispose() {
    _viewport?._rows.remove(this);
    widget.position.removeListener(_frame);
    WidgetsBinding.instance.removeObserver(this);
    _release();
    super.dispose();
  }

  Future<void> _attach(NativeLyricScene scene, int generation) async {
    int? texture;
    try {
      texture = await _channel.invokeMethod<int>('create', {
        'width': scene.pixelWidth,
        'height': scene.pixelHeight,
        'scene': scene.id,
        'time': (widget.frozenPosition ?? widget.position.value).inMicroseconds
            .toDouble(),
        'dim': widget.dimColor.toARGB32(),
        'bright': widget.brightColor.toARGB32(),
        'amplitude': _amplitude * scene.ratio,
        'activity': widget.activity,
      });
    } on PlatformException catch (error, stack) {
      if (mounted && generation == _generation) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'native lyrics',
          ),
        );
      }
      return;
    }
    if (!mounted || generation != _generation) {
      if (texture != null) {
        await _channel.invokeMethod<void>('dispose', {'texture': texture});
      }
      return;
    }
    if (texture == null) return;
    // Queueing a producer buffer is not proof the Flutter raster consumer has
    // acquired it. Warm the replacement UNDER the retained presentation first.
    final abandoned = _stagedTexture;
    setState(() {
      _stagedTexture = texture;
      _stagedScene = scene;
    });
    _retire(abandoned, null);
    try {
      await _channel.invokeMethod<void>('awaitConsumed', {'texture': texture});
    } on PlatformException {
      return; // Superseded/disposed staging texture.
    }
    if (!mounted || generation != _generation) {
      if (_stagedTexture == texture) {
        setState(() {
          _stagedTexture = null;
          _stagedScene = null;
        });
        _retire(texture, null);
      }
      return;
    }
    final previous = _texture;
    setState(() {
      _stagedTexture = null;
      _stagedScene = null;
      _texture = texture;
      _textureGeneration = generation;
      _presentedScene = scene;
    });
    _retire(previous, null);
    _frameSignature = null;
    _frame();
  }

  void _frame() {
    if (_viewport != null) {
      WidgetsBinding.instance.ensureVisualUpdate();
      return; // The viewport samples one atomic frame.
    }
    if (!mounted || !_visible || _scene == null) return;
    final scene = _scene!;
    final time = widget.frozenPosition ?? widget.position.value;
    final dynamic =
        widget.line.hasWordByWord &&
        (widget.dimColor != widget.brightColor || _amplitude > 0);
    final signature = (
      scene.id,
      dynamic ? time : Duration.zero,
      widget.dimColor,
      widget.brightColor,
      _amplitude,
      widget.activity,
    );
    if (signature == _frameSignature) return;
    if (Platform.isAndroid) {
      if (_texture == null || _textureGeneration != _generation) return;
      _frameSignature = signature;
      unawaited(
        _channel.invokeMethod<void>('frame', {
          'texture': _texture,
          'scene': scene.id,
          'time': time.inMicroseconds.toDouble(),
          'dim': widget.dimColor.toARGB32(),
          'bright': widget.brightColor.toARGB32(),
          'amplitude': _amplitude * scene.ratio,
          'activity': widget.activity,
        }),
      );
    } else {
      if (_decoding) {
        _dirty = true;
        return;
      }
      _frameSignature = signature;
      _decoding = true;
      final generation = _generation;
      final bytes = scene.pixels(
        time,
        widget.dimColor,
        widget.brightColor,
        _amplitude,
        widget.activity,
      );
      ui.decodeImageFromPixels(
        bytes,
        scene.pixelWidth,
        scene.pixelHeight,
        ui.PixelFormat.rgba8888,
        (image) {
          _decoding = false;
          if (!mounted || generation != _generation) {
            image.dispose();
          } else {
            setState(() {
              _retire(null, _image);
              _image = image;
              _presentedScene = scene;
            });
          }
          if (_dirty && mounted) {
            _dirty = false;
            _frameSignature = null;
            _frame();
          }
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final ratio = MediaQuery.devicePixelRatioOf(context).clamp(.5, 5.0);
      _amplitude = MediaQuery.disableAnimationsOf(context)
          ? 0
          : widget.activity *
                scaler.scale(widget.style.fontSize ?? 28) *
                (widget.line.isBG ? .1 : .05);
      // Color/activity changes never invalidate glyph shaping or raster caches.
      final signature = (
        widget.line.text,
        jsonEncode([
          for (final w in widget.line.words ?? <LyricWord>[])
            [
              w.text,
              w.startTime.inMicroseconds,
              w.duration.inMicroseconds,
              for (final r in w.ruby)
                [r.text, r.startTime.inMicroseconds, r.duration.inMicroseconds],
            ],
        ]),
        widget.style.fontSize,
        widget.style.fontWeight,
        widget.style.fontFamily,
        widget.style.height,
        constraints.maxWidth,
        scaler,
        direction,
        widget.textAlign,
        ratio,
      );
      if (_signature != signature) {
        _generation++;
        _scene?.dispose();
        _frameSignature = null;
        _signature = signature;
        _scene = NativeLyricScene(
          line: widget.line,
          style: widget.style,
          width: constraints.maxWidth,
          textScaler: scaler,
          direction: direction,
          textAlign: widget.textAlign,
          ratio: ratio,
        );
        if (Platform.isAndroid && _viewport == null) {
          // A line transition is a pixel update, not a texture lifetime change.
          // Keep the consumer attached whenever the backing size is unchanged.
          if (_texture != null &&
              _presentedScene?.pixelWidth == _scene!.pixelWidth &&
              _presentedScene?.pixelHeight == _scene!.pixelHeight) {
            _textureGeneration = _generation;
            _presentedScene = _scene;
          } else {
            unawaited(_attach(_scene!, _generation));
          }
        }
      }
      final scene = _scene!;
      if (_viewport != null) {
        return Semantics(
          label: widget.line.text,
          child: SizedBox(
            key: _geometry,
            width: constraints.maxWidth,
            height: scene.height,
          ),
        );
      }
      final presented = _presentedScene ?? scene;
      WidgetsBinding.instance.addPostFrameCallback((_) => _frame());
      return Semantics(
        label: widget.line.text,
        child: SizedBox(
          width: constraints.maxWidth,
          height: scene.height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (_stagedTexture != null && _stagedScene != null)
                Positioned(
                  left: -_stagedScene!.padding,
                  top: -_stagedScene!.padding,
                  width: _stagedScene!.pixelWidth / _stagedScene!.ratio,
                  height: _stagedScene!.pixelHeight / _stagedScene!.ratio,
                  // Nonzero opacity keeps the texture in the raster pass;
                  // zero would skip consumption and deadlock the ready fence.
                  child: Opacity(
                    opacity: nativeLyricWarmupOpacity,
                    child: Texture(
                      textureId: _stagedTexture!,
                      filterQuality: FilterQuality.low,
                    ),
                  ),
                ),
              Positioned(
                left: -presented.padding,
                top: -presented.padding,
                width: presented.pixelWidth / presented.ratio,
                height: presented.pixelHeight / presented.ratio,
                child: _texture != null
                    ? Texture(
                        textureId: _texture!,
                        filterQuality: FilterQuality.low,
                      )
                    : RawImage(
                        image: _image,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.low,
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Static lyric roles share the native renderer without a playback listener.
class NativePlainLyric extends StatelessWidget {
  const NativePlainLyric(
    this.text, {
    super.key,
    required this.style,
    this.textAlign = TextAlign.left,
  });
  static final _position = ValueNotifier(Duration.zero);
  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  @override
  Widget build(BuildContext context) => NativeLyricText(
    line: LyricLine(startTime: Duration.zero, text: text),
    position: _position,
    style: style,
    dimColor: style.color ?? Colors.white,
    brightColor: style.color ?? Colors.white,
    activity: 0,
    textAlign: textAlign,
  );
}
