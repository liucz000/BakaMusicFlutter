import 'local_track_artwork.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/music_track_row.dart';
import '../../widgets/track_artwork.dart';
import '../../ui/shell/workspace_page_scaffold.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'local_workspace_surface.dart';
import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'local_track_list.dart';
import 'local_playback_intent.dart';
import '../../widgets/baka_card.dart';

/// Bounded native collection browser, also used as an explicit add destination.
class LocalPlaylistsPage extends StatefulWidget {
  const LocalPlaylistsPage({
    super.key,
    required this.library,
    required this.onPlay,
    this.onPlayQueue,
    this.addEntry,
    this.addTarget,
    this.root = false,
  }) : assert(addEntry == null || addTarget == null);
  final bool root;
  final LocalLibraryService library;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;
  final LocalMetadataEntry? addEntry;

  /// Stable identities from the shared player; Rust validates the pair.
  final ({String trackId, String assetId})? addTarget;

  @override
  State<LocalPlaylistsPage> createState() => _LocalPlaylistsPageState();
}

class _LocalPlaylistsPageState extends State<LocalPlaylistsPage> {
  final _name = TextEditingController();
  final _scroll = ScrollController();
  final _previous = <String?>[];
  List<LocalPlaylist> _playlists = const [];
  List<LocalPlaylistEntry> _entries = const [];
  LocalPlaylist? _selected;
  String? _cursor;
  bool _loading = true, _busy = false, _failed = false;
  int _request = 0;
  bool _tooLarge = false;
  bool _refreshPending = false;
  bool _nameRequired = false;

  ({String trackId, String assetId})? get _addTarget {
    final entry = widget.addEntry;
    return widget.addTarget ??
        (entry == null
            ? null
            : (trackId: entry.asset.trackId, assetId: entry.asset.id));
  }

  @override
  void initState() {
    super.initState();
    LocalLibraryService.playlistsRevision.addListener(_playlistsChanged);
    _load(reset: true);
  }

  @override
  void dispose() {
    LocalLibraryService.playlistsRevision.removeListener(_playlistsChanged);
    _request++;
    _name.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _playlistsChanged() {
    if (_busy) {
      _refreshPending = true;
      return;
    }
    _load(preserveScroll: true);
  }

  Future<void> _load({bool reset = false, bool preserveScroll = false}) async {
    final request = ++_request;
    if (reset) {
      _cursor = null;
      _previous.clear();
    }
    setState(() {
      _loading = true;
      _failed = false;
      _tooLarge = false;
    });
    try {
      final selected = _selected;
      if (selected == null) {
        final items = await widget.library.playlists(afterId: _cursor);
        if (!mounted || request != _request) return;
        setState(() => _playlists = items);
      } else {
        final summary = await widget.library.playlist(selected.id);
        final items = await widget.library.playlistPage(
          selected.id,
          afterPosition: _cursor ?? '0',
        );
        if (!mounted || request != _request) return;
        setState(() {
          _selected = summary;
          _entries = items;
        });
      }
      if (!preserveScroll && _scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _loading) return;
    setState(() {
      _busy = true;
      _failed = false;
      _tooLarge = false;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() {
          _failed = true;
          _tooLarge =
              error is RustBridgeException &&
              error.message.contains('local_library_playlist_too_large');
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_refreshPending) {
          _refreshPending = false;
          await _load(preserveScroll: true);
        }
      }
    }
  }

  Future<void> _saveName() async {
    if (_busy || _loading) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameRequired = true);
      return;
    }
    setState(() => _nameRequired = false);
    final selected = _selected;
    final target = _addTarget;
    final route = ModalRoute.of(context);
    await _run(() async {
      if (selected != null) {
        await widget.library.renamePlaylist(selected.id, name);
      } else if (target != null) {
        await widget.library.createPlaylistWithTrack(
          name,
          trackId: target.trackId,
          assetId: target.assetId,
        );
        if (mounted && route?.isCurrent == true) {
          Navigator.of(context).pop(true);
        }
        return;
      } else {
        await widget.library.createPlaylist(name);
      }
      if (!mounted) return;
      if (selected == null) _name.clear();
      await _load(reset: selected == null);
    });
  }

