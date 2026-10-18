// Flowing 动态背景 —— CyreneMusic `dynamic_bg_processor` 六步管线的
// isolate 化移植（PORTING §8）。
//
// 关键差异：dart:ui 的 PictureRecorder/picture.toImage 不能离开主 isolate，
// 且 GPU 回读（toByteData）是 CyreneMusic 自己注释承认的卡顿源。这里整条
// 管线在 worker isolate 里用 `image` 包做纯像素运算：
//   1. 降采样到 150 宽 + 大模糊（sigma 90 → 3×box blur 近似）
//   2. 网格扭曲（6×6 网格、强度 1.5，逆向映射采样）
//   3-5. 放大到 1000² + 第二次扭曲 + 最终模糊 + 饱和度 1.8（Rec.709 权重）
//   6. 亮度检查（3×3 中心像素，Rec.601）→ 亮图压黑 31% / 暗图提白 31%
// 产物是 RGBA 像素 buffer，主 isolate 一次 decodeImageFromPixels 成 ui.Image。
//
// 帧率实测：FlowingFpsProbe（debug 徽标）用 FrameTiming 统计滚动帧率，
// 回答 PLAN §4 的「Flowing 在 Android 的性能」风险项。

import 'dart:async';

import 'package:flutter/scheduler.dart';

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import 'artwork_network.dart';
import 'artwork_palette.dart';
import 'flowing_artwork_surface.dart';
import 'player_appearance_settings.dart';

/// Apple Music 参数的 6×6 网格（72 floats），照抄上游。
const List<double> _kMeshFloats = [
  -0.2351,
  -0.0967,
  0.2135,
  -0.1414,
  0.9221,
  -0.0908,
  0.9221,
  -0.0685,
  1.3027,
  0.0253,
  1.2351,
  0.1786,
  -0.3768,
  0.1851,
  0.2,
  0.2,
  0.6615,
  0.3146,
  0.9543,
  0.0,
  0.6969,
  0.1911,
  1.0,
  0.2,
  0.0,
  0.4,
  0.2,
  0.4,
  0.0776,
  0.2318,
  0.6,
  0.4,
  0.6615,
  0.3851,
  1.0,
  0.4,
  0.0,
  0.6,
  0.1291,
  0.6,
  0.4,
  0.6,
  0.4,
  0.4304,
  0.4264,
  0.5792,
  1.2029,
  0.8188,
  -0.1192,
  1.0,
  0.6,
  0.8,
  0.4264,
  0.8104,
  0.6,
  0.8,
  0.8,
  0.8,
  1.0,
  0.8,
  0.0,
  1.0,
  0.0776,
  1.0283,
  0.4,
  1.0,
  0.6,
  1.0,
  0.8,
  1.0,
  1.1868,
  1.0283,
];

/// 纯 Dart 管线（worker isolate 内执行）。
class FlowingBgResult {
  FlowingBgResult(this.pixels, this.width, this.height, this.accentArgb);
  final Uint8List pixels; // RGBA
  final int width;
  final int height;
  final int accentArgb;
}

/// 公开以便测试：给定封面字节，跑完整管线返回 RGBA buffer。
/// （isolate 内执行的就是这个函数。）
FlowingBgResult processFlowingBackground(Uint8List coverBytes) {
  final decoded = img.decodeImage(coverBytes);
  if (decoded == null) throw const FormatException('cover decode failed');
  final accentArgb = extractArtworkAccentFromImage(decoded);

  // ---- 1. 降采样 150 宽 ----
  const initialWidth = 150;
  final initialHeight = math.max(
    1,
    (decoded.height * initialWidth / decoded.width).round(),
  );
  var small = img.copyResize(
    decoded,
    width: initialWidth,
    height: initialHeight,
    interpolation: img.Interpolation.linear,
  );

  // ---- 模糊（sigma 90 ≈ 3×box blur r=30）----
  small = _boxBlur3(small, 30);

  // ---- 2. 网格扭曲（第一次）----
  var warped = _meshWarp(small);

  // ---- 5. 最终模糊 + 饱和度 1.8（在小缓冲上做：放大后本就被 FittedBox
  // cover 拉伸模糊，全尺寸跑纯 Dart 模糊要十几秒，这是首版卡在
  // 「背景迟迟不出」的根因）----
  warped = _boxBlur3(warped, 24);
  warped = _saturate(warped, 1.8);

  // ---- 3-4. 放大到 600² + 第二次扭曲（一次逆映射同时完成）----
  const large = 600;
  final finalImg = _sampleWarpToSize(warped, large, large);

  // ---- 6. 亮度检查（3×3 中心）----
  final brightness = _brightnessAt(finalImg);
  if (brightness > 0.8) {
    _applyOverlay(finalImg, 0, 0, 0, 79); // #50000000 黑 31%
  } else if (brightness < 0.2) {
    _applyOverlay(finalImg, 255, 255, 255, 79); // #50FFFFFF 白 31%
  }

  return FlowingBgResult(
    finalImg.getBytes(order: img.ChannelOrder.rgba),
    finalImg.width,
    finalImg.height,
    accentArgb,
  );
}

