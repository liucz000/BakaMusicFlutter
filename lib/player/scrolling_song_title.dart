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
  static const _pixelsPerSecond = 28.0;
  static const _pauseSeconds = 1.5;
  late final _controller = AnimationController(vsync: this);
  Object? _configuration;

  void _configure(Object configuration, double cycleSeconds, bool animate) {
    if (_configuration == configuration) return;
    _configuration = configuration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _configuration != configuration) return;
      _controller.reset();
      if (animate) {
        _controller.repeat(
          period: Duration(milliseconds: (cycleSeconds * 1000).ceil()),
        );
      }
    });
  }

  @override
  void dispose() {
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
        final painter = TextPainter(
          text: TextSpan(text: widget.title, style: style),
          maxLines: 1,
          textDirection: direction,
          textScaler: scaler,
          locale: locale,
        )..layout();
        final textWidth = painter.width;
        final textHeight = painter.height;
        painter.dispose();
        final overflow = bounds.hasBoundedWidth
            ? (textWidth - bounds.maxWidth).clamp(0.0, double.infinity)
            : 0.0;
        final travelSeconds = overflow / _pixelsPerSecond;
        final cycleSeconds = 2 * (travelSeconds + _pauseSeconds);
        final animate = overflow > 0 && !reducedMotion;
        _configure(
          (
            widget.title,
            style,
            scaler,
            locale,
            direction,
            bounds.maxWidth,
            animate,
          ),
          cycleSeconds,
          animate,
        );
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
                  minWidth: textWidth,
                  maxWidth: textWidth,
                  child: text,
                ),
                builder: (context, child) {
                  final elapsed = _controller.value * cycleSeconds;
                  final distance = elapsed <= travelSeconds + _pauseSeconds
                      ? (elapsed - _pauseSeconds) * _pixelsPerSecond
                      : (cycleSeconds - elapsed) * _pixelsPerSecond;
                  final offset = distance.clamp(0.0, overflow);
                  return Transform.translate(
                    offset: Offset(
                      direction == TextDirection.rtl ? offset : -offset,
                      0,
                    ),
                    child: child,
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
