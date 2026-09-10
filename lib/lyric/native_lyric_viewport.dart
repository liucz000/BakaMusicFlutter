part of 'native_lyric_text.dart';

/// One retained native surface for the entire lyric viewport. Descendant text
/// widgets supply layout/semantics only; Rust owns the atomic pixel composition.
/// Scrolling, row springs and clipping are sampled after layout, including rows
/// below repaint boundaries. No row owns an Android texture in this scope.
class NativeLyricViewport extends StatefulWidget {
  const NativeLyricViewport({
    super.key,
    required this.child,
    this.document,
    this.controller,
  });
  final NativeLyricDocumentData? document;
  final NativeLyricDocumentController? controller;
  final Widget child;
  @override
  State<NativeLyricViewport> createState() => _NativeLyricViewportState();
}

class _NativeViewportScope extends InheritedWidget {
  const _NativeViewportScope({required this.owner, required super.child});
  final _NativeLyricViewportState owner;
  static _NativeLyricViewportState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_NativeViewportScope>()?.owner;
  @override
  bool updateShouldNotify(_NativeViewportScope oldWidget) =>
      owner != oldWidget.owner;
}

class _NativeLyricViewportState extends State<NativeLyricViewport>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _channel = MethodChannel('cc.baka.music/native_lyrics');
  static final _update = NativeLyricScene._lib
      .lookupFunction<
        Int32 Function(Uint64, Uint32, Uint32, Pointer<Double>, UintPtr),
        int Function(int, int, int, Pointer<Double>, int)
      >('baka_lyric_viewport_update');
  static final _setDocument = NativeLyricScene._lib
      .lookupFunction<
        Int32 Function(Uint64, Pointer<Utf8>),
        int Function(int, Pointer<Utf8>)
      >('baka_lyric_document_set');
  static final _frameDocument = NativeLyricScene._lib
      .lookupFunction<
        Int32 Function(Uint64, Double, Double, Int32, Double, Pointer<Double>),
        int Function(int, double, double, int, double, Pointer<Double>)
      >('baka_lyric_document_frame');
  final _documentTime = Stopwatch()..start();
  late final Ticker _documentTicker = createTicker((_) {});
  final Pointer<Double> _documentStatus = calloc<Double>(8);
  Object? _documentSignature;
  final _rows = <_NativeLyricTextState>{};
  final _geometry = GlobalKey();
  NativeLyricScene? _scene;
  Pointer<Double> _records = nullptr;
  int _capacity = 0;
  List<double> _last = const [];
  int? _texture;
  ui.Image? _image;
  bool _creating = false, _decoding = false, _dirty = false;
  bool _ready = false, _visible = true, _enabled = true;
  double _ratio = 1;
  int _submissions = 0;
  @visibleForTesting
  int? get debugSceneId => _scene?.id;
  @visibleForTesting
  int get debugLayerCount => _last.length ~/ 16;
  @visibleForTesting
  int get debugSubmissionCount => _submissions;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.document?.position.addListener(_documentChanged);
    widget.controller?._owner = this;
    // No perpetual ticker. Observe frames already requested by playback/scroll.
    // The callback cannot be removed, so retain only a weak owner reference.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _collect();
    });
    final owner = WeakReference(this);
    SchedulerBinding.instance.addPersistentFrameCallback((_) {
      final state = owner.target;
      if (state == null ||
          !state.mounted ||
          !state._visible ||
          !state._enabled) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final state = owner.target;
        if (state != null && state.mounted) state._collect();
      });
    });
  }

  void _documentChanged() => WidgetsBinding.instance.ensureVisualUpdate();

  @override
  void didUpdateWidget(covariant NativeLyricViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document?.position != widget.document?.position) {
      oldWidget.document?.position.removeListener(_documentChanged);
      widget.document?.position.addListener(_documentChanged);
    }
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._owner == this) {
        oldWidget.controller?._owner = null;
      }
      widget.controller?._owner = this;
    }
  }

  void _collectDocument(int width, int height, Size logicalSize) {
    final data = widget.document!;
    final options = {...data.options};
    options['size'] = MediaQuery.textScalerOf(context)
        .scale((options['size'] as num?)?.toDouble() ?? 28);
    options['reduceMotion'] = MediaQuery.disableAnimationsOf(context);
    final signature = (data.lines, jsonEncode(options), width, height, _ratio);
    final scene = _scene ??= NativeLyricScene.viewport();
    if (signature != _documentSignature) {
      final input = jsonEncode({
        ...options,
        'lines': data.wireLines,
        'width': logicalSize.width,
        'height': logicalSize.height,
        'ratio': _ratio,
      }).toNativeUtf8();
      try {
        if (_setDocument(scene.id, input) != 0) {
          throw StateError('Native lyric document rejected');
        }
      } finally {
        calloc.free(input);
      }
      _documentSignature = signature;
      scene.pixelWidth = width;
      scene.pixelHeight = height;
      scene.ratio = _ratio;
      _dirty = true;
    }
    _documentEvent(0, 0);
  }

  void _documentEvent(int event, double value) {
    if (!mounted ||
        _scene == null ||
        widget.document == null ||
        _documentSignature == null) {
      return;
    }
    final code = _frameDocument(
      _scene!.id,
      widget.document!.position.value.inMicroseconds.toDouble(),
      _documentTime.elapsedMicroseconds / 1000,
      event,
      value,
      _documentStatus,
    );
    if (code < 0) throw StateError('Native lyric document frame failed');
    final out = _documentStatus.asTypedList(8);
    final controller = widget.controller;
    if (controller != null) {
      final old = controller.value;
      if (old.anchor != out[0].toInt() ||
          old.selected != out[1].toInt() ||
          old.manual != (out[2] != 0) ||
          old.stackHeight != out[5] ||
          old.selectedTime.inMicroseconds != out[3].round()) {
        controller.value = NativeLyricDocumentStatus(
          anchor: out[0].toInt(),
          selected: out[1].toInt(),
          manual: out[2] != 0,
          selectedTime: Duration(microseconds: out[3].round()),
          stackHeight: out[5],
        );
      }
    }
    // Rust decides whether release/spring/manual-timeout state needs another frame.
    if (out[4] != 0 && _visible && _enabled) {
      if (!_documentTicker.isActive) _documentTicker.start();
    } else {
      _documentTicker.stop();
    }
    if (code > 0 || _dirty) {
      _dirty = false;
      _submissions++;
      _present();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ratio = MediaQuery.devicePixelRatioOf(context).clamp(.5, 5.0);
    _enabled = TickerMode.valuesOf(context).enabled;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible =
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (_visible) {
      _last = const [];
      _dirty = true;
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _collect() {
    if (!_visible || !_enabled) return;
    final root = _geometry.currentContext?.findRenderObject();
    if (root is! RenderBox ||
        !root.attached ||
        !root.hasSize ||
        root.size.isEmpty) {
      return;
    }
    // Retained PageView pages and offstage routes must not submit hidden frames.
    RenderObject? ancestor = root;
    while (ancestor != null) {
      if (ancestor is RenderOffstage && ancestor.offstage) return;
      ancestor = ancestor.parent;
    }
    final width = (root.size.width * _ratio).ceil();
    final height = (root.size.height * _ratio).ceil();
    if (widget.document != null) {
      _collectDocument(width, height, root.size);
      return;
    }
    final values = <double>[];
    for (final row in _rows) {
      final scene = row._scene;
      final box = row._geometry.currentContext?.findRenderObject();
      if (!row.mounted ||
          scene == null ||
          scene._disposed ||
          box is! RenderBox ||
          !box.attached ||
          !box.hasSize) {
        continue;
      }
      var clip = Offset.zero & root.size;
      RenderObject child = box;
      RenderObject? parent = child.parent;
      var belongs = false;
      while (parent != null) {
        if (parent is RenderOffstage && parent.offstage) {
          clip = Rect.zero;
          break;
        }
        final localClip = parent.describeApproximatePaintClip(child);
        if (localClip != null) {
          clip = clip.intersect(
            MatrixUtils.transformRect(parent.getTransformTo(root), localClip),
          );
        }
        if (parent == root) {
          belongs = true;
          break;
        }
        child = parent;
        parent = parent.parent;
      }
      if (!belongs || clip.isEmpty) continue;
      final transform = box.getTransformTo(root);
      final ink = Rect.fromLTWH(
        -scene.padding,
        -scene.padding,
        scene.pixelWidth / scene.ratio,
        scene.pixelHeight / scene.ratio,
      );
      if (!MatrixUtils.transformRect(transform, ink).overlaps(clip)) continue;
      final m = transform.storage;
      final scale = _ratio / scene.ratio;
      final dynamic =
          row.widget.line.hasWordByWord &&
          (row.widget.dimColor != row.widget.brightColor || row._amplitude > 0);
      values.addAll([
        scene.id.toDouble(),
        m[0] * scale,
        m[1] * scale,
        m[4] * scale,
        m[5] * scale,
        (m[12] - scene.padding * (m[0] + m[4])) * _ratio,
        (m[13] - scene.padding * (m[1] + m[5])) * _ratio,
        clip.left * _ratio,
        clip.top * _ratio,
        clip.right * _ratio,
        clip.bottom * _ratio,
        dynamic
            ? (row.widget.frozenPosition ?? row.widget.position.value)
                  .inMicroseconds
                  .toDouble()
            : 0,
        row.widget.dimColor.toARGB32().toDouble(),
        row.widget.brightColor.toARGB32().toDouble(),
        row._amplitude * scene.ratio,
        row.widget.activity,
      ]);
    }
    final scene = _scene ??= NativeLyricScene.viewport();
    var same =
        scene.pixelWidth == width &&
        scene.pixelHeight == height &&
        values.length == _last.length;
    if (same) {
      for (var i = 0; i < values.length; i++) {
        if (values[i] != _last[i]) {
          same = false;
          break;
        }
      }
    }
    if (same && !_dirty) return;
    if (_capacity < values.length) {
      if (_records != nullptr) calloc.free(_records);
      _capacity = values.length * 2;
      _records = calloc<Double>(_capacity);
    }
    if (values.isNotEmpty) {
      _records.asTypedList(values.length).setAll(0, values);
    }
    final code = _update(
      scene.id,
      width,
      height,
      _records,
      values.length ~/ 16,
    );
    if (code == 2) {
      // The worker owns the previous frame. Keep it visible and retry current
      // state next vsync, never block the UI or enqueue stale display lists.
      _dirty = true;
      WidgetsBinding.instance.ensureVisualUpdate();
      return;
    }
    if (code != 0) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('Native lyric viewport update failed: $code'),
          library: 'native lyrics',
        ),
      );
      return;
    }
    scene.pixelWidth = width;
    scene.pixelHeight = height;
    scene.ratio = _ratio;
    _last = values;
    _submissions++;
    _dirty = false;
    _present();
  }

  Map<String, Object> get _frame => {
    'scene': _scene!.id,
    'time': 0.0,
    'dim': 0,
    'bright': 0,
    'amplitude': 0.0,
    'activity': 0.0,
  };

  void _present() {
    if (Platform.isAndroid) {
      if (_texture == null) {
        if (!_creating) unawaited(_createTexture());
      } else {
        unawaited(
          _channel.invokeMethod<void>('frame', {
            'texture': _texture!,
            ..._frame,
          }),
        );
      }
      return;
    }
    if (_decoding) {
      _dirty = true;
      return;
    }
    _decoding = true;
    final scene = _scene!;
    final pixels = scene.pixels(
      Duration.zero,
      Colors.transparent,
      Colors.transparent,
      0,
      0,
    );
    ui.decodeImageFromPixels(
      pixels,
      scene.pixelWidth,
      scene.pixelHeight,
      ui.PixelFormat.rgba8888,
      (image) {
        _decoding = false;
        if (!mounted) {
          image.dispose();
          return;
        }
        final previous = _image;
        setState(() => _image = image);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => previous?.dispose(),
        );
        // A pending update is sampled after this image has been submitted.
      },
    );
  }

  Future<void> _createTexture() async {
    _creating = true;
    int? texture;
    try {
      texture = await _channel.invokeMethod<int>('create', {
        'width': _scene!.pixelWidth,
        'height': _scene!.pixelHeight,
        ..._frame,
      });
      if (!mounted) {
        if (texture != null) {
          await _channel.invokeMethod<void>('dispose', {'texture': texture});
        }
        return;
      }
      if (texture == null) throw StateError('Native viewport texture missing');
      setState(() => _texture = texture);
      await _channel.invokeMethod<void>('awaitConsumed', {'texture': texture});
      if (!mounted) return;
      setState(() => _ready = true);
      // The display list may have advanced while the first draw was queued.
      _dirty = true;
    } catch (error, stack) {
      if (mounted) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'native lyrics',
          ),
        );
      }
    } finally {
      _creating = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.document?.position.removeListener(_documentChanged);
    if (widget.controller?._owner == this) widget.controller?._owner = null;
    _documentTicker.dispose();
    calloc.free(_documentStatus);
    final texture = _texture;
    final image = _image;
    final scene = _scene;
    // Release after the removal frame. JNI/viewport layers retain native Arcs
    // for any in-flight worker, so UI widget disposal never invalidates pixels.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (texture != null) {
        unawaited(_channel.invokeMethod<void>('dispose', {'texture': texture}));
      }
      image?.dispose();
      scene?.dispose();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    if (_records != nullptr) calloc.free(_records);
    _rows.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _NativeViewportScope(
    owner: this,
    child: Stack(
      key: _geometry,
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: _texture != null
                ? Opacity(
                    opacity: _ready ? 1 : nativeLyricWarmupOpacity,
                    child: Texture(
                      textureId: _texture!,
                      filterQuality: FilterQuality.low,
                    ),
                  )
                : RawImage(
                    image: _image,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.low,
                  ),
          ),
        ),
        widget.child,
      ],
    ),
  );
}