img.Image _boxBlur3(img.Image src, int radius) {
  var work = img.Image.from(src);
  for (var pass = 0; pass < 3; pass++) {
    work = _boxBlurOnce(work, radius);
  }
  return work;
}

/// 单次水平+垂直 box blur（就地分离卷积）。
@visibleForTesting
img.Image debugFlowingBoxBlurOnce(img.Image source, int radius) =>
    _boxBlurOnce(source, radius);

img.Image _boxBlurOnce(img.Image src, int radius) {
  final w = src.width, h = src.height;
  final tmp = img.Image(width: w, height: h);
  final out = img.Image(width: w, height: h);
  img.Pixel? sourceRead, sourceIncoming;
  // 水平
  for (var y = 0; y < h; y++) {
    var sr = 0, sg = 0, sb = 0, sa = 0, n = 0;
    for (var x = -radius; x <= radius; x++) {
      final xx = x.clamp(0, w - 1);
      final p = sourceRead = src.getPixel(xx, y, sourceRead);
      sr += p.r.toInt();
      sg += p.g.toInt();
      sb += p.b.toInt();
      sa += p.a.toInt();
      n++;
    }
    for (var x = 0; x < w; x++) {
      tmp.setPixelRgba(
        x,
        y,
        (sr / n).round(),
        (sg / n).round(),
        (sb / n).round(),
        (sa / n).round(),
      );
      final xOut = (x - radius).clamp(0, w - 1);
      final xIn = (x + radius + 1).clamp(0, w - 1);
      final po = sourceRead = src.getPixel(xOut, y, sourceRead);
      final pi = sourceIncoming = src.getPixel(xIn, y, sourceIncoming);
      sr += pi.r.toInt() - po.r.toInt();
      sg += pi.g.toInt() - po.g.toInt();
      sb += pi.b.toInt() - po.b.toInt();
      sa += pi.a.toInt() - po.a.toInt();
    }
  }
  img.Pixel? temporaryRead, temporaryIncoming;
  // 垂直
  for (var x = 0; x < w; x++) {
    var sr = 0, sg = 0, sb = 0, sa = 0, n = 0;
    for (var y = -radius; y <= radius; y++) {
      final yy = y.clamp(0, h - 1);
      final p = temporaryRead = tmp.getPixel(x, yy, temporaryRead);
      sr += p.r.toInt();
      sg += p.g.toInt();
      sb += p.b.toInt();
      sa += p.a.toInt();
      n++;
    }
    for (var y = 0; y < h; y++) {
      out.setPixelRgba(
        x,
        y,
        (sr / n).round(),
        (sg / n).round(),
        (sb / n).round(),
        (sa / n).round(),
      );
      final yOut = (y - radius).clamp(0, h - 1);
      final yIn = (y + radius + 1).clamp(0, h - 1);
      final po = temporaryRead = tmp.getPixel(x, yOut, temporaryRead);
      final pi = temporaryIncoming = tmp.getPixel(x, yIn, temporaryIncoming);
      sr += pi.r.toInt() - po.r.toInt();
      sg += pi.g.toInt() - po.g.toInt();
      sb += pi.b.toInt() - po.b.toInt();
      sa += pi.a.toInt() - po.a.toInt();
    }
  }
  return out;
}

/// 网格扭曲：目标像素 → 双线性插值扭曲网格 → 源采样（逆向映射）。
/// distort=true 时用 (ox + (fx-ox)*1.5) 放大强度（上游 intensity 1.5）。
img.Image _meshWarp(img.Image src) =>
    _sampleWarpToSize(src, src.width, src.height);

@visibleForTesting
img.Image debugSampleFlowingWarpToSize(
  img.Image source,
  int width,
  int height,
) => _sampleWarpToSize(source, width, height);

