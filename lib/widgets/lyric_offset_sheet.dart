import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

String lyricOffsetLabel(int milliseconds) => milliseconds == 0
    ? '正常'
    : '${milliseconds > 0 ? '提前' : '延后'} ${(milliseconds.abs() / 1000).toStringAsFixed(1)} 秒';

Future<int?> showLyricOffsetSheet(
  BuildContext context, {
  required int initialOffsetMs,
}) => showModalBottomSheet<int>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  backgroundColor: MiuixTheme.of(context).colors.surface,
  constraints: const BoxConstraints(maxWidth: 560),
  shape: const RoundedSuperellipseBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  clipBehavior: Clip.antiAlias,
  builder: (_) => LyricOffsetSheet(initialOffsetMs: initialOffsetMs),
);

class LyricOffsetSheet extends StatefulWidget {
  const LyricOffsetSheet({super.key, required this.initialOffsetMs});
  final int initialOffsetMs;
  @override
  State<LyricOffsetSheet> createState() => _LyricOffsetSheetState();
}

class _LyricOffsetSheetState extends State<LyricOffsetSheet> {
  late int _offset = widget.initialOffsetMs;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '歌词偏移',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              lyricOffsetLabel(_offset),
              style: TextStyle(fontSize: 18, color: colors.primary),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                for (final action in [
                  (
                    '延后 0.2 秒',
                    Icons.remove_rounded,
                    () => setState(() => _offset -= 200),
                  ),
                  (
                    '重置',
                    Icons.restart_alt_rounded,
                    () => setState(() => _offset = 0),
                  ),
                  (
                    '提前 0.2 秒',
                    Icons.add_rounded,
                    () => setState(() => _offset += 200),
                  ),
                ])
                  Expanded(
                    child: Column(
                      children: [
                        Tooltip(
                          message: action.$1,
                          child: MiuixIconButton(
                            onPressed: action.$3,
                            child: Icon(action.$2, color: colors.onSurface),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          action.$1,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                Expanded(
                  child: MiuixButton(
                    onPressed: () => Navigator.pop(context),
                    child: const MiuixText('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MiuixButton(
                    onPressed: () => Navigator.pop(context, _offset),
                    child: const MiuixText('确定'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