  Future<void> _choose(LocalPlaylist playlist) async {
    final target = _addTarget;
    if (target != null) {
      final route = ModalRoute.of(context);
      await _run(() async {
        await widget.library.setPlaylistTrack(
          playlist.id,
          trackId: target.trackId,
          assetId: target.assetId,
          present: true,
        );
        if (mounted && route?.isCurrent == true) {
          Navigator.of(context).pop(true);
        }
      });
    } else {
      setState(() {
        _selected = playlist;
        _name.text = playlist.title;
      });
      await _load(reset: true);
    }
  }

  Future<bool> _checkPlaybackSource(
    LocalMetadataEntry entry,
    bool Function() isCurrentIntent,
  ) async {
    final source = await widget.library.source(entry.asset.sourceId);
    if (!mounted || !isCurrentIntent()) return false;
    if (!entry.asset.available ||
        source.availability != LocalSourceAvailability.available) {
      throw StateError('local_playlist_source_unavailable');
    }
    return true;
  }

  Future<void> _playAll() => _run(() async {
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    final snapshot = await widget.library.playlistPlayback(_selected!.id);
    if (!mounted || !isCurrentIntent()) return;
    if (snapshot.tracks.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('暂无可播放曲目')),
          content: Text(tr('歌单为空或来源暂不可用，当前队列保持不变。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('确定')),
            ),
          ],
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('播放全部')),
        content: Text(
          tr('将替换当前队列并播放 {0} 首歌曲，跳过 {1} 首暂不可用曲目。', [
            snapshot.tracks.length,
            snapshot.skipped,
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('开始播放')),
          ),
        ],
      ),
    );
    if (!mounted || !isCurrentIntent() || confirmed != true) return;
    if (!await _checkPlaybackSource(snapshot.tracks.first, isCurrentIntent)) {
      return;
    }
    await widget.onPlayQueue!(
      snapshot.tracks
          .map(
            (entry) => Track(
              platform: Track.localPlatform,
              id: entry.asset.trackId,
              title: entry.metadata?.title ?? tr('未读取标题'),
              artists: entry.metadata?.artists ?? const [],
              album: entry.metadata?.album,
              durationMs: entry.metadata?.durationMs,
              raw: {'assetId': entry.asset.id},
            ),
          )
          .toList(growable: false),
    );
  });

  Future<void> _delete() async {
    final playlist = _selected!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除歌单')),
        content: Text(tr('删除“{0}”？只移除歌单，音乐文件和收藏会保留。', [playlist.title])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await widget.library.deletePlaylist(playlist.id);
      if (!mounted) return;
      _selected = null;
      _name.clear();
      await _load(reset: true);
    });
  }

  Future<void> _playEntry(LocalPlaylistEntry item) => _run(() async {
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    final entry = item.track;
    if (!await _checkPlaybackSource(entry, isCurrentIntent)) return;
    await widget.onPlay(
      Track(
        platform: Track.localPlatform,
        id: entry.asset.trackId,
        title: entry.metadata?.title ?? tr('未读取标题'),
        artists: entry.metadata?.artists ?? const [],
        album: entry.metadata?.album,
        durationMs: entry.metadata?.durationMs,
        raw: {'assetId': entry.asset.id},
      ),
    );
  });

  Widget _card(Widget child, {VoidCallback? onPressed, Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 12),
    child: BakaCard(
      onPressed: onPressed,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final disabled = _loading || _busy;
    final selected = _selected;
    final hasNext =
        (selected == null ? _playlists.length : _entries.length) == 50;
    return WorkspacePageScaffold(
      title: tr('歌单'),
      subtitle: tr('把喜欢的歌，留在一起'),
      secondary: !widget.root,
      topBar: widget.root
          ? null
          : MiuixSmallTopAppBar(
              title: tr(
                _addTarget == null ? (widget.root ? '歌单' : '本地歌单') : '添加到本地歌单',
              ),
              navigationIcon: widget.root
                  ? null
                  : IconButton(
                      tooltip: tr('返回'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back),
                    ),
            ),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 960,
        builder: (context, insets) => ListView(
          controller: _scroll,
          padding: insets + const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            if (selected == null && _addTarget == null)
              _card(
                Row(
                  children: [
                    const TrackArtwork(
                      placeholderLabel: '',
                      placeholderIcon: Icons.favorite_rounded,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: MiuixArrowPreference(
                        title: tr('我喜欢'),
                        onClick: () => Navigator.of(context).push(
                          AdaptivePageRoute<void>(
                            builder: (context) => MiuixScaffold(
                              containerColor: localWorkspaceSurface(context),
                              topBar: MiuixSmallTopAppBar(
                                title: tr('我喜欢'),
                                navigationIcon: IconButton(
                                  tooltip: tr('返回'),
                                  onPressed: () => Navigator.of(context).pop(),
                                  icon: const Icon(Icons.arrow_back),
                                ),
                              ),
                              content: (padding) => AdaptivePageBody(
                                padding: padding,
                                maxWidth: 960,
                                builder: (context, insets) => Padding(
                                  padding: insets,
                                  child: LocalTrackList(
                                    library: widget.library,
                                    source: null,
                                    onPlay: widget.onPlay,
                                    onPlayQueue: widget.onPlayQueue,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_failed)
              Text(
                tr(
                  _tooLarge ? '歌单过大，无法整单播放。请拆分歌单后重试，当前队列保持不变。' : '歌单操作失败，请重试。',
                ),
              ),
            if (_loading || _busy) Text(tr('正在处理…')),
            if (selected != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected.title,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(tr('{0} 首', [selected.trackCount])),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (widget.onPlayQueue != null)
                          MiuixTextButton(
                            tr('播放全部'),
                            minHeight: 48,
                            onPressed: disabled ? null : _playAll,
                          ),
                        MiuixTextButton(
                          tr('全部歌单'),
                          minHeight: 48,
                          onPressed: disabled
                              ? null
                              : () {
                                  _selected = null;
                                  _name.clear();
                                  _load(reset: true);
                                },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            _card(
              ExpansionTile(
                key: const ValueKey('local-playlist-editor'),
                maintainState: true,
                tilePadding: EdgeInsets.zero,
                shape: const Border(),
                collapsedShape: const Border(),
                leading: Icon(
                  selected == null ? Icons.add_rounded : Icons.edit_outlined,
                ),
                title: Text(
                  tr(selected == null ? '创建歌单' : '编辑歌单'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        key: const ValueKey('local-playlist-name'),
                        controller: _name,
                        maxLength: 120,
                        enabled: !disabled,
                        decoration: InputDecoration(
                          labelText: tr('歌单名称'),
                          errorText: _nameRequired ? tr('请输入歌单名称') : null,
                        ),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _saveName(),
                        onChanged: (_) {
                          if (_nameRequired) {
                            setState(() => _nameRequired = false);
                          }
                        },
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          MiuixTextButton(
                            tr(
                              selected != null
                                  ? '保存名称'
                                  : _addTarget != null
                                  ? '创建并添加'
                                  : '创建',
                            ),
                            minHeight: 48,
                            onPressed: disabled ? null : _saveName,
                          ),
                          MiuixTextButton(
                            tr('刷新'),
                            minHeight: 48,
                            onPressed: disabled ? null : () => _load(),
                          ),
                          if (selected != null)
                            MiuixTextButton(
                              tr('删除歌单'),
                              minHeight: 48,
                              onPressed: disabled ? null : _delete,
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
              key: const ValueKey('local-playlist-editor-card'),
            ),
            if (!_loading && selected == null) ...[
              if (_playlists.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    children: [
                      const TrackArtwork(
                        placeholderLabel: '',
                        size: 72,
                        placeholderIcon: Icons.queue_music_rounded,
                      ),
                      const SizedBox(height: 16),
                      Text(tr('还没有本地歌单')),
                    ],
                  ),
                ),
              for (final playlist in _playlists)
                _card(
                  Row(
                    children: [
                      TrackArtwork(placeholderLabel: playlist.title, size: 64),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              playlist.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr('{0} 首', [playlist.trackCount]),
                              style: TextStyle(
                                fontSize: 13,
                                color: MiuixTheme.of(context)
                                    .colors
                                    .onSurfaceVariantSummary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: tr(_addTarget == null ? '打开歌单' : '添加到此歌单'),
                        icon: Icon(
                          _addTarget == null
                              ? Icons.chevron_right_rounded
                              : Icons.add_rounded,
                        ),
                        onPressed: disabled ? null : () => _choose(playlist),
                      ),
                    ],
                  ),
                  onPressed: disabled ? null : () => _choose(playlist),
                ),
            ],
            if (!_loading && selected != null) ...[
              if (_entries.isEmpty) Text(tr('本页没有曲目')),
              for (final item in _entries)
                MusicTrackRow(
                  leading: IconButton(
                    tooltip: tr('播放'),
                    padding: EdgeInsets.zero,
                    icon: LocalTrackArtwork(
                      library: widget.library,
                      entry: item.track,
                      enabled:
                          item.sourceAvailability ==
                          LocalSourceAvailability.available,
                    ),
                    onPressed:
                        disabled ||
                            !item.track.asset.available ||
                            item.sourceAvailability !=
                                LocalSourceAvailability.available
                        ? null
                        : () => _playEntry(item),
                  ),
                  title: item.track.metadata?.title ?? tr('未读取标题'),
                  maxTitleLines: 2,
                  onTap:
                      disabled ||
                          !item.track.asset.available ||
                          item.sourceAvailability !=
                              LocalSourceAvailability.available
                      ? null
                      : () => _playEntry(item),
                  subtitle: Text(
                    !item.track.asset.available
                        ? tr('文件缺失')
                        : item.sourceAvailability !=
                              LocalSourceAvailability.available
                        ? tr('来源暂不可用')
                        : item.track.metadata?.artists.join(' / ') ??
                              tr('标签尚未解析'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  trailing: BakaMenu<String>(
                    tooltip: tr('歌曲选项'),
                    enabled: !disabled,
                    items: [
                      BakaMenuItem(
                        'up',
                        tr('上移'),
                        icon: Icons.arrow_upward_rounded,
                      ),
                      BakaMenuItem(
                        'down',
                        tr('下移'),
                        icon: Icons.arrow_downward_rounded,
                      ),
                      BakaMenuItem(
                        'remove',
                        tr('移出歌单'),
                        icon: Icons.playlist_remove_rounded,
                      ),
                    ],
                    onSelected: (action) => _run(() async {
                      if (action == 'remove') {
                        await widget.library.setPlaylistTrack(
                          selected.id,
                          trackId: item.track.asset.trackId,
                          assetId: item.track.asset.id,
                          present: false,
                        );
                      } else {
                        await widget.library.movePlaylistTrack(
                          selected.id,
                          trackId: item.track.asset.trackId,
                          assetId: item.track.asset.id,
                          expectedPosition: item.position,
                          up: action == 'up',
                        );
                      }
                      if (mounted) await _load();
                    }),
                  ),
                ),
            ],
            Wrap(
              spacing: 8,
              children: [
                if (_previous.isNotEmpty)
                  MiuixTextButton(
                    tr('上一页'),
                    minHeight: 48,
                    onPressed: disabled
                        ? null
                        : () {
                            _cursor = _previous.removeLast();
                            _load();
                          },
                  ),
                if (hasNext)
                  MiuixTextButton(
                    tr('下一页'),
                    minHeight: 48,
                    onPressed: disabled
                        ? null
                        : () {
                            _previous.add(_cursor);
                            _cursor = selected == null
                                ? _playlists.last.id
                                : _entries.last.position;
                            _load();
                          },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
