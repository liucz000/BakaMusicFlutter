import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../../widgets/current_track_locator.dart';
import 'queue_swipe_tile.dart';
import 'workspace_queue_selector.dart';
import '../../services/workspace_service.dart';
import '../../player/artwork_network.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/adaptive/adaptive_page_body.dart';

import '../../data/model/models.dart';
import '../../widgets/music_video_badge.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/track_artwork.dart';
import '../../widgets/saved_track_artwork.dart';
import '../../services/player_service.dart';

class PlayerQueuePage extends StatefulWidget {
  const PlayerQueuePage({
    super.key,
    this.sidePanel = false,
    this.embedded = false,
    this.interceptBack = false,
    this.onClose,
    this.localWorkspace = false,
    this.initialWorkspace,
  });

  final bool sidePanel;
  final bool embedded;
  final bool interceptBack;
  final VoidCallback? onClose;

  /// Initial view only. Unlock policy gates visibility; adoption stays explicit.
  final WorkspaceMode? initialWorkspace;

  /// Local entry keeps remote drafts limited to queue operations. Local songs
  /// use the shared menu, which routes collection actions to the native library.
  final bool localWorkspace;

  @override
  State<PlayerQueuePage> createState() => _PlayerQueuePageState();
}

class _PlayerQueuePageState extends State<PlayerQueuePage> {
  final _scroll = AutoScrollController(suggestedRowHeight: 80);
  final _viewportKey = GlobalKey();
  final _snackbar = MiuixSnackbarHostState();
  (Size, double, EdgeInsets)? _lastViewport;
  int _layoutRevision = 0;
  bool _initialTrackLocated = false;
  bool _preparingInitialPosition = false;
  (int, double, PlayerQueueSnapshot)? _pendingAnchor;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _showClearDialog = false, _working = false, _failed = false;
  WorkspaceMode? _view, _clearWorkspace;
  PlayerQueueSnapshot? _observedQueue;
  final _drafts = <WorkspaceMode, PlayerQueueSnapshot>{};

  bool _isActive(PlayerQueueSnapshot snapshot) =>
      !PlayerService.instance.workspaceQueues ||
      snapshot.workspace ==
          PlayerService.instance.queueNotifier.value.workspace;

  bool _canPlay(Track? track) {
    final workspace = PlayerService.instance.workspace;
    return track?.isLocal == true ||
        workspace == null ||
        workspace.snapshot?.networkAllowed == true;
  }

  String? _artwork(Track track) {
    if (!widget.localWorkspace && _canPlay(track)) return track.artwork;
    final uri = Uri.tryParse(track.artwork ?? '');
    return track.isLocal && uri != null && isLocalArtworkUri(uri)
        ? track.artwork
        : null;
  }

  Future<void> _operate(
    Future<void> Function() action, {
    bool playback = false,
  }) async {
    if (playback && _working) return;
    setState(() {
      if (playback) _working = true;
      _failed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted && playback) setState(() => _working = false);
    }
  }