img.Image _sampleWarpToSize(img.Image src, int outW, int outH) {
  final out = img.Image(width: outW, height: outH);
  const rows = 5, cols = 5;
  final srcW = src.width.toDouble();
  final srcH = src.height.toDouble();

  double distortX(double ox) {
    // 找到 ox 所在列，对 floats 里的目标 x 做线性插值。
    final gx = ox * cols;
    final x0 = gx.floor().clamp(0, cols);
    final x1 = (x0 + 1).clamp(0, cols);
    final t = gx - x0;
    final fx0 = _kMeshFloats[(0 * (cols + 1) + x0) * 2];
    final fx1 = _kMeshFloats[(0 * (cols + 1) + x1) * 2];
    return ox + (fx0 + (fx1 - fx0) * t - ox) * 1.5;
  }

  double distortY(double oy) {
    final gy = oy * rows;
    final y0 = gy.floor().clamp(0, rows);
    final y1 = (y0 + 1).clamp(0, rows);
    final t = gy - y0;
    // 每行首点 (x=0) 的 y 值做行间插值（网格的纵向形变主要由行首列表达）。
    final fy0 = _kMeshFloats[(y0 * (cols + 1) + 0) * 2 + 1];
    final fy1 = _kMeshFloats[(y1 * (cols + 1) + 0) * 2 + 1];
    return oy + (fy0 + (fy1 - fy0) * t - oy) * 1.5;
  }

  final sourceColumns = List<(int, int, double)>.generate(outW, (column) {
    final position = column / outW;
    final coordinate = distortX(position).clamp(0.0, 1.0) * (srcW - 1);
    final first = coordinate.floor();
    return (first, math.min(first + 1, src.width - 1), coordinate - first);
  }, growable: false);
  final topLeft = src.getPixel(0, 0);
  final topRight = src.getPixel(0, 0);
  final bottomLeft = src.getPixel(0, 0);
  final bottomRight = src.getPixel(0, 0);
  for (var y = 0; y < outH; y++) {
    final ny = y / outH;
    final coordinate = distortY(ny).clamp(0.0, 1.0) * (srcH - 1);
    final firstRow = coordinate.floor();
    final secondRow = math.min(firstRow + 1, src.height - 1);
    final verticalBlend = coordinate - firstRow;
    for (var x = 0; x < outW; x++) {
      final (firstColumn, secondColumn, horizontalBlend) = sourceColumns[x];
      src.getPixel(firstColumn, firstRow, topLeft);
      src.getPixel(secondColumn, firstRow, topRight);
      src.getPixel(firstColumn, secondRow, bottomLeft);
      src.getPixel(secondColumn, secondRow, bottomRight);
      num interpolate(int channel) {
        final top =
            topLeft[channel] +
            (topRight[channel] - topLeft[channel]) * horizontalBlend;
        final bottom =
            bottomLeft[channel] +
            (bottomRight[channel] - bottomLeft[channel]) * horizontalBlend;
        return (top + (bottom - top) * verticalBlend).round();
      }

      out.setPixelRgb(x, y, interpolate(0), interpolate(1), interpolate(2));
    }
  }
  return out;
}

img.Image _saturate(img.Image src, double saturation) {
  // Rec.709 权重（上游注释：饱和度矩阵）
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final r = lr * (1 - saturation),
      g = lg * (1 - saturation),
      b = lb * (1 - saturation);
  final matrix = [
    r + saturation,
    g,
    b,
    0,
    r,
    g + saturation,
    b,
    0,
    r,
    g,
    b + saturation,
    0,
  ];
  for (final pixel in src) {
    final pr = pixel.r.toDouble(),
        pg = pixel.g.toDouble(),
        pb = pixel.b.toDouble();
    final nr = matrix[0] * pr + matrix[1] * pg + matrix[2] * pb;
    final ng = matrix[4] * pr + matrix[5] * pg + matrix[6] * pb;
    final nb = matrix[8] * pr + matrix[9] * pg + matrix[10] * pb;
    src.setPixelRgb(
      pixel.x,
      pixel.y,
      nr.clamp(0, 255).round(),
      ng.clamp(0, 255).round(),
      nb.clamp(0, 255).round(),
    );
  }
  return src;
}

double _brightnessAt(img.Image src) {
  // 3×3 缩图的中心像素 (1,1)，Rec.601
  final p = src.getPixel(
    (src.width / 2).floor().clamp(0, src.width - 1),
    (src.height / 2).floor().clamp(0, src.height - 1),
  );
  return (0.299 * p.r + 0.587 * p.g + 0.114 * p.b) / 255.0;
}

