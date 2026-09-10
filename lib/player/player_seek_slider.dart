import 'package:flutter/material.dart';

class PlayerSeekSlider extends StatelessWidget {
  const PlayerSeekSlider({
    super.key,
    required this.value,
    this.onChanged,
    this.onChangeEnd,
  });
  final double value;
  final ValueChanged<double>? onChanged, onChangeEnd;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 32,
    child: SliderTheme(
      data: SliderTheme.of(context).copyWith(
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
      ),
      child: Slider(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        value: value,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ),
  );
}
