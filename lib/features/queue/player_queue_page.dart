import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../../widgets/current_track_locator.dart';
import 'queue_swipe_tile.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/adaptive/adaptive_page_body.dart';

import '../../data/model/models.dart';
import '../../widgets/music_video_badge.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/track_artwork.dart';
import '../../services/player_service.dart';

class PlayerQueuePage extends StatefulWidget {
  const PlayerQueuePage({
    super.key,
    this.sidePanel = false,
    this.localWorkspace = false,
  });

  final bool sidePanel;

  /// Local entry exposes queue operations only; never load remote artwork or
  /// open the legacy track menu from this workspace.
  final bool localWorkspace;

  @override
  State<PlayerQueuePage> createState() => _PlayerQueuePageState();
}

class _PlayerQueuePageState extends State<PlayerQueuePage> {
  final _scroll = AutoScrollController(suggestedRowHeight: 80);
  final _viewportKey = GlobalKey();
  (Size, double, EdgeInsets)? _lastViewport;
  int _layoutRevision = 0;
  (int, double, PlayerQueueSnapshot)? _pendingAnchor;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  bool _showClearDialog = false;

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
  }

  Widget _empty(BuildContext context, EdgeInsets padding) {
    final theme = MiuixTheme.of(context);
    return CustomScrollView(
      slivers: [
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
        child: _queueViewport(context, padding, snapshot),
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
      currentTrack: player.currentTrack,
      controller: _scroll,
      tracks: snapshot.tracks,
      currentIndex: snapshot.currentIndex,
      child: CustomScrollView(
        key: const PageStorageKey('queue-scroll'),
        controller: _scroll,
        slivers: [
          SliverPadding(
            padding: padding + const EdgeInsets.symmetric(vertical: 8),
            sliver: SliverToBoxAdapter(
              child: BakaCard(
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    ValueListenableBuilder<bool>(
                      valueListenable: player.shuffleNotifier,
                      builder: (context, enabled, _) => IconButton(
                        tooltip: tr('随机播放'),
                        onPressed: () => unawaited(player.toggleShuffle()),
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: enabled
                              ? theme.colors.primary
                              : theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr("{0} 首 · 长按右侧把手调整顺序", [snapshot.tracks.length]),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ),
                    ValueListenableBuilder<BakaLoopMode>(
                      valueListenable: player.loopModeNotifier,
                      builder: (context, mode, _) => MiuixIconButton(
                        onPressed: () => unawaited(player.cycleLoopMode()),
                        child: Icon(
                          mode == BakaLoopMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          color: mode == BakaLoopMode.off
                              ? theme.colors.onSurfaceVariantSummary
                              : theme.colors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, 20),
            sliver: SliverReorderableList(
              proxyDecorator: queueDragProxy,
              itemCount: snapshot.tracks.length,
              onReorderItem: (oldIndex, newIndex) =>
                  unawaited(player.reorder(oldIndex, newIndex)),
              itemBuilder: (context, index) {
                final track = snapshot.tracks[index];
                final isCurrent = index == snapshot.currentIndex;
                return AutoScrollTag(
                  key: ValueKey(
                    '${track.platform}:${track.id}:${identityHashCode(track)}',
                  ),
                  controller: _scroll,
                  index: index,
                  child: QueueSwipeTile(
                    onRemove: () => unawaited(player.removeAt(index)),
                    child: BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => unawaited(
                          _selectTrack(index, snapshot.currentIndex),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                          child: Row(
                            children: [
                              Stack(
                                alignment: Alignment.center,
                                children: [
                                  TrackArtwork(
                                    url: widget.localWorkspace
                                        ? null
                                        : track.artwork,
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
                                      child: const Icon(
                                        Icons.graphic_eq_rounded,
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
                              if (widget.localWorkspace)
                                IconButton(
                                  tooltip: tr('从列表移除'),
                                  onPressed: () =>
                                      unawaited(player.removeAt(index)),
                                  icon: const Icon(Icons.remove_circle_outline),
                                )
                              else ...[
                                MusicVideoBadge(track: track),
                                IconButton(
                                  tooltip: tr("歌曲选项"),
                                  onPressed: () => showTrackActions(
                                    context,
                                    track,
                                    onRemove: () => player.removeAt(index),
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

  Rect? _rect(BuildContext? context) {
    final box = context?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final offset = box.localToGlobal(Offset.zero);
    return offset.isFinite ? offset & box.size : null;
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

  Widget _header(BuildContext context, bool compact) {
    final theme = MiuixTheme.of(context);
    return Material(
      color: theme.colors.surface,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Tooltip(
                      message: widget.sidePanel ? tr('关闭') : tr('返回'),
                      child: MiuixIconButton(
                        minWidth: 48,
                        minHeight: 48,
                        onPressed: () => Navigator.of(context).maybePop(),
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
                    ValueListenableBuilder<PlayerQueueSnapshot>(
                      valueListenable: PlayerService.instance.queueNotifier,
                      builder: (context, snapshot, _) => Tooltip(
                        message: tr('清空播放队列'),
                        child: MiuixIconButton(
                          minWidth: 48,
                          minHeight: 48,
                          onPressed: snapshot.tracks.isEmpty
                              ? null
                              : () => setState(() => _showClearDialog = true),
                          child: const Icon(Icons.delete_sweep_outlined),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!compact)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    tr('点按切歌，拖动排序'),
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

    final player = PlayerService.instance;
    final compact =
        AdaptiveLayout.of(context).compactHeight || widget.sidePanel;
    return PopScope<void>(
      canPop: !_showClearDialog,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _showClearDialog) {
          setState(() => _showClearDialog = false);
        }
      },
      child: MiuixScaffold(
        topBar: _header(context, compact),
        content: (padding) => AdaptivePageBody(
          padding: padding,
          builder: (context, padding) => Material(
            type: MaterialType.transparency,
            child: ValueListenableBuilder<PlayerQueueSnapshot>(
              valueListenable: player.queueNotifier,
              builder: (context, snapshot, _) => Stack(
                fit: StackFit.expand,
                children: [
                  snapshot.tracks.isEmpty
                      ? _empty(context, padding)
                      : _queueList(context, padding, snapshot),
                  Positioned.fill(
                    child: AdaptiveOverlayDialog(
                      show: _showClearDialog,
                      title: tr("清空播放队列"),
                      summary: tr("当前播放也会停止。"),
                      onDismissRequest: () =>
                          setState(() => _showClearDialog = false),
                      content: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          MiuixTextButton(
                            tr("取消"),
                            onPressed: () =>
                                setState(() => _showClearDialog = false),
                          ),
                          MiuixButton(
                            onPressed: () {
                              setState(() => _showClearDialog = false);
                              unawaited(player.clearQueue());
                            },
                            child: Text(tr("清空")),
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
      ),
    );
  }
}
