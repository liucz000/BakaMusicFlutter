import 'package:flutter/material.dart';

/// Reserves complete, scaled text lines so adjacent content never moves when
/// a shorter label is replaced by a wrapped one. Font metrics, not fixed pixels,
/// define the space at each system text size.
class ReservedLineText extends StatelessWidget {
  const ReservedLineText(
    this.text, {
    super.key,
    required this.style,
    this.lines = 2,
    this.textAlign = TextAlign.start,
    this.alignment = AlignmentDirectional.topStart,
    this.textKey,
  });

  final String text;
  final TextStyle style;
  final int lines;
  final TextAlign textAlign;
  final AlignmentGeometry alignment;
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final metrics = TextPainter(
      text: TextSpan(
        text: List.filled(lines, '国Ag').join('\n'),
        style: effectiveStyle,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: lines,
    )..layout();
    final height = metrics.height.ceilToDouble();
    metrics.dispose();
    return SizedBox(
      height: height,
      child: Align(
        alignment: alignment,
        child: Text(
          text,
          key: textKey,
          textAlign: textAlign,
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          style: effectiveStyle,
        ),
      ),
    );
  }
}
