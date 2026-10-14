import 'package:baka_music/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../features/queue/player_queue_presenter.dart';
import '../player/player_navigation.dart';
import '../services/player_service.dart';
import '../services/workspace_service.dart';
import 'track_artwork.dart';
import 'glass_dock.dart';
import 'playback_progress.dart';

class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({
    super.key,
    this.compact = false,
    this.localWorkspace = false,
  });

  final bool compact;
  final bool localWorkspace;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final player = PlayerService.instance;
    final colors = MiuixTheme.of(context).colors;
    return GlassDockSurface(
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(32),
        clipBehavior: Clip.antiAlias,
        child: ListenableBuilder(
          listenable: Listenable.merge([
            player.currentTrack,
            if (player.workspace != null) player.workspace!,
          ]),
          builder: (context, _) {
            final current = player.currentTrack.value;
            final content = InkWell(
              onTap: current == null
                  ? null
                  : () =>
                        openPlayerPage(context, localWorkspace: localWorkspace),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      compact ? 4 : 7,
                      6,
                      compact ? 4 : 7,
                    ),
                    child: Row(
                      children: [
                        TrackArtwork(
                          url: current?.artwork,
                          size: compact ? 40 : 48,
                          radius: compact ? 14 : 24,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                current?.title ?? tr("播放队列"),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: colors.onSurface,
                                ),
                              ),
                              SizedBox(height: compact ? 1 : 3),
                              Text(
                                player.continuingCurrentInLocal
                                    ? tr('在线音源 · 只听完当前曲')
                                    : current?.artists.join(' / ') ??
                                          tr(localWorkspace ? '本地队列' : '在线队列'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.onSurfaceVariantSummary,
                                ),
                              ),
                              SizedBox(height: compact ? 2 : 5),
                              const PlaybackProgress(),
                            ],
                          ),
                        ),
                        StreamBuilder<bool>(
                          stream: player.playingStream,
                          initialData: player.isPlaying,
                          builder: (_, snapshot) => IconButton(
                            tooltip: snapshot.data == true
                                ? tr("暂停")
                                : tr("播放"),
                            onPressed: current == null
                                ? null
                                : player.togglePlayPause,
                            icon: Icon(
                              snapshot.data == true
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 30,
                            ),
                          ),
                        ),
                        if (compact)
                          IconButton(
                            tooltip: tr('下一首'),
                            onPressed: current == null ? null : player.next,
                            icon: const Icon(Icons.skip_next_rounded),
                          ),
                        IconButton(
                          tooltip: tr("播放队列"),
                          icon: const Icon(Icons.queue_music_rounded),
                          onPressed: () => openPlayerQueue(
                            context,
                            localWorkspace: localWorkspace,
                            initialWorkspace:
                                player.workspaceQueues && current == null
                                ? (localWorkspace
                                      ? WorkspaceMode.local
                                      : WorkspaceMode.online)
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            return PlayerTrackSwipeSurface(
              enabled: current != null,
              onPrevious: player.previous,
              onNext: player.next,
              child: content,
            );
          },
        ),
      ),
    );
  }
}

class PlayerTrackSwipeSurface extends StatefulWidget {
  const PlayerTrackSwipeSurface({
    super.key,
    required this.enabled,
    required this.onPrevious,
    required this.onNext,
    required this.child,
  });

  final bool enabled;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final Widget child;

  @override
  State<PlayerTrackSwipeSurface> createState() =>
      _PlayerTrackSwipeSurfaceState();
}

class _PlayerTrackSwipeSurfaceState extends State<PlayerTrackSwipeSurface> {
  double _startPosition = 0;
  double _displacement = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onHorizontalDragStart: widget.enabled
        ? (details) {
            _startPosition = details.globalPosition.dx;
            _displacement = 0;
          }
        : null,
    onHorizontalDragUpdate: widget.enabled
        ? (details) {
            _displacement = details.globalPosition.dx - _startPosition;
          }
        : null,
    onHorizontalDragEnd: widget.enabled
        ? (_) {
            final displacement = _displacement;
            _displacement = 0;
            if (displacement <= -48) {
              widget.onPrevious();
            } else if (displacement >= 48) {
              widget.onNext();
            }
          }
        : null,
    onHorizontalDragCancel: widget.enabled ? () => _displacement = 0 : null,
    child: widget.child,
  );
}