  void _viewDraft(WorkspaceMode mode) {
    setState(() {
      _view = mode;
      _failed = false;
      _pendingAnchor = null;
      _lastViewport = null;
      _layoutRevision++;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _adopt(PlayerQueueSnapshot snapshot, {int? index}) async {
    final player = PlayerService.instance;
    await player.playWorkspaceDraft(
      snapshot.workspace!,
      index: index,
      expectedTrack: index == null ? null : snapshot.tracks[index],
    );
    if (player.playbackError.value != null) {
      throw StateError('queue_playback_failed');
    }
  }

  Widget _draftSliver(
    BuildContext context,
    EdgeInsets padding,
    PlayerQueueSnapshot snapshot,
  ) {
    final player = PlayerService.instance;
    final showOnline = player.workspace?.snapshot?.onlineUnlocked == true;
    if (!player.workspaceQueues ||
        (widget.embedded && _isActive(snapshot) && !showOnline && !_failed)) {
      return const SliverToBoxAdapter();
    }
    return SliverPadding(
      padding: padding + const EdgeInsets.symmetric(vertical: 8),
      sliver: SliverToBoxAdapter(
        child: WorkspaceQueueSelector(
          compact: widget.embedded,
          view: snapshot.workspace!,
          owner: player.queueNotifier.value.workspace,
          showOnline: showOnline,
          empty: snapshot.tracks.isEmpty,
          busy: _working,
          canPlay: _canPlay(snapshot.current),
          failed: _failed,
          onSelect: _viewDraft,
          onAdopt: () =>
              unawaited(_operate(() => _adopt(snapshot), playback: true)),
        ),
      ),
    );
  }

  String _subtitle(Track track) {
    return [
      track.artists.join(' / '),
      if (track.album?.trim().isNotEmpty == true) track.album!,
    ].where((value) => value.trim().isNotEmpty).join(' · ');
  }

  Future<void> _selectTrack(int index, int currentIndex) async {
    final player = PlayerService.instance;
    if (index == currentIndex) {
      await player.togglePlayPause();
    } else {
      await player.playAt(index);
    }
    if (player.playbackError.value != null) {
      throw StateError('queue_playback_failed');
    }
  }

  Widget _empty(
    BuildContext context,
    EdgeInsets padding,
    PlayerQueueSnapshot snapshot,
  ) {
    final theme = MiuixTheme.of(context);
    return CustomScrollView(
      slivers: [
        _draftSliver(context, padding, snapshot),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: padding + const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.queue_music_rounded,
                    size: 52,
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                  const SizedBox(height: 12),
                  Text(tr("播放队列为空"), style: theme.textStyles.title3),
                  const SizedBox(height: 6),
                  Text(
                    tr("从搜索结果或音乐库选择歌曲开始播放"),
                    textAlign: TextAlign.center,
                    style: theme.textStyles.body2.copyWith(
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _queueList(
    BuildContext context,
    EdgeInsets padding,
    PlayerQueueSnapshot snapshot,
  ) => LayoutBuilder(
    builder: (context, bounds) {
      _locateInitialTrack(snapshot);
      _preserveAnchor(
        bounds.biggest,
        MediaQuery.textScalerOf(context).scale(20),
        padding,
        snapshot,
      );
      return NotificationListener<ScrollStartNotification>(
        onNotification: (notification) {
          if (notification.dragDetails != null) {
            _pendingAnchor = null;
            _layoutRevision++;
          }
          return false;
        },
        child: Visibility(
          visible: !_preparingInitialPosition,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: _queueViewport(context, padding, snapshot),
        ),
      );
    },
  );

  Widget _queueViewport(
    BuildContext context,
    EdgeInsets padding,
    PlayerQueueSnapshot snapshot,
  ) {
    final player = PlayerService.instance;
    final theme = MiuixTheme.of(context);
    return CurrentTrackLocator(
      key: _viewportKey,
      currentTrack: _isActive(snapshot) ? player.currentTrack : null,
      controller: _scroll,
      tracks: snapshot.tracks,
      currentIndex: _isActive(snapshot) ? snapshot.currentIndex : null,
      buttonStyle: widget.embedded
          ? IconButton.styleFrom(
              backgroundColor: theme.colors.onSurface.withValues(alpha: .14),
              foregroundColor: theme.colors.onSurface,
              elevation: 0,
            )
          : null,
      child: CustomScrollView(
        key: const PageStorageKey('queue-scroll'),
        controller: _scroll,
        slivers: [
          _draftSliver(context, padding, snapshot),
          if (!widget.embedded)
            SliverPadding(
              padding: padding + const EdgeInsets.symmetric(vertical: 8),
              sliver: SliverToBoxAdapter(
                child: BakaCard(
                  insideMargin: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: _playbackControls(context, snapshot),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, 20),
            sliver: SliverReorderableList(
              proxyDecorator: queueDragProxy,
              itemCount: snapshot.tracks.length,
              onReorderItem: (oldIndex, newIndex) => unawaited(
                _operate(
                  () => player.reorder(
                    oldIndex,
                    newIndex,
                    workspace: snapshot.workspace,
                    expectedTrack: snapshot.tracks[oldIndex],
                  ),
                ),
              ),
              itemBuilder: (context, index) {
                final track = snapshot.tracks[index];
                final isCurrent = index == snapshot.currentIndex;
                return AutoScrollTag(
                  key: ValueKey(
                    '${track.providerId}:${track.id}:${identityHashCode(track)}',
                  ),
                  controller: _scroll,
                  index: index,
                  child: QueueSwipeTile(
                    onRemove: () => unawaited(
                      _operate(
                        () => player.removeAt(
                          index,
                          workspace: snapshot.workspace,
                          expectedTrack: track,
                        ),
                      ),
                    ),
                    child: BakaCard(
                      colors: widget.embedded
                          ? MiuixCardColors(
                              color: isCurrent
                                  ? Colors.white.withValues(alpha: .12)
                                  : Colors.transparent,
                              contentColor: Colors.white,
                            )
                          : null,
                      insideMargin: EdgeInsets.zero,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap:
                            _working ||
                                !(_canPlay(track) ||
                                    (_isActive(snapshot) &&
                                        isCurrent &&
                                        player.continuingCurrentInLocal))
                            ? null
                            : () => unawaited(
                                _operate(
                                  () => _isActive(snapshot)
                                      ? _selectTrack(
                                          index,
                                          snapshot.currentIndex,
                                        )
                                      : _adopt(snapshot, index: index),
                                  playback: true,
                                ),
                              ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                          child: Row(
                            children: [
                              Stack(
                                alignment: Alignment.center,
                                children: [
                                  if (track.isLocal)
                                    SavedTrackArtwork(track: track)
                                  else
                                    TrackArtwork(
                                      url: _artwork(track),
                                      size: 48,
                                    ),
                                  if (isCurrent)
                                    Container(
                                      width: 48,
                                      height: 48,
                                      decoration: BoxDecoration(
                                        color: Colors.black45,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        _isActive(snapshot)
                                            ? Icons.graphic_eq_rounded
                                            : Icons.bookmark_rounded,
                                        color: Colors.white,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textStyles.body1.copyWith(
                                        color: isCurrent
                                            ? theme.colors.primary
                                            : theme.colors.onSurface,
                                      ),
                                    ),
                                    if (_subtitle(track).isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        _subtitle(track),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textStyles.body2.copyWith(
                                          color: theme
                                              .colors
                                              .onSurfaceVariantSummary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (!track.isLocal &&
                                  (widget.localWorkspace ||
                                      !_isActive(snapshot) ||
                                      player
                                              .workspace
                                              ?.snapshot
                                              ?.networkAllowed ==
                                          false))
                                IconButton(
                                  tooltip: tr('从列表移除'),
                                  onPressed: _working
                                      ? null
                                      : () => unawaited(
                                          _operate(
                                            () => player.removeAt(
                                              index,
                                              workspace: snapshot.workspace,
                                              expectedTrack: track,
                                            ),
                                          ),
                                        ),
                                  icon: const Icon(Icons.remove_circle_outline),
                                )
                              else ...[
                                if (!track.isLocal)
                                  MusicVideoBadge(track: track),
                                IconButton(
                                  tooltip: tr("歌曲选项"),
                                  onPressed: () => showTrackActions(
                                    this.context,
                                    track,
                                    onFeedback: _snackbar.showSnackbar,
                                    onRemove: () => player.removeAt(
                                      index,
                                      workspace: snapshot.workspace,
                                      expectedTrack: track,
                                    ),
                                  ),
                                  icon: const Icon(Icons.more_vert_rounded),
                                ),
                              ],
                              ReorderableDragStartListener(
                                index: index,
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    color: theme.colors.onSurfaceVariantSummary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _playbackControls(BuildContext context, PlayerQueueSnapshot snapshot) {
    final player = PlayerService.instance;
    final theme = MiuixTheme.of(context);
    final active = _isActive(snapshot);
    final shuffle = ValueListenableBuilder<bool>(
      valueListenable: player.shuffleNotifier,
      builder: (context, enabled, _) => IconButton(
        tooltip: tr('随机播放'),
        onPressed: !active || _working
            ? null
            : () => unawaited(_operate(player.toggleShuffle)),
        icon: Icon(
          Icons.shuffle_rounded,
          color: enabled
              ? theme.colors.primary
              : theme.colors.onSurfaceVariantSummary,
        ),
      ),
    );
    final loop = ValueListenableBuilder<BakaLoopMode>(
      valueListenable: player.loopModeNotifier,
      builder: (context, mode, _) {
        final label = switch (mode) {
          BakaLoopMode.off => tr('顺序播放'),
          BakaLoopMode.all => tr('列表循环'),
          BakaLoopMode.one => tr('单曲循环'),
        };
        final icon = Icon(
          mode == BakaLoopMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
        );
        final onPressed = !active || _working
            ? null
            : () => unawaited(_operate(player.cycleLoopMode));
        return widget.embedded
            ? TextButton.icon(
                key: const ValueKey('queue-playback-mode'),
                onPressed: onPressed,
                style: TextButton.styleFrom(
                  foregroundColor: theme.colors.onSurface,
                  backgroundColor: theme.colors.onSurface.withValues(alpha: .1),
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                icon: icon,
                label: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            : Tooltip(
                message: label,
                child: MiuixIconButton(
                  onPressed: onPressed,
                  child: IconTheme(
                    data: IconThemeData(
                      color: mode == BakaLoopMode.off
                          ? theme.colors.onSurfaceVariantSummary
                          : theme.colors.primary,
                    ),
                    child: icon,
                  ),
                ),
              );
      },
    );
    if (widget.embedded) {
      return Padding(
        key: const ValueKey('queue-playback-footer'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Divider(
              height: 8,
              color: theme.colors.onSurface.withValues(alpha: .12),
            ),
            Row(
              children: [
                Flexible(child: loop),
                const SizedBox(width: 8),
                if (active) shuffle,
              ],
            ),
          ],
        ),
      );
    }
    return Row(
      children: [
        if (active) shuffle,
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            tr('{0} 首 · 长按右侧把手调整顺序', [snapshot.tracks.length]),
            style: theme.textStyles.body2.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ),
        if (active) loop,
      ],
    );
  }

  Rect? _rect(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final offset = box.localToGlobal(Offset.zero);
    return offset.isFinite ? offset & box.size : null;
  }

  void _locateInitialTrack(PlayerQueueSnapshot snapshot) {
    if (_initialTrackLocated ||
        !_isActive(snapshot) ||
        snapshot.currentIndex < 0 ||
        snapshot.currentIndex >= snapshot.tracks.length) {
      return;
    }
    // Lay out the lazy list without painting it until the target is ready.
    // The first visible list frame must already show the playing entry.
    _initialTrackLocated = true;
    _preparingInitialPosition = true;
    final view = _view;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_prepareInitialPosition(view));
    });
  }

  Future<void> _prepareInitialPosition(WorkspaceMode? view) async {
    try {
      if (!mounted || !_scroll.hasClients || _view != view) return;
      final snapshot = PlayerService.instance.queueNotifier.value;
      final index = snapshot.currentIndex;
      if (index < 0 || index >= snapshot.tracks.length) return;
      await _scroll.scrollToIndex(
        index,
        preferPosition: AutoScrollPosition.middle,
        duration: const Duration(milliseconds: 1),
      );
      // Wait for the final scroll offset to be laid out before revealing rows.
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      if (mounted) setState(() => _preparingInitialPosition = false);
    }
  }

  /// Resizing changes summary/row heights, so retain a mounted row and its
  /// intra-row position, not pixels measured with the previous font/viewport.
  void _preserveAnchor(
    Size size,
    double fontSize,
    EdgeInsets padding,
    PlayerQueueSnapshot snapshot,
  ) {
    final previous = _lastViewport;
    final next = (size, fontSize, padding);
    if (next == previous) return;
    _lastViewport = next;
    final revision = ++_layoutRevision;
    final pending = _pendingAnchor;
    if (pending != null && identical(pending.$3, snapshot)) {
      _scheduleAnchor(pending.$1, pending.$2, revision, snapshot);
      return;
    }
    _pendingAnchor = null;
    if (previous == null ||
        !_scroll.hasClients ||
        _scroll.offset <= 0 ||
        _scroll.position.isScrollingNotifier.value) {
      return;
    }
    final viewport = _rect(_viewportKey.currentContext);
    if (viewport == null) return;
    for (final entry in _scroll.tagMap.entries) {
      final row = _rect(entry.value.context);
      if (row == null || row.top > viewport.top || row.bottom <= viewport.top) {
        continue;
      }
      final fraction = ((viewport.top - row.top) / row.height).clamp(0.0, 1.0);
      _scheduleAnchor(entry.key, fraction, revision, snapshot);
      break;
    }
  }

  void _scheduleAnchor(
    int index,
    double fraction,
    int revision,
    PlayerQueueSnapshot snapshot,
  ) {
    // Miuix measures its header after layout. Carry the original anchor through
    // that second pass instead of reading row geometry before a jump is laid out.
    _pendingAnchor = (index, fraction, snapshot);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_restoreAnchor(index, fraction, revision, snapshot));
    });
  }

  Future<void> _restoreAnchor(
    int index,
    double fraction,
    int revision,
    PlayerQueueSnapshot snapshot,
  ) async {
    bool valid() =>
        mounted &&
        revision == _layoutRevision &&
        _scroll.hasClients &&
        // A simultaneous native reorder/removal takes priority over restoring
        // an obsolete index. Queue identity/order remain service-owned.
        identical(PlayerService.instance.queueNotifier.value, snapshot);
    if (!valid()) return;
    if (!_scroll.tagMap.containsKey(index)) {
      await _scroll.scrollToIndex(
        index,
        preferPosition: AutoScrollPosition.begin,
        duration: const Duration(milliseconds: 40),
      );
    }
    if (!mounted || !valid()) return;
    final viewport = _rect(_viewportKey.currentContext);
    final row = _rect(_scroll.tagMap[index]?.context);
    if (viewport == null || row == null) return;
    final delta = row.top + row.height * fraction - viewport.top;
    if (delta.abs() > .5) {
      _scroll.jumpTo(
        (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && revision == _layoutRevision) _pendingAnchor = null;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Widget _header(
    BuildContext context,
    bool compact,
    PlayerQueueSnapshot snapshot,
  ) {
    final theme = MiuixTheme.of(context);
    return Material(
      color: widget.embedded ? Colors.transparent : theme.colors.surface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.embedded && !widget.sidePanel) ...[
                Tooltip(
                  message: tr('关闭'),
                  child: InkWell(
                    onTap:
                        widget.onClose ??
                        () => Navigator.of(context).maybePop(),
                    borderRadius: BorderRadius.circular(12),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(
                        child: Text(
                          tr('向下滑动返回播放界面'),
                          style: theme.textStyles.body2.copyWith(
                            color: theme.colors.onSurfaceVariantSummary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (snapshot.current != null)
                  Row(
                    children: [
                      TrackArtwork(url: _artwork(snapshot.current!), size: 44),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              snapshot.current!.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textStyles.body1.copyWith(
                                color: theme.colors.onSurface,
                              ),
                            ),
                            Text(
                              snapshot.current!.artists.join(' / '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textStyles.body2.copyWith(
                                color: theme.colors.onSurfaceVariantSummary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    if (widget.embedded)
                      Text(
                        '${snapshot.currentIndex < 0 ? 0 : snapshot.currentIndex + 1} / ${snapshot.tracks.length}',
                        key: const ValueKey('queue-position'),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      )
                    else
                      Tooltip(
                        message: widget.sidePanel ? tr('关闭') : tr('返回'),
                        child: MiuixIconButton(
                          minWidth: 48,
                          minHeight: 48,
                          onPressed:
                              widget.onClose ??
                              () => Navigator.of(context).maybePop(),
                          child: Icon(
                            widget.sidePanel
                                ? Icons.close_rounded
                                : Icons.arrow_back_rounded,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          tr('播放队列'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textStyles.title3.copyWith(
                            color: theme.colors.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    Tooltip(
                      message: tr('清空播放队列'),
                      child: MiuixIconButton(
                        minWidth: 48,
                        minHeight: 48,
                        onPressed: _working || snapshot.tracks.isEmpty
                            ? null
                            : () => setState(() {
                                _showClearDialog = true;
                                _clearWorkspace = snapshot.workspace;
                              }),
                        child: const Icon(Icons.delete_sweep_outlined),
                      ),
                    ),
                  ],
                ),
              ),
              if (!compact)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    tr(
                      PlayerService.instance.workspaceQueues
                          ? '点按播放，拖动排序'
                          : '点按切歌，拖动排序',
                    ),
                    textAlign: TextAlign.center,
                    style: theme.textStyles.body2.copyWith(
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    // Only the in-player content uses light ink over the artwork backdrop.
    // Keep this State's context on the app theme for showTrackActions and its
    // follow-up sheets, just like the player's other song-menu entry points.
    return widget.embedded
        ? MiuixTheme(
            data: MiuixThemeData.dark(),
            child: Builder(builder: _buildQueue),
          )
        : _buildQueue(context);
  }

  Widget _buildQueue(BuildContext context) {
    final player = PlayerService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        player.queueNotifier,
        if (player.workspace != null) player.workspace!,
      ]),
      builder: (context, _) {
        final active = player.queueNotifier.value;
        if (!identical(active, _observedQueue)) {
          _observedQueue = active;
          _drafts.clear();
        }
        final showOnline = player.workspace?.snapshot?.onlineUnlocked == true;
        final mode = showOnline
            ? (_view ??
                  widget.initialWorkspace ??
                  active.workspace ??
                  WorkspaceMode.local)
            : WorkspaceMode.local;
        final snapshot = player.workspaceQueues && mode != active.workspace
            ? _drafts.putIfAbsent(mode, () => player.workspaceDraft(mode))
            : active;
        final compact =
            AdaptiveLayout.of(context).compactHeight || widget.sidePanel;
        return PopScope<void>(
          canPop: !_showClearDialog && !widget.interceptBack,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _showClearDialog) {
              setState(() => _showClearDialog = false);
            } else if (!didPop && widget.interceptBack) {
              widget.onClose?.call();
            }
          },
          child: MiuixScaffold(
            containerColor: widget.embedded ? Colors.transparent : null,
            snackbarHost: MiuixSnackbarHost(state: _snackbar),
            topBar: _header(context, compact, snapshot),
            bottomBar:
                widget.embedded &&
                    snapshot.tracks.isNotEmpty &&
                    _isActive(snapshot)
                ? _playbackControls(context, snapshot)
                : null,
            content: (padding) => AdaptivePageBody(
              padding: padding,
              builder: (context, padding) => Material(
                type: MaterialType.transparency,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    snapshot.tracks.isEmpty
                        ? _empty(context, padding, snapshot)
                        : _queueList(context, padding, snapshot),
                    Positioned.fill(
                      child: AdaptiveOverlayDialog(
                        show: _showClearDialog,
                        title: tr('清空播放队列'),
                        summary: tr(
                          player.workspaceQueues
                              ? '只清空这份队列；如果正在播放它，播放也会停止。'
                              : '当前播放也会停止。',
                        ),
                        onDismissRequest: () =>
                            setState(() => _showClearDialog = false),
                        content: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            MiuixTextButton(
                              tr('取消'),
                              onPressed: () =>
                                  setState(() => _showClearDialog = false),
                            ),
                            MiuixButton(
                              onPressed: () {
                                final target = _clearWorkspace;
                                setState(() => _showClearDialog = false);
                                unawaited(
                                  _operate(
                                    () => player.clearQueue(workspace: target),
                                  ),
                                );
                              },
                              child: Text(tr('清空')),
                            ),
                          ],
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
    );
  }
}
