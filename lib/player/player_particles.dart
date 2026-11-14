import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'player_appearance_settings.dart';

/// The reference's perspective wave, using its 90-frame alpha mask rather than
/// randomly generated dots. Only tint/opacity and the UI placement are adapted.
class PlayerParticles extends StatefulWidget {
  const PlayerParticles({
    super.key,
    required this.isPlaying,
    required this.color,
    this.style = PlayerBackgroundStyle.flowing,
  });

  final bool isPlaying;
  final Color color;
  final PlayerBackgroundStyle style;

  static ui.Image? _mask;
  static Future<void>? _loading;

  /// One bounded, shared texture (~8.7 MiB decoded), not 90 decoded images.
  static Future<void> preload() =>
      _loading ??= _loadMask().catchError((Object error, StackTrace stack) {
        _loading = null;
        Error.throwWithStackTrace(error, stack);
      });

  static Future<void> _loadMask() async {
    final data = await rootBundle.load('assets/player/player_wave_mask.png');
    final codec = await ui.instantiateImageCodec(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    try {
      _mask = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  @override
  State<PlayerParticles> createState() => _PlayerParticlesState();
}

class _PlayerParticlesState extends State<PlayerParticles>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );
  bool _foreground = true;
  final _phase = ValueNotifier<double>(0);

  void _updateFrame() {
    // The atlas contains 30 FPS, regardless of the display's refresh rate.
    // Avoid rasterizing identical frames on 60/90/120 Hz screens.
    if (PlayerParticlePainter.frameAt(_motion.value) !=
        PlayerParticlePainter.frameAt(_phase.value)) {
      _phase.value = _motion.value;
    }
  }

  @override
  void initState() {
    super.initState();
    _motion.addListener(_updateFrame);
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    if (PlayerParticles._mask == null) _prepare();
  }

  Future<void> _prepare() async {
    try {
      await PlayerParticles.preload();
      if (mounted) {
        setState(() {});
        _syncMotion();
      }
    } catch (error) {
      debugPrint('[PlayerParticles] wave mask unavailable: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(PlayerParticles oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    final enabled =
        widget.isPlaying &&
        PlayerParticles._mask != null &&
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (!enabled) {
      _motion.stop();
    } else if (!_motion.isAnimating) {
      _motion.repeat();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motion.dispose();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: widget.color),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 600),
          builder: (context, color, _) => CustomPaint(
            painter: PlayerParticles._mask == null
                ? null
                : PlayerParticlePainter(
                    phase: _phase,
                    color: color ?? widget.color,
                    style: widget.style,
                    mask: PlayerParticles._mask!,
                  ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ),
  );
}

class PlayerParticlePainter extends CustomPainter {
  PlayerParticlePainter({
    required this.phase,
    required this.color,
    required this.mask,
    this.style = PlayerBackgroundStyle.flowing,
  }) : super(repaint: phase);

  final ValueListenable<double> phase;
  final Color color;
  final PlayerBackgroundStyle style;
  final ui.Image mask;

  static const frameCount = 90;
  static const frameSize = Size(375, 200);

  static int frameAt(double phase) => (phase * frameCount).floor() % frameCount;

  static Rect frameRect(int frame) {
    final tile = (frame % frameCount) ~/ 3;
    return Rect.fromLTWH(
      (tile % 5) * 377 + 1,
      (tile ~/ 5) * 202 + 1,
      frameSize.width,
      frameSize.height,
    );
  }

  /// The player already paints a 40% black scrim over artwork. Keep highlights
  /// near white so they contrast with that surface even when both use the same
  /// cover hue. Artwork contributes only a faint temperature, never brightness.
  /// Kuwo's saturated, medium-value HSV mapping belongs to its own backdrop.
  static Color tintFor(Color color) {
    final hsv = HSVColor.fromColor(color);
    return hsv.withSaturation(hsv.saturation * .035).withValue(.99).toColor();
  }

  // Moving light patches compete with the wave more than a still soft cover.
  // Preserve the authored spatial fades; do not dim the entire field twice.
  static double strengthFor(Color color, PlayerBackgroundStyle style) =>
      style == PlayerBackgroundStyle.flowing ? .96 : .88;

  static ColorFilter maskFilter(int frame, Color tint, double strength) {
    final matrix = <double>[
      0,
      0,
      0,
      0,
      tint.r * 255,
      0,
      0,
      0,
      0,
      tint.g * 255,
      0,
      0,
      0,
      0,
      tint.b * 255,
      0,
      0,
      0,
      0,
      0,
    ];
    matrix[15 + frame % 3] = strength;
    return ColorFilter.matrix(matrix);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final frame = frameAt(phase.value);
    final fitted = applyBoxFit(BoxFit.contain, frameSize, size);
    final destination = Alignment.bottomCenter.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      mask,
      frameRect(frame),
      destination,
      Paint()
        ..filterQuality = FilterQuality.low
        ..colorFilter = maskFilter(
          frame,
          tintFor(color),
          strengthFor(color, style),
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlayerParticlePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.color != color ||
      oldDelegate.mask != mask ||
      oldDelegate.style != style;
}
