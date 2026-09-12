import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';

import 'mv_labels.dart';

/// Video and chrome share one viewport; toggling controls never resizes video.
class MvPlayerSurface extends StatelessWidget {
  const MvPlayerSurface({
    super.key,
    required this.video,
    required this.title,
    required this.artist,
    required this.visible,
    required this.playing,
    required this.loading,
    required this.ready,
    required this.fullscreen,
    required this.muted,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.speed,
    required this.onBack,
    required this.onToggleControls,
    required this.onTogglePlay,
    required this.onVolume,
    required this.onFullscreen,
    required this.onSpeed,
    required this.onSeek,
    required this.onSeekStart,
    required this.onSeekEnd,
    this.quality,
    this.onQuality,
    this.error,
    this.onRetry,
    this.changingSource = false,
  });

  final Widget video;
  final String title, artist;
  final bool visible, playing, loading, ready, fullscreen, muted;
  final bool changingSource;
  final Duration position, duration, buffered;
  final double speed;
  final String? quality, error;
  final VoidCallback onBack,
      onToggleControls,
      onTogglePlay,
      onVolume,
      onFullscreen,
      onSpeed,
      onSeekStart;
  final VoidCallback? onQuality, onRetry;
  final ValueChanged<double> onSeek, onSeekEnd;

  static String time(Duration value) {
    final seconds = value.inSeconds.clamp(0, 864000);
    final minutes = (seconds ~/ 60).toString().padLeft(2, '0');
    return '$minutes:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _icon(String label, IconData icon, VoidCallback? onPressed) =>
      IconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(icon, size: 23),
        color: Colors.white,
        disabledColor: Colors.white30,
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          maximumSize: const Size(44, 44),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          hoverColor: Colors.white12,
        ),
      );

  Widget _label(
    String label,
    String tooltip,
    VoidCallback? onPressed, {
    bool dropdown = false,
  }) => Tooltip(
    message: tooltip,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white30,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          if (dropdown) ...[
            const SizedBox(width: 2),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 17),
          ],
        ],
      ),
    ),
  );

  Widget _scrim({required bool top}) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: top ? Alignment.topCenter : Alignment.bottomCenter,
          end: top ? Alignment.bottomCenter : Alignment.topCenter,
          colors: const [Color(0xB8000000), Color(0x00000000)],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxWidth < 420;
        final horizontal = compact ? 12.0 : 24.0;
        final inset = MediaQuery.paddingOf(context);
        final max = duration.inMilliseconds.clamp(1, 1 << 53).toDouble();
        final progress = position.inMilliseconds.toDouble().clamp(0.0, max);
        final buffer = buffered.inMilliseconds.toDouble().clamp(progress, max);
        final timeText = Text(
          '${time(position)} / ${time(duration)}',
          maxLines: 1,
          style: const TextStyle(
            fontSize: 12,
            color: Colors.white70,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              key: const ValueKey('mv-video-viewport'),
              behavior: HitTestBehavior.opaque,
              onTap: onToggleControls,
              child: video,
            ),
            IgnorePointer(
              ignoring: !visible,
              child: AnimatedOpacity(
                key: const ValueKey('mv-controls'),
                opacity: visible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: Stack(
                  children: [
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 112 + inset.top,
                      child: _scrim(top: true),
                    ),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: 144 + inset.bottom,
                      child: _scrim(top: false),
                    ),
                    Positioned(
                      top: 8 + inset.top,
                      left: horizontal + inset.left - 8,
                      right: horizontal + inset.right,
                      child: Row(
                        children: [
                          _icon(
                            fullscreen ? tr("退出全屏") : tr("返回"),
                            Icons.arrow_back_rounded,
                            onBack,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                                if (artist.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Colors.white60,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (ready && !playing && !loading && error == null)
                      Center(
                        child: IconButton(
                          tooltip: tr("播放 MV"),
                          onPressed: onTogglePlay,
                          icon: const Icon(Icons.play_arrow_rounded, size: 38),
                          style: IconButton.styleFrom(
                            fixedSize: const Size(64, 64),
                            foregroundColor: Colors.white,
                            backgroundColor: const Color(0x66000000),
                            side: const BorderSide(
                              color: Colors.white24,
                              width: .5,
                            ),
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 8 + inset.bottom,
                      left: horizontal + inset.left,
                      right: horizontal + inset.right,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (error != null && ready)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      error!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  _icon(
                                    tr("重试"),
                                    Icons.refresh_rounded,
                                    onRetry,
                                  ),
                                ],
                              ),
                            ),
                          if (compact)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: timeText,
                            ),
                          SizedBox(
                            height: 28,
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 2,
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white24,
                                secondaryActiveTrackColor: Colors.white38,
                                thumbColor: Colors.white,
                                overlayColor: Colors.white12,
                                disabledActiveTrackColor: Colors.white38,
                                disabledInactiveTrackColor: Colors.white24,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 4,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 14,
                                ),
                              ),
                              child: Slider(
                                key: const ValueKey('mv-progress'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                value: progress,
                                max: max,
                                secondaryTrackValue: buffer,
                                semanticFormatterCallback: (v) =>
                                    time(Duration(milliseconds: v.round())),
                                onChanged: ready && !changingSource
                                    ? onSeek
                                    : null,
                                onChangeStart: (_) => onSeekStart(),
                                onChangeEnd: onSeekEnd,
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              _icon(
                                playing ? tr("暂停") : tr("播放"),
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                ready && !changingSource ? onTogglePlay : null,
                              ),
                              _icon(
                                tr("音量"),
                                muted
                                    ? Icons.volume_off_rounded
                                    : Icons.volume_up_rounded,
                                ready ? onVolume : null,
                              ),
                              if (!compact) ...[
                                const SizedBox(width: 10),
                                timeText,
                              ],
                              const Spacer(),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: compact ? 94 : 140,
                                ),
                                child: _label(
                                  quality == null
                                      ? tr("清晰度")
                                      : formatMvQualityLabel(quality!),
                                  tr("选择清晰度"),
                                  changingSource ? null : onQuality,
                                  dropdown: true,
                                ),
                              ),
                              _label(
                                formatMvSpeedLabel(speed),
                                tr("播放速度"),
                                ready && !changingSource ? onSpeed : null,
                              ),
                              _icon(
                                fullscreen ? tr("退出全屏") : tr("全屏"),
                                fullscreen
                                    ? Icons.fullscreen_exit_rounded
                                    : Icons.fullscreen_rounded,
                                onFullscreen,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (loading)
              const Center(
                child: SizedBox.square(
                  dimension: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            if (error != null && !ready)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: Colors.white54,
                        size: 30,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                      if (onRetry != null) ...[
                        const SizedBox(height: 10),
                        _label(tr("重试"), tr("重新加载 MV"), onRetry),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
