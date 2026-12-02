part of 'audio_effects_sheet.dart';

class _EffectSlider extends StatefulWidget {
  const _EffectSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.enabled,
    required this.onCommit,
    this.logarithmic = false,
    this.suffix = '',
  });
  final String label, suffix;
  final double value, min, max;
  final bool enabled, logarithmic;
  final ValueChanged<double> onCommit;
  @override
  State<_EffectSlider> createState() => _EffectSliderState();
}

class _EffectSliderState extends State<_EffectSlider> {
  double? _draft;
  @override
  void didUpdateWidget(covariant _EffectSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value ||
        oldWidget.enabled != widget.enabled) {
      _draft = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = (_draft ?? widget.value).clamp(widget.min, widget.max);
    final position = widget.logarithmic
        ? math.log(value / widget.min) / math.log(widget.max / widget.min)
        : (value - widget.min) / (widget.max - widget.min);
    double convert(double v) => widget.logarithmic
        ? widget.min * math.pow(widget.max / widget.min, v)
        : widget.min + v * (widget.max - widget.min);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
              Text(
                '${value.toStringAsFixed(widget.label == 'Q'
                    ? 2
                    : value >= 100
                    ? 0
                    : 1)}${widget.suffix}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: position.clamp(0, 1),
            onChanged: widget.enabled
                ? (v) => setState(() => _draft = convert(v))
                : null,
            onChangeEnd: widget.enabled
                ? (v) {
                    widget.onCommit(convert(v));
                  }
                : null,
          ),
        ],
      ),
    );
  }
}

class _ResponsePainter extends CustomPainter {
  _ResponsePainter(this.points, this.color, this.grid);
  final List<List<double>> points;
  final Color color, grid;
  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTWH(
      36,
      8,
      math.max(0, size.width - 42),
      math.max(0, size.height - 30),
    );
    final paint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final frequencies = points
        .where((p) => p.length >= 2 && p[0].isFinite && p[0] > 20)
        .map((p) => p[0]);
    final maxFrequency = frequencies.isEmpty
        ? 20000.0
        : frequencies.reduce(math.max);
    final logRange = math.log(maxFrequency / 20);
    void label(String text, Offset offset, {bool center = false}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: color.withValues(alpha: .78),
            fontSize: 10,
            fontFamily: 'Roboto',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          (offset.dx - (center ? painter.width / 2 : 0)).clamp(
            0,
            math.max(0, size.width - painter.width),
          ),
          offset.dy,
        ),
      );
    }

    for (final db in [-12, -6, 0, 6, 12]) {
      final y = plot.top + (24 - db) / 48 * plot.height;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), paint);
      label('${db > 0 ? '+' : ''}$db', Offset(0, y - 6));
    }
    label('dB', const Offset(0, 0));
    for (final entry in const {
      20: '20',
      100: '100',
      1000: '1k',
      10000: '10k',
      20000: '20k',
    }.entries) {
      if (entry.key > maxFrequency) continue;
      final x = plot.left + math.log(entry.key / 20) / logRange * plot.width;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), paint);
      label(entry.value, Offset(x, plot.bottom + 8), center: true);
    }
    final path = Path();
    var started = false;
    for (final point in points) {
      if (point.length < 2 ||
          !point[0].isFinite ||
          !point[1].isFinite ||
          point[0] <= 0) {
        continue;
      }
      final x =
          plot.left +
          (math.log(point[0] / 20) / logRange).clamp(0, 1) * plot.width;
      final y = plot.top + (24 - point[1].clamp(-24, 24)) / 48 * plot.height;
      if (!started) {
        path.moveTo(x, y);
        started = true;
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_ResponsePainter old) =>
      old.points != points || old.color != color || old.grid != grid;
}
