import 'library_icon_badge.dart';
import 'library_playlist_management.dart';
import 'library_overview_sections.dart';
import 'library_playlist_editor.dart';
import 'library_playlist_card.dart';
import '../queue/queue_insertion_feedback.dart';

import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/widgets/baka_card.dart';
// BakaMusic - 音乐库（M5）：我喜欢 / 自建歌单 / 播放历史。

import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../local_music/android_local_music_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../rust/bridge.dart';
import '../../rust/collection_order.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../ui/adaptive/adaptive_detail_workspace.dart';
import '../../widgets/track_artwork.dart';
import '../../player/collection_cover.dart';
import '../../player/artwork_network.dart';
import '../../widgets/music_video_badge.dart';
import '../mv/mv_player_page.dart';
import '../collections/collection_page.dart';
import '../../services/plugin_discovery.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../services/library_service.dart';
import '../../services/collection_sort_preferences.dart';
import '../../services/player_service.dart';
import 'music_input_page.dart';

enum _LibraryView { overview, favorites, history, playlist }

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.padding,
    required this.tabNotifier,
    required this.snackbarHost,
  });

  final EdgeInsets padding;

  /// 壳层的 Tab 下标通知器：切到本页时刷新（IndexedStack 常驻缓存，
  /// initState 只跑一次，不能依赖它取新数据）。
  final ValueNotifier<int> tabNotifier;
  final MiuixSnackbarHostState snackbarHost;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _playlistTitleController = TextEditingController();
  final _overviewScroll = ScrollController();
  final _management = LibraryPlaylistManagementController();
  bool _showBatchDeleteDialog = false;
  List<String> _pendingBatchDeleteIds = const [];

  List<Track> _favorites = const [];
  Set<(String, Object?)> _favoriteKeys = {};
  List<Track> _history = const [];
  List<PlaylistSummary> _playlists = const [];
  List<Track> _playlistTracks = const [];
  ListeningStatsSummary _stats = ListeningStatsSummary.empty;

  _LibraryView _view = _LibraryView.overview;
  PlaylistSummary? _selectedPlaylist;
  PlaylistSummary? _editingPlaylist;
  PlaylistSummary? _pendingDeletePlaylist;

  bool _loading = true;
  bool _showPlaylistEditor = false;
  bool _showDeleteDialog = false;
  bool _showClearHistoryDialog = false;
  int _loadGeneration = 0;
  int _playlistOpenGeneration = 0;
  late final WorkspacePageRequests _requests;

  @override
  void initState() {
    super.initState();
    _requests = WorkspacePageRequests(
      bridge: RustBridge.instance,
      runtime: WorkspaceApplication.current?.runtime,
      onChanged: _workspaceChanged,
    );
    _management.addListener(_managementChanged);
    unawaited(_reload());
    widget.tabNotifier.addListener(_onTabChanged);
    PlayerService.instance.currentTrack.addListener(_onCurrentTrackChanged);
  }

  void _managementChanged() {
    if (mounted) {
      setState(() {
        if (!_management.active) _showBatchDeleteDialog = false;
      });
    }
  }

  void _workspaceChanged(bool active) {
    if (!active) _management.retire();
    _loadGeneration++;
    if (!mounted) return;
    setState(() {
      _loading = false;
    });
    if (active) unawaited(_reload());
  }

  void _onTabChanged() {
    if (widget.tabNotifier.value != 2) _management.retire();
    _playlistOpenGeneration++;
    if (widget.tabNotifier.value == 2) unawaited(_reload());
  }

  void _onCurrentTrackChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _loadGeneration++;
    _requests.dispose();
    widget.tabNotifier.removeListener(_onTabChanged);
    PlayerService.instance.currentTrack.removeListener(_onCurrentTrackChanged);
    _playlistTitleController.dispose();
    _overviewScroll.dispose();
    _management.removeListener(_managementChanged);
    _management.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final request = _requests.capture(needsPlugin: false);
    if (request == null) return;
    final generation = ++_loadGeneration;
    // Loading replaces the page only before the first read. An empty library
    // is a loaded result too: keep its controls, scroll and painted content
    // mounted while returning from a secondary page or refreshing the tab.

    try {
      final library = LibraryService.instance;
      final values = await Future.wait<Object>([
        library.favorites(),
        library.history(limit: 50),
        library.playlists(),
        library.listeningStatsSummary(),
        if (_view == _LibraryView.playlist && _selectedPlaylist != null)
          library.playlistTracks(_selectedPlaylist!.id)
        else
          Future<List<Track>>.value(const []),
      ]);
      if (!mounted || !request.current || generation != _loadGeneration) return;

      final playlists = values[2] as List<PlaylistSummary>;
      PlaylistSummary? selected = _selectedPlaylist;
      if (selected != null) {
        final selectedId = selected.id;
        selected = playlists.cast<PlaylistSummary?>().firstWhere(
          (playlist) => playlist?.id == selectedId,
          orElse: () => null,
        );
      }

      setState(() {
        _favorites = values[0] as List<Track>;
        _favoriteKeys = {for (final t in _favorites) (t.providerId, t.id)};
        _history = values[1] as List<Track>;
        _playlists = playlists;
        _management.reconcile(playlists.map((p) => p.id));
        _stats = values[3] as ListeningStatsSummary;
        _playlistTracks = values[4] as List<Track>;
        _selectedPlaylist = selected;
        if (_view == _LibraryView.playlist && selected == null) {
          _view = _LibraryView.overview;
          _playlistTracks = const [];
        }
        _loading = false;
      });
      final workspace = DetailWorkspaceScope.maybeOf(context);
      final selection = workspace?.selection;
      if (selection case ('playlist', final String id)) {
        final match = playlists
            .where((playlist) => playlist.id == id)
            .firstOrNull;
        if (match == null) {
          workspace!.close(selection);
        } else {
          workspace!.update(selection, (_) => _playlistDetail(match));
        }
      }
      unawaited(_warmCollectionCovers(generation, request));
    } catch (error) {
      debugPrint('[Library] reload failed: $error');
      if (!mounted || !request.current || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
      });
      widget.snackbarHost.showSnackbar(tr("音乐库刷新失败：{0}", [error]));
    }
  }

  Future<void> _warmCollectionCovers(
    int generation,
    WorkspacePageRequest request,
  ) async {
    // Bound speculative work and avoid flooding the CDN.
    final urls = <String?>{
      _favorites.firstOrNull?.artwork,
      _history.firstOrNull?.artwork,
      ..._playlists.take(10).map((playlist) => playlist.artwork),
    };
    for (final url in urls) {
      if (!mounted || !request.current || generation != _loadGeneration) return;
      if (url == null || url.isEmpty) continue;
      await warmCollectionCover(context, url);
    }
  }

  CollectionPage _playlistDetail(
    PlaylistSummary playlist, {
    List<Track>? initialTracks,
    String? initialArtwork,
  }) {
    var seed = initialTracks;
    return CollectionPage(
      initialArtwork: initialArtwork,
      entity: MusicEntity.local(
        ownerId: playlist.ownerId,
        kind: SearchKind.sheet,
        raw: {
          ...playlist.metadata,
          'id': playlist.id,
          'title': playlist.title,
          // Generated overview thumbnails are not an explicit playlist cover.
          // Let the detail resolve its artwork from the saved member order.
          'artwork': playlist.metadata['artwork'],
          'trackCount': playlist.trackCount,
          'worksNum': playlist.trackCount,
          'artist': playlist.metadata['artist'] ?? tr("我的歌单"),
        },
      ),
      localLoader: () async {
        final tracks = seed;
        seed = null;
        return tracks ??
            await LibraryService.instance.playlistTracks(playlist.id);
      },
      localRevision: LibraryService.instance.playlistsRevision,
      removeTrack: (track) async {
        await LibraryService.instance.removeFromPlaylist(playlist.id, track);
      },
      onTracksChanged: () async {
        if (mounted) await _reload();
      },
    );
  }

  Future<void> _openPlaylist(PlaylistSummary playlist) async {
    _management.cancel();
    final workspace = DetailWorkspaceScope.maybeOf(context);
    if (workspace?.selection == ('playlist', playlist.id)) return;
    final request = _requests.capture(needsPlugin: false);
    if (request == null) return;
    final generation = ++_playlistOpenGeneration;
    final origin = ModalRoute.of(context);
    final selection = workspace?.selection;
    bool current() =>
        mounted &&
        request.current &&
        generation == _playlistOpenGeneration &&
        origin?.isCurrent != false &&
        workspace?.selection == selection;
    late List<Track> tracks;
    String? artwork;
    try {
      tracks = await LibraryService.instance.playlistTracks(playlist.id);
      if (!current()) return;
      final preferences = await SharedPreferences.getInstance();
      await migrateCollectionSortPreference(
        preferences,
        local: true,
        ownerId: playlist.ownerId,
        kind: SearchKind.sheet,
        id: playlist.id,
      );
      if (!current()) return;
      final key = collectionSortKey(
        local: true,
        ownerId: playlist.ownerId,
        kind: SearchKind.sheet,
        id: playlist.id,
      );
      final saved = preferences.getStringList('$key.custom') ?? [];
      final ordered = saved.isEmpty
          ? tracks
          : (await NativeCollectionOrder.resolveAsync(saved, tracks)).tracks;
      artwork = MusicEntity.local(
        ownerId: playlist.ownerId,
        kind: SearchKind.sheet,
        raw: playlist.metadata,
      ).artwork?.trim();
      if (artwork == null) {
        for (final track in ordered) {
          if (track.artwork?.trim().isNotEmpty == true) {
            artwork = track.artwork!.trim();
            break;
          }
        }
      }
      if (!mounted || !current()) return;
      // Prepare the actual saved-order hero bytes, decode and palette before
      // pushing. Overview thumbnails may represent a different source order.
      if (artwork != null) await warmCollectionCover(context, artwork);
    } catch (_) {
      if (current()) {
        widget.snackbarHost.showSnackbar(tr('歌单打开失败，请重试'));
      }
      return;
    }
    if (!mounted || !current()) return;
    Widget page(BuildContext context) => _playlistDetail(
      playlist,
      initialTracks: tracks,
      initialArtwork: artwork,
    );
    if (workspace != null) {
      await workspace.open(('playlist', playlist.id), page);
    } else {
      await Navigator.of(context).push(AdaptivePageRoute<void>(builder: page));
    }
    if (mounted) await _reload();
  }

  Future<void> _openCollection(_LibraryView view) async {
    _management.cancel();
    _playlistOpenGeneration++;
    final favorite = view == _LibraryView.favorites;
    final workspace = DetailWorkspaceScope.maybeOf(context);
    if (workspace?.selection == ('library', view.name)) return;
    Widget page(BuildContext context) => CollectionPage(
      entity: MusicEntity.local(
        ownerId: 'baka',
        kind: SearchKind.sheet,
        raw: {
          'id': favorite ? 'favorite' : 'history',
          'title': favorite ? tr("我喜欢") : tr("最近播放"),
          'artist': tr("我的音乐库"),
          'artwork': (favorite ? _favorites : _history).firstOrNull?.artwork,
        },
      ),
      removeTrackLabel: favorite ? tr('取消喜欢') : tr('移除记录'),
      localLoader: favorite
          ? LibraryService.instance.favorites
          : () => LibraryService.instance.history(limit: 500),
      removeTrack: favorite
          ? LibraryService.instance.removeFavorite
          : LibraryService.instance.removeFromHistory,
    );
    if (workspace != null) {
      await workspace.open(('library', view.name), page);
    } else {
      await Navigator.of(context).push(AdaptivePageRoute<void>(builder: page));
    }
    if (mounted) await _reload();
  }

  void _backToOverview() {
    setState(() {
      _view = _LibraryView.overview;
      _selectedPlaylist = null;
      _playlistTracks = const [];
    });
  }

  List<Track> get _visibleTracks => switch (_view) {
    _LibraryView.favorites => _favorites,
    _LibraryView.history => _history,
    _LibraryView.playlist => _playlistTracks,
    _LibraryView.overview => const [],
  };

  String get _detailTitle => switch (_view) {
    _LibraryView.favorites => tr("我喜欢"),
    _LibraryView.history => tr("最近播放"),
    _LibraryView.playlist => _selectedPlaylist?.title ?? tr("歌单"),
    _LibraryView.overview => tr("音乐库"),
  };

  bool _sameTrack(Track a, Track b) =>
      a.providerId == b.providerId && a.id == b.id;

  bool _isFavorite(Track track) =>
      _favoriteKeys.contains((track.providerId, track.id));

  Future<void> _play(
    List<Track> tracks,
    int index, {
    bool playAll = false,
  }) async {
    try {
      if (playAll) {
        await PlayerService.instance.playQueue(tracks, startIndex: index);
      } else {
        await PlayerService.instance.playFromList(tracks, startIndex: index);
      }
      final error = PlayerService.instance.playbackError.value;
      if (error != null) {
        widget.snackbarHost.showSnackbar(tr("播放失败：{0}", [error]));
      }
      if (mounted) await _reload();
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("播放失败：{0}", [error]));
    }
  }

  Future<void> _playAll({bool shuffled = false}) async {
    if (_visibleTracks.isEmpty) return;
    final tracks = List<Track>.of(_visibleTracks);
    if (shuffled) tracks.shuffle();
    await _play(tracks, 0, playAll: true);
  }

  Future<void> _insertNext(Track track) async {
    try {
      final result = await PlayerService.instance.insertNext(track);
      widget.snackbarHost.showSnackbar(
        queueInsertionMessage(result, track.title),
      );
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("插播失败：{0}", [error]));
    }
  }

  Future<void> _toggleFavorite(Track track) async {
    try {
      final wasFavorite = _isFavorite(track);
      if (wasFavorite) {
        await LibraryService.instance.removeFavorite(track);
      } else {
        await LibraryService.instance.toggleFavorite(track);
      }
      await _reload();
      widget.snackbarHost.showSnackbar(
        wasFavorite ? tr("已取消收藏") : tr("已收藏：{0}", [track.title]),
      );
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("收藏操作失败：{0}", [error]));
    }
  }

  Future<void> _removeFromCurrentCollection(Track track) async {
    try {
      switch (_view) {
        case _LibraryView.favorites:
          await LibraryService.instance.removeFavorite(track);
        case _LibraryView.history:
          await LibraryService.instance.removeFromHistory(track);
        case _LibraryView.playlist:
          await LibraryService.instance.removeFromPlaylist(
            _selectedPlaylist!.id,
            track,
          );
        case _LibraryView.overview:
          return;
      }
      await _reload();
      widget.snackbarHost.showSnackbar(tr("已移除：{0}", [track.title]));
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("移除失败：{0}", [error]));
    }
  }

  void _openPlaylistEditor([PlaylistSummary? playlist]) {
    _editingPlaylist = playlist;
    _playlistTitleController.text = playlist?.title ?? '';
    _playlistTitleController.selection = TextSelection.collapsed(
      offset: _playlistTitleController.text.length,
    );
    setState(() => _showPlaylistEditor = true);
  }

  Future<void> _savePlaylist() async {
    final title = _playlistTitleController.text.trim();
    if (title.isEmpty) {
      widget.snackbarHost.showSnackbar(tr("请输入歌单名称"));
      return;
    }
    try {
      final editing = _editingPlaylist;
      if (editing == null) {
        await LibraryService.instance.createPlaylist(title);
      } else {
        await LibraryService.instance.renamePlaylist(editing.id, title);
      }
      if (!mounted) return;
      setState(() => _showPlaylistEditor = false);
      await _reload();
      widget.snackbarHost.showSnackbar(
        editing == null ? tr("歌单已创建") : tr("歌单已重命名"),
      );
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("保存歌单失败：{0}", [error]));
    }
  }

  void _askDeletePlaylist(PlaylistSummary playlist) {
    _pendingDeletePlaylist = playlist;
    setState(() => _showDeleteDialog = true);
  }

  Future<void> _deletePlaylist() async {
    final playlist = _pendingDeletePlaylist;
    if (playlist == null) return;
    try {
      await LibraryService.instance.deletePlaylist(playlist.id);
      if (!mounted) return;
      if (_selectedPlaylist?.id == playlist.id) _backToOverview();
      setState(() => _showDeleteDialog = false);
      await _reload();
      widget.snackbarHost.showSnackbar(tr("已删除歌单：{0}", [playlist.title]));
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("删除歌单失败：{0}", [error]));
    }
  }

  Future<void> _clearHistory() async {
    try {
      await LibraryService.instance.clearHistory();
      if (!mounted) return;
      setState(() => _showClearHistoryDialog = false);
      await _reload();
      widget.snackbarHost.showSnackbar(tr("播放历史已清空"));
    } catch (error) {
      widget.snackbarHost.showSnackbar(tr("清空失败：{0}", [error]));
    }
  }

  Future<void> _syncPlaylist(PlaylistSummary playlist) async {
    final request = _requests.capture(needsPlugin: false);
    if (request == null) return;
    final library = LibraryService.instance;
    if (library.isSyncingPlaylist(playlist.id)) return;
    final future = library.syncImportedPlaylist(playlist.id);
    setState(() {});
    try {
      final result = await future;
      if (!mounted || !request.current) return;
      await _reload();
      if (!mounted || !request.current) return;
      widget.snackbarHost.showSnackbar(
        tr("歌单同步完成：新增 {0} 首，移除 {1} 首", [result['added'], result['removed']]),
      );
    } catch (error) {
      if (mounted && request.current) {
        widget.snackbarHost.showSnackbar(tr("歌单同步失败：{0}", [error]));
      }
    } finally {
      if (mounted && request.current) setState(() {});
    }
  }

  Future<void> _playlistContextMenu(
    PlaylistSummary playlist,
    Offset position,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = overlay.globalToLocal(position);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(local.dx, local.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        if (playlist.canSync)
          PopupMenuItem(
            value: 'sync',
            enabled: !LibraryService.instance.isSyncingPlaylist(playlist.id),
            child: Text(tr("同步歌单")),
          ),
        PopupMenuItem(value: 'rename', child: Text(tr("重命名"))),
        PopupMenuItem(value: 'delete', child: Text(tr("删除"))),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'sync':
        await _syncPlaylist(playlist);
      case 'rename':
        _openPlaylistEditor(playlist);
      case 'delete':
        _askDeletePlaylist(playlist);
    }
  }

  Widget _playlistCard(BuildContext context, PlaylistSummary playlist) {
    final selected =
        DetailWorkspaceScope.maybeOf(context)?.selection ==
        ('playlist', playlist.id);
    final selecting = _management.selecting;
    final sorting = _management.sorting;
    final checked = _management.selectedIds.contains(playlist.id);
    final artwork = playlist.artwork == null
        ? const LibraryIconBadge(icon: Icons.queue_music_rounded, size: 48)
        : TrackArtwork(url: playlist.artwork, size: 48, radius: 8);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        key: ValueKey(('library-playlist', playlist.id)),
        selected: selecting ? checked : selected,
        child: GestureDetector(
          onSecondaryTapUp: _management.active
              ? null
              : (event) => _playlistContextMenu(playlist, event.globalPosition),
          onLongPress: sorting || _management.busy
              ? null
              : () {
                  if (selecting) {
                    _management.toggle(playlist.id);
                  } else {
                    _management.beginSelection(playlist.id);
                  }
                },
          child: LibraryPlaylistCard(
            title: playlist.title,
            trackCount: playlist.trackCount,
            selected: selecting ? checked : selected,
            artwork: selecting
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LibraryPlaylistSelectionControl(
                        controller: _management,
                        id: playlist.id,
                      ),
                      artwork,
                    ],
                  )
                : artwork,
            endActions: [
              if (sorting)
                LibraryPlaylistSortActions(
                  controller: _management,
                  id: playlist.id,
                  index: _management.draftIds.indexOf(playlist.id),
                )
              else if (!selecting)
                MiuixOverlayIconDropdownMenu.entries(
                  entries: [
                    MiuixDropdownEntry(
                      items: [
                        if (playlist.canSync)
                          MiuixDropdownItem(
                            text:
                                LibraryService.instance.isSyncingPlaylist(
                                  playlist.id,
                                )
                                ? tr("正在同步…")
                                : tr("同步歌单"),
                            enabled: !LibraryService.instance.isSyncingPlaylist(
                              playlist.id,
                            ),
                            icon: const Icon(Icons.sync_rounded),
                            onClick: () => _syncPlaylist(playlist),
                          ),
                        MiuixDropdownItem(
                          text: tr("重命名"),
                          icon: const Icon(Icons.edit_outlined),
                          onClick: () => _openPlaylistEditor(playlist),
                        ),
                        MiuixDropdownItem(
                          text: tr("删除"),
                          icon: const Icon(Icons.delete_outline),
                          onClick: () => _askDeletePlaylist(playlist),
                        ),
                      ],
                    ),
                  ],
                  child: const Icon(Icons.more_vert),
                ),
            ],
            onOpen: _management.busy || sorting
                ? null
                : selecting
                ? () => _management.toggle(playlist.id)
                : () => _openPlaylist(playlist),
          ),
        ),
      ),
    );
  }

  Widget _overview(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final ids = _playlists.map((p) => p.id).toList();
    final byId = {for (final playlist in _playlists) playlist.id: playlist};
    final displayed = _management.sorting
        ? [for (final id in _management.draftIds) byId[id]!]
        : _playlists;
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Platform.isAndroid || Platform.isIOS) ...[
          const SizedBox(height: 16),
          BakaCard(
            child: MiuixBasicComponent(
              title: tr('本地音频'),
              summary: tr('选择音乐目录，扫描并播放本地音频'),
              startAction: const Icon(Icons.folder_open),
              onClick: () => Navigator.of(context).push(
                AdaptivePageRoute<void>(
                  builder: (_) => const AndroidLocalMusicPage(),
                ),
              ),
            ),
          ),
        ],
        ...LibraryOverviewSections(
          onCreatePlaylist: () => _openPlaylistEditor(),
          favoriteCount: _favorites.length,
          historyCount: _history.length,
          stats: _stats,
          favoritesSelected:
              DetailWorkspaceScope.maybeOf(context)?.selection ==
              ('library', 'favorites'),
          historySelected:
              DetailWorkspaceScope.maybeOf(context)?.selection ==
              ('library', 'history'),
          onFavorites: () => _openCollection(_LibraryView.favorites),
          onHistory: () => _openCollection(_LibraryView.history),
          playlistHeading: _management.active
              ? LibraryPlaylistManagementHeading(
                  controller: _management,
                  ids: ids,
                  onDelete: _askDeleteSelectedPlaylists,
                  onSaveOrder: _savePlaylistOrder,
                )
              : null,
          playlistActions: [
            for (final importing in [true, false]) ...[
              Tooltip(
                message: importing ? tr("导入歌单") : tr("通过 ID 播放"),
                child: MiuixIconButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      AdaptivePageRoute<void>(
                        builder: (_) =>
                            MusicInputPage(importPlaylist: importing),
                      ),
                    );
                    if (mounted) await _reload();
                  },
                  child: Icon(
                    importing ? Icons.playlist_add : Icons.pin_outlined,
                    color: theme.colors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            MiuixIconButton(
              onPressed: _openPlaylistEditor,
              child: Icon(Icons.add_rounded, color: theme.colors.primary),
            ),
            LibraryPlaylistManagementMenu(controller: _management, ids: ids),
          ],
          playlistCount: _playlists.length,
          playlists: const [],
        ).buildItems(context),
      ],
    );
    return CustomScrollView(
      key: const PageStorageKey('library-overview'),
      controller: _overviewScroll,
      slivers: [
        SliverPadding(
          padding: widget.padding.copyWith(
            left: 16,
            right: 16,
            bottom: widget.padding.bottom + 24,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(child: header),
              if (_management.sorting)
                SliverReorderableList(
                  itemCount: displayed.length,
                  onReorderItem: _management.reorderItem,
                  itemBuilder: (context, i) => KeyedSubtree(
                    key: ValueKey(displayed[i].id),
                    child: _playlistCard(context, displayed[i]),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: _playlists.length,
                  itemBuilder: (context, i) =>
                      _playlistCard(context, _playlists[i]),
                ),
            ],
          ),
        ),
      ],
    );
  }

  bool _managementActionCurrent(
    WorkspacePageRequest request,
    ModalRoute<dynamic>? route,
  ) =>
      mounted &&
      request.current &&
      widget.tabNotifier.value == 2 &&
      _management.active &&
      route?.isCurrent != false &&
      TickerMode.valuesOf(context).enabled;

  void _askDeleteSelectedPlaylists() {
    if (_management.busy || _management.selectedIds.isEmpty) return;
    setState(() {
      _pendingBatchDeleteIds = _management.selectedIds.toList();
      _showBatchDeleteDialog = true;
    });
  }

  Future<void> _savePlaylistOrder() async {
    if (_management.busy) return;
    final request = _requests.capture(needsPlugin: false);
    final route = ModalRoute.of(context);
    if (request == null || !_managementActionCurrent(request, route)) return;
    final ids = _management.draftIds;
    _management.busy = true;
    try {
      await LibraryService.instance.savePlaylistOrder(ids);
      if (!_managementActionCurrent(request, route)) return;
      await _reload();
      if (!_managementActionCurrent(request, route)) return;
      _management.busy = false;
      _management.cancel();
      widget.snackbarHost.showSnackbar(tr('歌单顺序已保存'));
    } catch (_) {
      if (_managementActionCurrent(request, route)) {
        await _reload();
        if (_managementActionCurrent(request, route)) {
          widget.snackbarHost.showSnackbar(tr('保存失败，已保留调整，请重试'));
        }
      }
    } finally {
      if (mounted) _management.busy = false;
    }
  }

  Future<void> _deleteSelectedPlaylists() async {
    if (_management.busy || _pendingBatchDeleteIds.isEmpty) return;
    final request = _requests.capture(needsPlugin: false);
    final route = ModalRoute.of(context);
    if (request == null || !_managementActionCurrent(request, route)) return;
    final ids = List<String>.of(_pendingBatchDeleteIds);
    _management.busy = true;
    try {
      await LibraryService.instance.deletePlaylists(ids);
      if (!_managementActionCurrent(request, route)) return;
      setState(() => _showBatchDeleteDialog = false);
      await _reload();
      if (!_managementActionCurrent(request, route)) return;
      _management.busy = false;
      _management.cancel();
      widget.snackbarHost.showSnackbar(tr('已删除 {0} 个歌单', [ids.length]));
    } catch (_) {
      if (_managementActionCurrent(request, route)) {
        widget.snackbarHost.showSnackbar(tr('删除失败，请重试'));
      }
    } finally {
      if (mounted) _management.busy = false;
    }
  }

  Widget _artwork(BuildContext context, Track track, {required bool active}) {
    final theme = MiuixTheme.of(context);
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: active
            ? Border.all(color: theme.colors.primary, width: 2)
            : null,
      ),
      padding: active ? const EdgeInsets.all(2) : EdgeInsets.zero,
      child: TrackArtwork(
        url: artworkUrlForTrack(track),
        size: active ? 44 : 48,
        radius: active ? 9 : 13,
        placeholderIcon: active
            ? Icons.graphic_eq_rounded
            : Icons.music_note_rounded,
      ),
    );
  }

  Widget _trackRow(BuildContext context, Track track, int index) {
    final current = PlayerService.instance.currentTrack.value;
    final active = current != null && _sameTrack(current, track);
    final summary = [
      track.artists.join(' / '),
      if (track.album?.isNotEmpty == true) track.album!,
      track.providerId,
    ].where((part) => part.isNotEmpty).join(' · ');

    return MiuixBasicComponent(
      title: track.title,
      summary: summary,
      startAction: _artwork(context, track, active: active),
      endActions: [
        MusicVideoBadge(track: track),
        MiuixOverlayIconDropdownMenu.entries(
          entries: [
            MiuixDropdownEntry(
              items: [
                MiuixDropdownItem(
                  text: tr("插播"),
                  icon: const Icon(Icons.queue_play_next_rounded),
                  onClick: () => _insertNext(track),
                ),
                if (RustBridge.isReady &&
                    RustBridge.instance.canPlayMusicVideo(track))
                  MiuixDropdownItem(
                    text: tr("播放 MV"),
                    icon: const Icon(Icons.music_video_rounded),
                    onClick: () =>
                        Navigator.of(context, rootNavigator: true).push<void>(
                          AdaptivePageRoute(
                            builder: (_) => MvPlayerPage(track: track),
                          ),
                        ),
                  ),
                MiuixDropdownItem(
                  text: _isFavorite(track) ? tr("取消收藏") : tr("收藏"),
                  icon: Icon(
                    _isFavorite(track)
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                  ),
                  onClick: () => _toggleFavorite(track),
                ),
                MiuixDropdownItem(
                  text: _view == _LibraryView.history
                      ? tr("从历史移除")
                      : tr("从列表移除"),
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                  onClick: () => _removeFromCurrentCollection(track),
                ),
              ],
            ),
          ],
          child: const Icon(Icons.more_vert),
        ),
      ],
      onClick: () => _play(_visibleTracks, index),
    );
  }

  Widget _detail(BuildContext context) => CollectionView(
    title: _detailTitle,
    subtitle: tr("我的音乐库"),
    artwork: _visibleTracks.firstOrNull?.artwork,
    count: _visibleTracks.length,
    loadedCount: _visibleTracks.length,
    itemCount: _visibleTracks.length,
    tracks: _visibleTracks,
    currentTrack: PlayerService.instance.currentTrack,
    onBack: _backToOverview,
    onRefresh: () => unawaited(_reload()),
    onPlay: _visibleTracks.isEmpty ? null : _playAll,
    itemBuilder: (context, index) =>
        _trackRow(context, _visibleTracks[index], index),
  );

  Widget _dialogs(BuildContext context) {
    return Stack(
      children: [
        AdaptiveOverlayDialog(
          show: _showBatchDeleteDialog,
          title: tr('删除所选歌单'),
          summary: tr('将删除 {0} 个歌单及其歌曲列表，不删除音乐文件，不影响喜欢、播放队列或远程歌单。', [
            _pendingBatchDeleteIds.length,
          ]),
          onDismissRequest: () {
            if (!_management.busy) {
              setState(() => _showBatchDeleteDialog = false);
            }
          },
          content: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              MiuixTextButton(
                tr('取消'),
                onPressed: _management.busy
                    ? null
                    : () => setState(() => _showBatchDeleteDialog = false),
              ),
              MiuixButton(
                onPressed: _management.busy ? null : _deleteSelectedPlaylists,
                child: Text(tr('删除')),
              ),
            ],
          ),
        ),
        LibraryPlaylistEditor(
          show: _showPlaylistEditor,
          title: _editingPlaylist == null ? tr('新建歌单') : tr('重命名歌单'),
          controller: _playlistTitleController,
          onDismiss: () => setState(() => _showPlaylistEditor = false),
          onSave: _savePlaylist,
        ),
        AdaptiveOverlayDialog(
          show: _showDeleteDialog,
          title: tr("删除歌单"),
          summary: _pendingDeletePlaylist == null
              ? null
              : tr("“{0}”及其本地列表将被删除，歌曲文件不会受影响。", [
                  _pendingDeletePlaylist!.title,
                ]),
          onDismissRequest: () => setState(() => _showDeleteDialog = false),
          content: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              MiuixTextButton(
                tr("取消"),
                onPressed: () => setState(() => _showDeleteDialog = false),
              ),
              MiuixButton(onPressed: _deletePlaylist, child: Text(tr("删除"))),
            ],
          ),
        ),
        AdaptiveOverlayDialog(
          show: _showClearHistoryDialog,
          title: tr("清空播放历史"),
          summary: tr("将移除全部本地播放记录。"),
          onDismissRequest: () =>
              setState(() => _showClearHistoryDialog = false),
          content: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              MiuixTextButton(
                tr("取消"),
                onPressed: () =>
                    setState(() => _showClearHistoryDialog = false),
              ),
              MiuixButton(onPressed: _clearHistory, child: Text(tr("清空"))),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final content = _loading
        ? Padding(
            padding: widget.padding,
            child: const Center(child: MiuixCircularProgressIndicator()),
          )
        : _view == _LibraryView.overview
        ? _overview(context)
        : _detail(context);

    // Stack 默认按「最大非定位子节点」定尺寸；这里唯一的非定位子节点若被
    // 挪进 Positioned.fill，整个 Stack 会在 IndexedStack 的宽松约束下收缩
    // 成 0×0（页面表现为全白）。content 必须保持非定位，StackFit.expand
    // 让它撑满；对话框层继续用定位覆盖。
    return LibraryPlaylistManagementBackBoundary(
      controller: _management,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            Positioned.fill(child: _dialogs(context)),
          ],
        ),
      ),
    );
  }
}
