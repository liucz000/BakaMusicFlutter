import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'player_appearance_settings.dart';

/// A quiet, artwork-tinted dust field behind the transport. No bitmap assets,
/// audio sampling or per-frame widget rebuilds are needed.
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

  @override
  State<PlayerParticles> createState() => _PlayerParticlesState();
}

class _PlayerParticlesState extends State<PlayerParticles>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _motion = AnimationController(
    vsync: this,
    duration: Duration(
      seconds: widget.style == PlayerBackgroundStyle.flowing ? 36 : 24,
    ),
  );
  bool _foreground = true;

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
    _syncMotion();
  }

  @override
  void didUpdateWidget(PlayerParticles oldWidget) {
    super.didUpdateWidget(oldWidget);
    _motion.duration = Duration(
      seconds: widget.style == PlayerBackgroundStyle.flowing ? 36 : 24,
    );
    if (oldWidget.style != widget.style) _motion.stop();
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
            painter: PlayerParticlePainter(
              phase: _motion,
              color: color ?? widget.color,
              style: widget.style,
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
    this.style = PlayerBackgroundStyle.flowing,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final Color color;
  final PlayerBackgroundStyle style;
  static final _dust = List.generate(150, (index) {
    final random = math.Random(index * 7919);
    return (
      x: random.nextDouble(),
      y: random.nextDouble(),
      radius: .35 + random.nextDouble() * 1.15,
      offset: random.nextDouble(),
      cycles: 1 + random.nextInt(3),
    );
  }, growable: false);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final tint = Color.lerp(color, Colors.white, .72)!;
    final paint = Paint();
    // Dark covers get slightly stronger glints, pale covers softer ones.
    final flowing = style == PlayerBackgroundStyle.flowing;
    final strength =
        (flowing ? .10 : .16) +
        (1 - color.computeLuminance()) * (flowing ? .10 : .14);
    final density = (size.width * size.height / (390 * 140)).clamp(.3, 1.0);
    final count = ((flowing ? 72 : 120) * density).round();
    for (var index = 0; index < count; index++) {
      final dust = _dust[index];
      final age = (dust.offset + phase.value * dust.cycles) % 1;
      final envelope = math.pow(math.sin(age * math.pi), 2).toDouble();
      final x =
          dust.x * size.width +
          math.sin((age * 2 + dust.offset) * math.pi) * (flowing ? 5 : 10);
      // A shallow perspective fan with a soft, narrow horizon at the top.
      final spread = .35 + dust.y * .65;
      final position = Offset(
        size.width / 2 + (x - size.width / 2) * spread,
        size.height * (.12 + dust.y * .82) - age * (flowing ? 5 : 12),
      );
      final alpha = strength * envelope * (.3 + dust.y * .7);
      paint.color = tint.withValues(alpha: alpha * .18);
      canvas.drawCircle(position, dust.radius * 2.8, paint);
      paint.color = tint.withValues(alpha: alpha);
      canvas.drawCircle(position, dust.radius, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlayerParticlePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.color != color ||
      oldDelegate.style != style;
}
