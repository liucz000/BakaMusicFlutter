import 'dart:async';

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
import 'mini_player_track_transition.dart';
import '../ui/shell/scroll_navigation.dart';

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
    final collapse = DockCollapseScope.of(context);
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
            return PlayerTrackSwipeSurface(
              enabled: current != null,
              contentKey: current == null
                  ? null
                  : (current.providerId, current.id),
              onPrevious: player.previous,
              onNext: player.next,
              builder: (context, offset, swipeTransition) => InkWell(
                onTap: current == null
                    ? () => openPlayerQueue(
                        context,
                        localWorkspace: localWorkspace,
                        initialWorkspace: player.workspaceQueues
                            ? (localWorkspace
                                  ? WorkspaceMode.local
                                  : WorkspaceMode.online)
                            : null,
                      )
                    : () => openPlayerPage(
                        context,
                        localWorkspace: localWorkspace,
                      ),
                child: Align(
                  heightFactor: collapse > 0 ? null : 1,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      collapse > 0 ? (compact ? 12 : 8) : 10,
                      compact ? 4 : 7,
                      6,
                      compact ? 4 : 7,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: PlayerTrackSwipeContent(
                            offset: offset,
                            child: MiniPlayerTrackTransition(
                              contentKey: current == null
                                  ? null
                                  : (current.providerId, current.id),
                              animate: !swipeTransition,
                              child: Row(
                                children: [
                                  TrackArtwork(
                                    url: current?.artwork,
                                    size: compact ? 40 : 48,
                                    radius: compact ? 14 : 24,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: _MiniPlayerMetadataFit(
                                      collapsed: collapse > 0,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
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
                                                : current?.artists.join(
                                                        ' / ',
                                                      ) ??
                                                      tr(
                                                        localWorkspace
                                                            ? '本地队列'
                                                            : '在线队列',
                                                      ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors
                                                  .onSurfaceVariantSummary,
                                            ),
                                          ),
                                          SizedBox(height: compact ? 2 : 5),
                                          const PlaybackProgress(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
                        ClipRect(
                          child: Align(
                            widthFactor: 1 - collapse,
                            // The standalone landscape bar receives a finite
                            // height; only the queue width should expand/shrink.
                            heightFactor: 1,
                            child: IgnorePointer(
                              ignoring: collapse > 0,
                              child: ExcludeSemantics(
                                excluding: collapse > 0,
                                child: IconButton(
                                  tooltip: tr("播放队列"),
                                  icon: const Icon(Icons.queue_music_rounded),
                                  onPressed: () => openPlayerQueue(
                                    context,
                                    localWorkspace: localWorkspace,
                                    initialWorkspace:
                                        player.workspaceQueues &&
                                            current == null
                                        ? (localWorkspace
                                              ? WorkspaceMode.local
                                              : WorkspaceMode.online)
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Keep the fixed collapsed frame independent of font metrics. A finite text
/// width preserves ellipsis before fitting unusually tall system fonts.
class _MiniPlayerMetadataFit extends StatelessWidget {
  const _MiniPlayerMetadataFit({required this.collapsed, required this.child});

  final bool collapsed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!collapsed) return child;
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(width: constraints.maxWidth, child: child),
      ),
    );
  }
}

/// Fade only the moving content; controls and natural track handovers keep
/// their own presentation. Clamping supports full-width drags in either direction.
class PlayerTrackSwipeContent extends StatelessWidget {
  const PlayerTrackSwipeContent({
    super.key,
    required this.offset,
    required this.child,
  });

  final double offset;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Transform.translate(
      offset: Offset(offset, 0),
      child: Opacity(
        opacity: (1 - offset.abs() / 160).clamp(0.0, 1.0),
        child: child,
      ),
    ),
  );
}

class PlayerTrackSwipeSurface extends StatefulWidget {
  const PlayerTrackSwipeSurface({
    super.key,
    required this.enabled,
    required this.onPrevious,
    required this.onNext,
    required this.builder,
    this.contentKey,
  });

  final bool enabled;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final Widget Function(
    BuildContext context,
    double offset,
    bool swipeTransition,
  )
  builder;
  final Object? contentKey;

  @override
  State<PlayerTrackSwipeSurface> createState() =>
      _PlayerTrackSwipeSurfaceState();
}

class _PlayerTrackSwipeSurfaceState extends State<PlayerTrackSwipeSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  double _startPosition = 0;
  double _displacement = 0;
  double _dragOrigin = 0;
  double? _pendingDirection;
  Timer? _pendingSwipe;
  bool _reducedMotion = false;
  bool _swipeTransition = false;

  bool get _isActive =>
      TickerMode.valuesOf(context).enabled &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  void _resetMotion() {
    _swipeTransition = false;
    _pendingSwipe?.cancel();
    _pendingDirection = null;
    _displacement = 0;
    _dragOrigin = 0;
    _motion.stop();
    _motion.value = 0;
  }

  @override
  void initState() {
    super.initState();
    _motion = AnimationController.unbounded(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion || !_isActive) _resetMotion();
  }

  @override
  void didUpdateWidget(PlayerTrackSwipeSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _resetMotion();
    } else if (oldWidget.contentKey != widget.contentKey) {
      // A playback snapshot is not a swipe. In particular, covered routes may
      // receive their latest snapshot only when they become visible again.
      final direction = _pendingDirection;
      final animate = direction != null && !_reducedMotion && _isActive;
      _resetMotion();
      _swipeTransition = animate;
      _motion.value = animate ? -direction * 64 : 0;
      _settle();
    }
  }

  void _settle() {
    if (_motion.value == 0) {
      _motion.stop();
      return;
    }
    if (_reducedMotion) {
      _motion.value = 0;
      return;
    }
    _motion.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutQuart,
    );
  }

  void _cancelGesture() {
    _displacement = 0;
    _settle();
  }

  @override
  void dispose() {
    _pendingSwipe?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerCancel: (_) => _cancelGesture(),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: widget.enabled
          ? (details) {
              setState(() => _swipeTransition = true);
              _motion.stop();
              _pendingSwipe?.cancel();
              _pendingDirection = null;
              _dragOrigin = _motion.value;
              _startPosition = details.globalPosition.dx;
              _displacement = 0;
            }
          : null,
      onHorizontalDragUpdate: widget.enabled
          ? (details) {
              _displacement = details.globalPosition.dx - _startPosition;
              if (!_reducedMotion) {
                // Follow the finger through the viewport. A bounded resistance
                // curve prevents the artwork from ever leaving the clip.
                final extent = context.size?.width ?? double.infinity;
                _motion.value = (_dragOrigin + _displacement).clamp(
                  -extent,
                  extent,
                );
              }
            }
          : null,
      onHorizontalDragEnd: widget.enabled
          ? (_) {
              final displacement = _displacement;
              _displacement = 0;
              _settle();
              if (displacement.abs() >= 48) {
                _pendingDirection = displacement.sign;
                // Failed/no-op requests must not animate an unrelated later
                // selection. Keep a short window for asynchronous snapshots.
                _pendingSwipe = Timer(const Duration(seconds: 2), () {
                  _pendingDirection = null;
                });
                if (displacement < 0) {
                  widget.onNext();
                } else {
                  widget.onPrevious();
                }
              }
            }
          : null,
      onHorizontalDragCancel: widget.enabled ? _cancelGesture : null,
      child: AnimatedBuilder(
        animation: _motion,
        builder: (context, _) =>
            widget.builder(context, _motion.value, _swipeTransition),
      ),
    ),
  );
}