@visibleForTesting
void debugApplyFlowingOverlay(
  img.Image source,
  int red,
  int green,
  int blue,
  int alpha,
) => _applyOverlay(source, red, green, blue, alpha);

void _applyOverlay(img.Image src, int r, int g, int b, int a) {
  // alpha 31% 叠加：out = src*(1-a) + c*a
  final alpha = a / 255.0;
  if (src.format == img.Format.uint8 && !src.hasPalette) {
    List<int> channelValues(int color) => List<int>.generate(
      256,
      (value) => (value * (1 - alpha) + color * alpha).round(),
      growable: false,
    );
    final red = channelValues(r);
    final green = g == r ? red : channelValues(g);
    final blue = b == r ? red : (b == g ? green : channelValues(b));
    for (final pixel in src) {
      src.setPixelRgba(
        pixel.x,
        pixel.y,
        red[pixel.r.toInt()],
        green[pixel.g.toInt()],
        blue[pixel.b.toInt()],
        255,
      );
    }
    return;
  }
  for (final pixel in src) {
    src.setPixelRgba(
      pixel.x,
      pixel.y,
      (pixel.r * (1 - alpha) + r * alpha).round(),
      (pixel.g * (1 - alpha) + g * alpha).round(),
      (pixel.b * (1 - alpha) + b * alpha).round(),
      255,
    );
  }
}

/// 播放页背景：封面字节 → isolate 管线 → ui.Image，带淡入。
/// 以 artwork URL 为 key 缓存（换歌才重算）。
class FlowingBackground extends StatefulWidget {
  const FlowingBackground({
    super.key,
    required this.artworkUrl,
    this.onAccentChanged,
    this.isPlaying = true,
    this.style = PlayerBackgroundStyle.flowing,
  });

  /// Prepare artwork as soon as playback changes, independently of the page.
  static Future<void> preload(String? url) async {
    if (url == null || url.trim().isEmpty) return;
    try {
      await _FlowingBackgroundState._prepare(url);
    } catch (e) {
      debugPrint('[FlowingBackground] preload failed: $e');
    }
  }

  final String? artworkUrl;
  final ValueChanged<Color>? onAccentChanged;
  final bool isPlaying;
  final PlayerBackgroundStyle style;

  @override
  State<FlowingBackground> createState() => _FlowingBackgroundState();
}

