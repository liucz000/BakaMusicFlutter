import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/player_visualization_capture.dart';
import 'native_visualization_motion.dart';
import 'player_appearance_settings.dart';
import 'player_particles.dart';
import 'player_visualization_painter.dart';
import 'player_visualization_settings.dart';

/// One visible surface owns capture and the native motion clock. No idle FFT
/// subscriptions, synthetic audio, or animation loops behind another route.
class PlayerVisualization extends StatefulWidget {
  const PlayerVisualization({
    super.key,
    required this.options,
    required this.isPlaying,
    required this.session,
    required this.color,
    this.background = PlayerBackgroundStyle.flowing,
    this.visible = true,
    this.capture,
  });

  final PlayerVisualizationOptions options;
  final bool isPlaying;
  final int? session;
  final Color color;
  final PlayerBackgroundStyle background;
  final bool visible;
  final Stream<PlaybackFftFrame> Function(int)? capture;

  @override
  State<PlayerVisualization> createState() => _PlayerVisualizationState();
}

class _PlayerVisualizationState extends State<PlayerVisualization>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier<int>(0);
  NativeVisualizationMotion? _motion;
  StreamSubscription<PlaybackFftFrame>? _subscription;
  PlaybackFftFrame? _latest;
  bool _newCapture = false;
  Duration? _previous;
  Size _size = Size.zero;
  bool _foreground = true;
  int _revision = 0;
  String? _captureKey;
  Future<void> _pending = Future.value();

  bool get _surfaceActive =>
      widget.visible &&
      _foreground &&
      TickerMode.valuesOf(context).enabled &&
      !MediaQuery.disableAnimationsOf(context) &&
      (ModalRoute.isCurrentOf(context) ?? true);
  bool get _active => widget.isPlaying && _surfaceActive;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PlayerVisualization oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _clear() {
    _ticker.stop();
    _previous = null;
    _latest = null;
    _motion?.reset();
    _repaint.value++;
  }

  void _sync() {
    final style = widget.options.style;
    final captures =
        _active &&
        style != PlayerVisualizationStyle.off &&
        style != PlayerVisualizationStyle.wave &&
        (widget.capture != null || PlayerVisualizationCapture.supported) &&
        (widget.session ?? 0) > 0;
    final key = captures ? '${widget.session}:${style.name}' : null;
    if (key == _captureKey) {
      if (!_surfaceActive && _ticker.isActive) _clear();
      return;
    }
    _captureKey = key;
    final revision = ++_revision;
    final releasingCover =
        style == PlayerVisualizationStyle.cover &&
        !widget.isPlaying &&
        _surfaceActive &&
        _latest != null &&
        _motion != null;
    if (releasingCover) {
      _newCapture = false;
      if (!_ticker.isActive) _ticker.start();
    } else {
      _clear();
    }
    // A cancelled EventChannel must finish before its replacement starts.
    _pending = _pending
        .then((_) async {
          await _subscription?.cancel();
          _subscription = null;
          if (!mounted || revision != _revision || key == null) return;
          PlayerVisualizationCapture.status.value = null;
          _subscription =
              (widget.capture?.call(widget.session!) ??
                      PlayerVisualizationCapture.frames(
                        widget.session!,
                        style: style.index,
                      ))
                  .listen(
                    (frame) {
                      if (!mounted || revision != _revision) return;
                      _latest = frame;
                      PlayerVisualizationCapture.status.value = null;
                      _newCapture = true;
                      if (!_ticker.isActive) _ticker.start();
                    },
                    onError: (Object error) {
                      if (!mounted || revision != _revision) return;
                      _clear();
                      PlayerVisualizationCapture.status.value =
                          '当前音频输出无法显示频谱，请检查音频权限或切换输出设备';
                    },
                    onDone: () {
                      if (mounted && revision == _revision) _clear();
                    },
                    cancelOnError: true,
                  );
        })
        .catchError((Object error) {
          if (mounted && revision == _revision) {
            _clear();
            PlayerVisualizationCapture.status.value = '音乐可视化暂不可用，请切换其他样式后重试';
          }
        });
  }

  void _tick(Duration elapsed) {
    final frame = _latest;
    if (frame == null || _size.isEmpty) return;
    final seconds = _previous == null
        ? 1 / 60
        : (elapsed - _previous!).inMicroseconds / 1000000;
    _previous = elapsed;
    try {
      final motion = _motion ??= NativeVisualizationMotion();
      motion.update(
        frame.fft,
        frame.sampleRate,
        widget.options.style.index,
        seconds,
        _size.width * MediaQuery.devicePixelRatioOf(context),
        _size.height * MediaQuery.devicePixelRatioOf(context),
        playing: widget.isPlaying,
        newCapture: _newCapture,
      );
      _newCapture = false;
      _repaint.value++;
      if (!widget.isPlaying && motion.levels.every((level) => level < .006)) {
        _ticker.stop();
        _previous = null;
      }
    } catch (_) {
      _clear();
      PlayerVisualizationCapture.status.value = '音乐可视化暂不可用，请切换其他样式后重试';
    }
  }

  @override
  void dispose() {
    _revision++;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _ticker.dispose();
    _motion?.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    if (!widget.visible || options.style == PlayerVisualizationStyle.off) {
      return const SizedBox.shrink();
    }
    if (options.style == PlayerVisualizationStyle.wave) {
      return _withBlur(
        Opacity(
          opacity: options.opacity / 100,
          child: PlayerParticles(
            isPlaying: _active,
            color: widget.color,
            style: widget.background,
          ),
        ),
      );
    }
    return _withBlur(
      IgnorePointer(
        child: ExcludeSemantics(
          child: RepaintBoundary(
            child: Opacity(
              opacity: options.opacity / 100 * (widget.isPlaying ? 1 : .42),
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: widget.color),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 600),
                builder: (context, artwork, _) => LayoutBuilder(
                  builder: (context, bounds) {
                    _size = bounds.biggest;
                    return ValueListenableBuilder<int>(
                      valueListenable: _repaint,
                      builder: (context, _, _) => CustomPaint(
                        painter: PlayerVisualizationPainter(
                          levels: _motion?.levels ?? const [],
                          strings: _motion?.strings ?? const [],
                          particles: _motion?.particles ?? const [],
                          peaks: _motion?.peaks ?? const [],
                          style: options.style,
                          color: artwork ?? widget.color,
                          devicePixelRatio: MediaQuery.devicePixelRatioOf(
                            context,
                          ),
                          heightScale: options.height / 100,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _withBlur(Widget child) => ImageFiltered(
    enabled: widget.options.blurEnabled && widget.options.blur > 0,
    imageFilter: ui.ImageFilter.blur(
      sigmaX: widget.options.blur,
      sigmaY: widget.options.blur,
    ),
    child: child,
  );
}
