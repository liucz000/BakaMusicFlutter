import 'package:flutter/material.dart';

class ScrollingSongTitle extends StatefulWidget {
  const ScrollingSongTitle(this.title, {super.key, required this.style});

  final String title;
  final TextStyle style;

  @override
  State<ScrollingSongTitle> createState() => _ScrollingSongTitleState();
}

class _ScrollingSongTitleState extends State<ScrollingSongTitle>
    with SingleTickerProviderStateMixin {
  static const _pixelsPerSecond = 32.0;
  late final _controller = AnimationController.unbounded(vsync: this);
  Object? _configuration;
  Object? _activeConfiguration;
  Object? _measurementKey;
  Size? _measuredSize;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() {
    setState(() => _measurementKey = null);
  }

  Size _measure(
    TextStyle style,
    TextDirection direction,
    TextScaler scaler,
    Locale? locale,
  ) {
    final key = (widget.title, style, direction, scaler, locale);
    if (_measurementKey == key) return _measuredSize!;
    final painter = TextPainter(
      text: TextSpan(text: widget.title, style: style),
      maxLines: 1,
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
    );
    try {
      painter.layout();
      _measuredSize = painter.size;
      _measurementKey = key;
      return _measuredSize!;
    } finally {
      painter.dispose();
    }
  }

  void _configure(Object configuration, double speed, bool animate) {
    if (_configuration == configuration) return;
    _configuration = configuration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _configuration != configuration) return;
      _controller.stop();
      _activeConfiguration = configuration;
      _controller.value = 0;
      if (animate) {
        _controller.animateWith(_TitleScrollSimulation(speed));
      }
    });
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    final locale = Localizations.maybeLocaleOf(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final measured = _measure(style, direction, scaler, locale);
        final textWidth = measured.width;
        final textHeight = measured.height;
        final overflow = bounds.hasBoundedWidth
            ? (textWidth - bounds.maxWidth).clamp(0.0, double.infinity)
            : 0.0;
        final fontSize = style.fontSize ?? 14;
        final scale = scaler.scale(fontSize) / fontSize;
        final gap = scaler.scale(fontSize) * 2;
        final stride = textWidth + gap;
        final speed = _pixelsPerSecond * scale;
        final animate = overflow > 0 && bounds.maxWidth > 0 && !reducedMotion;
        final configuration = (
          widget.title,
          style,
          scaler,
          locale,
          direction,
          bounds.maxWidth,
          measured,
          animate,
        );
        _configure(configuration, speed, animate);
        final text = Text(
          widget.title,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: widget.style,
        );
        if (!animate) return text;
        return Semantics(
          label: widget.title,
          excludeSemantics: true,
          child: ClipRect(
            child: SizedBox(
              width: bounds.maxWidth,
              height: textHeight,
              child: AnimatedBuilder(
                animation: _controller,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: textWidth * 2 + gap,
                  maxWidth: textWidth * 2 + gap,
                  child: RepaintBoundary(
                    child: Row(
                      children: [
                        SizedBox(width: textWidth, child: text),
                        SizedBox(width: gap),
                        SizedBox(width: textWidth, child: text),
                      ],
                    ),
                  ),
                ),
                builder: (context, child) {
                  final distance = _activeConfiguration == configuration
                      ? _controller.value
                      : 0.0;
                  final offset = distance % stride;
                  final fadeWidth = (16 * scale).clamp(
                    0.0,
                    bounds.maxWidth / 4,
                  );
                  final leadingFade = (distance / fadeWidth).clamp(0.0, 1.0);
                  return ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => LinearGradient(
                      begin: direction == TextDirection.rtl
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      end: direction == TextDirection.rtl
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      colors: [
                        Colors.white.withValues(alpha: 1 - leadingFade),
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                      ],
                      stops: [
                        0,
                        fadeWidth / rect.width,
                        1 - fadeWidth / rect.width,
                        1,
                      ],
                    ).createShader(rect),
                    child: Transform.translate(
                      offset: Offset(
                        direction == TextDirection.rtl ? offset : -offset,
                        0,
                      ),
                      child: child,
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TitleScrollSimulation extends Simulation {
  _TitleScrollSimulation(this.speed);

  final double speed;
  static const _delay = 0.8;
  static const _acceleration = 0.5;

  @override
  double x(double time) {
    final elapsed = time - _delay;
    if (elapsed <= 0) return 0;
    if (elapsed < _acceleration) {
      final progress = elapsed / _acceleration;
      return speed *
          _acceleration *
          progress *
          progress *
          progress *
          (1 - progress / 2);
    }
    return speed * (elapsed - _acceleration / 2);
  }

  @override
  double dx(double time) {
    final progress = ((time - _delay) / _acceleration).clamp(0.0, 1.0);
    return speed * progress * progress * (3 - 2 * progress);
  }

  @override
  bool isDone(double time) => false;
}