class _FlowingBackgroundState extends State<FlowingBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _motion = AnimationController.unbounded(
    vsync: this,
  );
  bool _foreground = true;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  void _syncMotion() {
    if (!widget.isPlaying ||
        !_foreground ||
        !TickerMode.valuesOf(context).enabled ||
        MediaQuery.disableAnimationsOf(context)) {
      // Retain the current phase instead of resetting the paused backdrop.
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.animateWith(_FlowingClock(_motion.value));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _image?.dispose();
    _motion.dispose();
    super.dispose();
  }

  static final Map<String, _FlowingCacheEntry> _cache = {};

  static final Map<String, Future<_FlowingCacheEntry>> _pending = {};

  static Future<_FlowingCacheEntry> _prepare(String url) async {
    final key = artworkCacheKey(url);
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }
    return _pending.putIfAbsent(key, () async {
      try {
        final bytes = await fetchArtworkBytesCached(url);
        final result = await _runPipeline(bytes);
        final image = await _decodeRgba(
          result.pixels,
          result.width,
          result.height,
        );
        if (key != artworkCacheKey(url)) {
          image.dispose();
          throw StateError('artwork_workspace_expired');
        }
        final entry = _FlowingCacheEntry(image, Color(result.accentArgb), url);
        _cache[key] = entry;
        while (_cache.length > 8) {
          _cache.remove(_cache.keys.first)!.image.dispose();
        }
        return entry;
      } finally {
        _pending.remove(key);
      }
    });
  }

  void _showEntry(_FlowingCacheEntry entry) {
    final old = _image;
    _image = entry.image.clone();
    old?.dispose();
  }

  ui.Image? _image;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    final current = _cache.entries.where(
      (entry) => entry.key == artworkCacheKey(entry.value.url),
    );
    if (current.isNotEmpty) _showEntry(current.last.value);
    _load();
  }

  @override
  void didUpdateWidget(FlowingBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artworkUrl != widget.artworkUrl) _load();
    if (oldWidget.isPlaying != widget.isPlaying) _syncMotion();
  }

  Future<void> _load() async {
    final url = widget.artworkUrl;
    final generation = ++_loadGeneration;
    if (url == null || url.trim().isEmpty) return;
    final scope = artworkCacheKey(url);
    final cached = _cache[scope];
    if (cached != null) {
      setState(() => _showEntry(cached));
      _emitAccent(url, cached.accent);
      return;
    }
    try {
      final entry = await _prepare(url);
      if (mounted &&
          generation == _loadGeneration &&
          widget.artworkUrl == url &&
          artworkCacheKey(url) == scope) {
        setState(() => _showEntry(entry));
        _emitAccent(url, entry.accent);
      }
    } catch (e) {
      debugPrint('[FlowingBackground] pipeline failed: $e');
    }
  }

  void _emitAccent(String url, Color accent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.artworkUrl == url) {
        widget.onAccentChanged?.call(accent);
      }
    });
  }

  /// isolate 入口必须是静态方法：async 实例方法里内联的闭包会共享方法
  /// 上下文（含 this/Element 链），Isolate.run 发送时报 unsendable。
  static Future<FlowingBgResult> _runPipeline(Uint8List bytes) =>
      Isolate.run(() => processFlowingBackground(bytes));

  static Future<ui.Image> _decodeRgba(Uint8List pixels, int width, int height) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      (image) => completer.complete(image),
    );
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final backdrop = AnimatedSwitcher(
      key: ValueKey(MediaQuery.disableAnimationsOf(context)),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 600),
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) => Opacity(
          opacity: animation.status == AnimationStatus.reverse
              ? 1
              : animation.value,
          child: child,
        ),
      ),
      child: image == null
          ? const DecoratedBox(
              key: ValueKey('bg-placeholder'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xff26394a),
                    Color(0xff392d4b),
                    Color(0xff172c32),
                  ],
                ),
              ),
              child: SizedBox.expand(),
            )
          : FlowingArtworkSurface(
              key: ValueKey(
                'bg-image-${identityHashCode(image)}-${widget.style.name}',
              ),
              image: image,
              seconds: _motion,
              flowing: widget.style == PlayerBackgroundStyle.flowing,
            ),
    );
    return ClipRect(
      child: AnimatedBuilder(
        animation: _motion,
        child: backdrop,
        builder: (context, child) {
          final phase = _motion.value / 24 * math.pi * 2;
          return Transform.scale(
            scale: 1.18,
            child: Transform.rotate(
              angle: math.sin(phase) * .07,
              child: FractionalTranslation(
                translation: Offset(
                  math.cos(phase) * .025,
                  math.sin(phase) * .025,
                ),
                child: child,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FlowingClock extends Simulation {
  _FlowingClock(this.start);
  final double start;

  @override
  double x(double time) => start + time;

  @override
  double dx(double time) => 1;

  @override
  bool isDone(double time) => false;
}

class _FlowingCacheEntry {
  const _FlowingCacheEntry(this.image, this.accent, this.url);
  final String url;

  final ui.Image image;
  final Color accent;
}

/// 帧率实测探针（debug 构建）：滚动/播放页帧率统计，回答 PLAN §4 风险项。
class FlowingFpsProbe extends StatefulWidget {
  const FlowingFpsProbe({super.key});

  @override
  State<FlowingFpsProbe> createState() => _FlowingFpsProbeState();
}

class _FlowingFpsProbeState extends State<FlowingFpsProbe> {
  final List<FrameTiming> _frames = [];
  Timer? _timer;
  double _fps = 0;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_frames.isEmpty) return;
      final totalMs = _frames.fold<int>(
        0,
        (sum, t) =>
            sum +
            t.buildDuration.inMilliseconds +
            t.rasterDuration.inMilliseconds,
      );
      final worst = _frames.fold<int>(
        0,
        (max, t) => math.max(
          max,
          t.buildDuration.inMilliseconds + t.rasterDuration.inMilliseconds,
        ),
      );
      setState(() {
        _fps = _frames.isEmpty
            ? 0
            : _frames.length * 1000 / math.max(totalMs, 1);
        _fps = _fps.clamp(0, 120);
        _worstFrameMs = worst.toDouble();
        _frames.clear();
      });
    });
  }

  double _worstFrameMs = 0;

  void _onTimings(List<FrameTiming> timings) {
    _frames.addAll(timings);
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) return const SizedBox.shrink();
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          '${_fps.toStringAsFixed(0)} fps · worst ${_worstFrameMs.toStringAsFixed(0)}ms',
          style: const TextStyle(color: Colors.lime, fontSize: 10),
        ),
      ),
    );
  }
}
