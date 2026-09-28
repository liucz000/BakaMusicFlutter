import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';

/// Shared player state is authoritative; mounting this control never plays.
class LocalPlaybackButton extends StatefulWidget {
  const LocalPlaybackButton({
    super.key,
    required this.playing,
    required this.initialPlaying,
    required this.onToggle,
  });
  final Stream<bool> playing;
  final bool initialPlaying;
  final Future<void> Function() onToggle;

  @override
  State<LocalPlaybackButton> createState() => _LocalPlaybackButtonState();
}

class _LocalPlaybackButtonState extends State<LocalPlaybackButton> {
  bool _busy = false;
  bool _failed = false;

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await widget.onToggle();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      StreamBuilder<bool>(
        stream: widget.playing,
        initialData: widget.initialPlaying,
        builder: (context, snapshot) => MiuixTextButton(
          tr(snapshot.data == true ? '暂停' : '播放'),
          minHeight: 48,
          onPressed: _busy ? null : _toggle,
        ),
      ),
      if (_failed) Text(tr('本地播放失败，请检查来源或重新扫描。')),
    ],
  );
}
