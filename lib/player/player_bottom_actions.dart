// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../features/audio_effects/audio_effects_icon.dart';
import '../l10n/app_locale.dart';
import '../services/player_service.dart';
import '../services/audio_effects_settings.dart';
import '../services/hpx_settings.dart';

/// Five stable slots on both workspaces, including the landscape player.
class PlayerBottomActions extends StatefulWidget {
  const PlayerBottomActions({
    super.key,
    required this.quality,
    required this.loopMode,
    required this.shuffle,
    required this.onCycleMode,
    required this.onEffects,
    required this.onSecondary,
    required this.onQueue,
    this.localWorkspace = false,
  });

  final Widget quality;
  final ValueNotifier<BakaLoopMode> loopMode;
  final ValueNotifier<bool> shuffle;
  final Future<void> Function() onCycleMode;
  final VoidCallback onEffects, onQueue;
  final VoidCallback? onSecondary;
  final bool localWorkspace;

  @override
  State<PlayerBottomActions> createState() => _PlayerBottomActionsState();
}

class _PlayerBottomActionsState extends State<PlayerBottomActions> {
  bool _changingMode = false;

  Future<void> _cycle() async {
    if (_changingMode) return;
    setState(() => _changingMode = true);
    try {
      await widget.onCycleMode();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr('播放模式切换失败，请重试'))));
      }
    } finally {
      if (mounted) setState(() => _changingMode = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    const muted = Colors.white60;
    return Row(
      key: const ValueKey('player-bottom-actions'),
      children: [
        Expanded(child: Center(child: widget.quality)),
        Expanded(
          child: ValueListenableBuilder<bool>(
            valueListenable: widget.shuffle,
            builder: (context, shuffled, _) =>
                ValueListenableBuilder<BakaLoopMode>(
                  valueListenable: widget.loopMode,
                  builder: (context, mode, _) => IconButton(
                    key: const ValueKey('player-playback-mode'),
                    tooltip: shuffled
                        ? tr('随机播放')
                        : switch (mode) {
                            BakaLoopMode.off => tr('顺序播放'),
                            BakaLoopMode.all => tr('列表循环'),
                            BakaLoopMode.one => tr('单曲循环'),
                          },
                    onPressed: _changingMode ? null : _cycle,
                    color: shuffled || mode != BakaLoopMode.off
                        ? Colors.white
                        : muted,
                    icon: Icon(
                      shuffled
                          ? Icons.shuffle_rounded
                          : switch (mode) {
                              BakaLoopMode.off =>
                                Icons.format_list_numbered_rounded,
                              BakaLoopMode.all => Icons.repeat_rounded,
                              BakaLoopMode.one => Icons.repeat_one_rounded,
                            },
                      size: 23,
                    ),
                  ),
                ),
          ),
        ),
        Expanded(
          child: ListenableBuilder(
            listenable: Listenable.merge([
              AudioEffectsSettings.instance.preferences,
              HpxSettings.instance.preferences,
            ]),
            builder: (context, _) {
              final active =
                  AudioEffectsSettings.instance.hasEnabledEffects ||
                  HpxSettings.instance.preferences.value['enabled'] == true;
              return IconButton(
                key: const ValueKey('player-audio-effects'),
                tooltip: tr('音频效果'),
                onPressed: widget.onEffects,
                color: active ? Colors.white : muted,
                isSelected: active,
                icon: AudioEffectsIcon(
                  size: 23,
                  color: active ? Colors.white : muted,
                ),
              );
            },
          ),
        ),
        Expanded(
          child: IconButton(
            key: const ValueKey('player-secondary-action'),
            tooltip: widget.localWorkspace ? tr('定时关闭') : tr('歌曲评论'),
            onPressed: widget.onSecondary,
            color: muted,
            disabledColor: Colors.white38,
            icon: Icon(
              widget.localWorkspace
                  ? Icons.timer_outlined
                  : Icons.chat_bubble_outline_rounded,
              size: 22,
            ),
          ),
        ),
        Expanded(
          child: IconButton(
            key: const ValueKey('player-queue-action'),
            tooltip: tr('播放队列'),
            onPressed: widget.onQueue,
            color: muted,
            icon: const Icon(Icons.queue_music_rounded),
          ),
        ),
      ],
    );
  }
}
