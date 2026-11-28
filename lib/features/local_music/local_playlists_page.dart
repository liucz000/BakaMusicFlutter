import '../../widgets/alphabetic_rail.dart';
import '../../rust/collection_order.dart';
import '../../widgets/track_actions.dart';
import 'local_collection_artwork.dart';
import 'local_collection_navigation.dart';
import 'local_playlist_track_picker.dart';
import '../../services/local_artwork_cache.dart';
import '../../player/collection_cover.dart';
import '../../services/plugin_discovery.dart';
import '../library/library_overview_sections.dart';
import '../../services/library_service.dart';

import 'dart:async';

import '../../widgets/music_search_decoration.dart';
import '../collections/collection_page.dart';
import '../collections/collection_track_filter.dart';
import '../library/library_playlist_editor.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_detail_workspace.dart';

import 'package:scroll_to_index/scroll_to_index.dart';

import '../library/library_playlist_card.dart';
import 'local_track_artwork.dart';
import '../../widgets/baka_menu.dart';
import '../../widgets/music_track_tile.dart';
import '../../widgets/track_artwork.dart';
import '../../ui/shell/workspace_page_scaffold.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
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
    this.initialPlaylist,
    this.initialAction,
    this.initialArtwork,
  }) : assert(addEntry == null || addTarget == null);
  final bool root;
  final LocalPlaylist? initialPlaylist;
  final String? initialArtwork;
  final String? initialAction;
  final LocalLibraryService library;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  final LocalMetadataEntry? addEntry;

  /// Stable identities from the shared player; Rust validates the pair.
  final ({String trackId, String assetId})? addTarget;

  @override
  State<LocalPlaylistsPage> createState() => _LocalPlaylistsPageState();
}

class _LocalPlaylistsPageState extends State<LocalPlaylistsPage> {
  final _name = TextEditingController();
  final _scroll = AutoScrollController(suggestedRowHeight: 80);
  final _editor = ExpansibleController();
  bool _alphabetic = false;
  Map<String, int> _alphaSections = {};
  int _alphaGeneration = 0;
  List<LocalPlaylist> _playlists = const [];
  List<LocalPlaylistEntry> _entries = const [];
  int _memberDataRevision = 0;
  late final _memberTrackView = CollectionTrackView<LocalPlaylistEntry>(
    materialize: (entry) => _playbackTrack(entry.track),
  );
  LocalPlaylist? _selected;
  bool _loading = true, _busy = false, _failed = false;
  int _request = 0;
  bool _tooLarge = false;
  bool _refreshPending = false;
  bool _nameRequired = false;
  bool _showNameEditor = false, _detailSearch = false;
  final _detailFilter = TextEditingController();
  String? _detailArtwork;
  bool _playbackBusy = false;
  bool _opening = false;
  List<Track> _history = const [];
  ListeningStatsSummary _stats = ListeningStatsSummary.empty;
  bool _historyFailed = false, _statsFailed = false;
  int _historyRequest = 0, _statsRequest = 0;

  int? _favoriteCount;
  bool _favoritesFailed = false;
  int _favoriteCountRequest = 0;

  Future<void> _loadFavoriteCount() async {
    if (!widget.root) return;
    final request = ++_favoriteCountRequest;
    final library = widget.library;
    try {
      final count = await library.favoriteCount();
      if (mounted &&
          widget.root &&
          request == _favoriteCountRequest &&
          identical(library, widget.library)) {
        setState(() {
          _favoriteCount = count;
          _favoritesFailed = false;
        });
      }
    } catch (_) {
      if (mounted &&
          widget.root &&
          request == _favoriteCountRequest &&
          identical(library, widget.library)) {
        setState(() => _favoritesFailed = true);
      }
    }
  }

  void _favoritesChanged() => unawaited(_loadFavoriteCount());

  Future<void> _loadHistory() async {
    if (!widget.root) {
      return;
    }
    final request = ++_historyRequest;
    try {
      final library = await LibraryService.open();
      final history = await library.history(localOnly: true);
      if (mounted && request == _historyRequest) {
        setState(() {
          _history = history;
          _historyFailed = false;
        });
      }
    } catch (_) {
      if (mounted && request == _historyRequest) {
        setState(() => _historyFailed = true);
      }
    }
  }

  Future<void> _loadListeningStats() async {
    if (!widget.root) {
      return;
    }
    final request = ++_statsRequest;
    try {
      final library = await LibraryService.open();
      final stats = await library.listeningStatsSummary(localOnly: true);
      if (mounted && request == _statsRequest) {
        setState(() {
          _stats = stats;
          _statsFailed = false;
        });
      }
    } catch (_) {
      if (mounted && request == _statsRequest) {
        setState(() => _statsFailed = true);
      }
    }
  }

  Future<void> _loadInitialListening() async {
    // Keep the first two reads on the same serialized SQLite queue. Later
    // history and duration notifications are independent and can refresh
    // their own section without making either query wait on the other.
    await _loadHistory();
    await _loadListeningStats();
  }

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
    _selected = widget.initialPlaylist;
    _detailArtwork = widget.initialArtwork;
    _name.text = _selected?.title ?? '';
    if (widget.root) {
      LibraryService.historyRevision.addListener(_historyChanged);
      LibraryService.listeningRevision.addListener(_listeningChanged);
      LocalLibraryService.favoritesRevision.addListener(_favoritesChanged);
    }
    unawaited(_loadInitialListening());
    unawaited(_loadFavoriteCount());
    _load(reset: true).then((_) {
      if (!mounted || widget.initialPlaylist == null) return;
      if (widget.initialAction == 'rename') {
        setState(() => _showNameEditor = true);
      }
      if (widget.initialAction == 'delete') _delete();
    });
  }

  @override
  void didUpdateWidget(LocalPlaylistsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.root != widget.root) {
      LibraryService.historyRevision.removeListener(_historyChanged);
      LibraryService.listeningRevision.removeListener(_listeningChanged);
      LocalLibraryService.favoritesRevision.removeListener(_favoritesChanged);
      if (widget.root) {
        LibraryService.historyRevision.addListener(_historyChanged);
        LibraryService.listeningRevision.addListener(_listeningChanged);
        LocalLibraryService.favoritesRevision.addListener(_favoritesChanged);
        unawaited(_loadInitialListening());
      } else {
        _historyRequest++;
        _statsRequest++;
      }
    }
    if (oldWidget.root != widget.root || oldWidget.library != widget.library) {
      _favoriteCountRequest++;
      _favoriteCount = null;
      _favoritesFailed = false;
      unawaited(_loadFavoriteCount());
    }
  }

  void _historyChanged() => unawaited(_loadHistory());

  void _listeningChanged() => unawaited(_loadListeningStats());

  @override
  void dispose() {
    LibraryService.historyRevision.removeListener(_historyChanged);
    LibraryService.listeningRevision.removeListener(_listeningChanged);
    LocalLibraryService.favoritesRevision.removeListener(_favoritesChanged);
    _favoriteCountRequest++;
    LocalLibraryService.playlistsRevision.removeListener(_playlistsChanged);
    _request++;
    _historyRequest++;
    _statsRequest++;
    _name.dispose();
    _scroll.dispose();
    _editor.dispose();
    _detailFilter.dispose();
    super.dispose();
  }

  void _playlistsChanged() {
    if (_busy || _playbackBusy) {
      _refreshPending = true;
      return;
    }
    _load(preserveScroll: true);
  }

  Future<void> _orderAlphabetically() async {
    final generation = ++_alphaGeneration;
    if (!_alphabetic) {
      _alphaSections = {};
      return;
    }
    final selected = _selected;
    final memberView = selected == null ? null : _memberTrackSnapshot();
    final members = memberView?.visibleEntries ?? const <LocalPlaylistEntry>[];
    final playlists = List<LocalPlaylist>.of(_playlists);
    try {
      final result = await NativeCollectionOrder.alphabetic(
        selected == null
            ? playlists.map((e) => e.title).toList()
            : memberView!.visibleTracks.map((track) => track.title).toList(),
      );
      if (!mounted || generation != _alphaGeneration) return;
      setState(() {
        _alphaSections = result.sections;
        if (selected == null) {
          _playlists = [for (final i in result.indices) playlists[i]];
        } else {
          final order = [for (final i in result.indices) members[i]];
          final visible = members.toSet();
          _entries = [...order, ..._entries.where((e) => !visible.contains(e))];
        }
      });
    } catch (_) {
      if (mounted && generation == _alphaGeneration) {
        setState(() => _failed = true);
      }
    }
  }

  void _enableAlphabetic() {
    setState(() => _alphabetic = true);
    _orderAlphabetically();
  }

  Future<void> _load({bool reset = false, bool preserveScroll = false}) async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
      _tooLarge = false;
    });
    try {
      final selected = _selected;
      if (selected == null) {
        final items = <LocalPlaylist>[];
        String? cursor;
        while (true) {
          final page = await widget.library.playlists(afterId: cursor);
          if (!mounted || request != _request) return;
          items.addAll(page);
          if (page.length < 50 || page.last.id == cursor) break;
          if (items.length > 50000) {
            throw StateError('Playlist index too large');
          }
          cursor = page.last.id;
        }
        if (!mounted || request != _request) return;
        setState(() => _playlists = items);
      } else {
        final summary = await widget.library.playlist(selected.id);
        final items = <LocalPlaylistEntry>[];
        var position = '0';
        while (true) {
          final page = await widget.library.playlistPage(
            selected.id,
            afterPosition: position,
          );
          if (!mounted || request != _request) return;
          items.addAll(page);
          if (page.length < 50 || page.last.position == position) break;
          if (items.length > 50000) {
            throw StateError('Playlist index too large');
          }
          position = page.last.position;
        }
        if (!mounted || request != _request) return;
        setState(() {
          _selected = summary;
          _entries = items;
          _memberDataRevision++;
        });
        final coverEntry = items.firstOrNull;
        if (coverEntry != null && coverEntry.track.asset.available) {
          unawaited(() async {
            try {
              final artwork = await LocalArtworkCache.resolve(
                widget.library,
                coverEntry.track.asset,
              );
              if (!mounted || request != _request) return;
              if (artwork != null) await warmCollectionCover(context, artwork);
              if (mounted && request == _request && _detailArtwork != artwork) {
                setState(() => _detailArtwork = artwork);
              }
            } catch (_) {
              /* A missing cover does not prevent browsing. */
            }
          }());
        } else {
          _detailArtwork = null;
        }
      }
      await _orderAlphabetically();
      if (!preserveScroll && _scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool playback = false,
  }) async {
    if (_busy || _loading || _playbackBusy) return;
    if (playback) {
      _playbackBusy = true;
      if (_failed || _tooLarge) {
        setState(() {
          _failed = false;
          _tooLarge = false;
        });
      }
    } else {
      setState(() {
        _busy = true;
        _failed = false;
        _tooLarge = false;
      });
    }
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
        if (playback) {
          _playbackBusy = false;
        } else {
          setState(() => _busy = false);
        }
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
      if (mounted) setState(() => _showNameEditor = false);
    });
  }

  Future<void> _openFavorites() async {
    if (_opening) return;
    _opening = true;
    final request = _request;
    try {
      await openLocalTrackCollection(
        context,
        library: widget.library,
        source: null,
        detailCount: _favoriteCount,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
        isCurrent: () => mounted && request == _request,
      );
    } finally {
      _opening = false;
    }
  }

  Future<void> _choose(LocalPlaylist playlist, {String? action}) async {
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
      if (_opening) return;
      _opening = true;
      final library = widget.library;
      final request = _request;
      final route = ModalRoute.of(context);
      if (action == 'addSongs') {
        try {
          final added = await Navigator.of(context).push<int>(
            AdaptivePageRoute<int>(
              builder: (_) => LocalPlaylistTrackPicker(
                library: library,
                playlist: playlist,
              ),
            ),
          );
          if (!mounted || route?.isCurrent == false || added == null) {
            return;
          }
          await _load(preserveScroll: true);
        } finally {
          _opening = false;
        }
        return;
      }
      final onPlay = widget.onPlay;
      final onPlayQueue = widget.onPlayQueue;
      try {
        final artwork = await prepareLocalCollectionArtwork(
          context,
          library,
          () async {
            final members = await library.playlistPage(playlist.id, limit: 1);
            return members.map((item) => item.track).toList(growable: false);
          },
        );
        if (!mounted ||
            request != _request ||
            route?.isCurrent == false ||
            !TickerMode.valuesOf(context).enabled) {
          return;
        }
        await Navigator.of(context).push<void>(
          AdaptivePageRoute<void>(
            builder: (_) => LocalPlaylistsPage(
              library: library,
              onPlay: onPlay,
              onPlayQueue: onPlayQueue,
              initialPlaylist: playlist,
              initialAction: action,
              initialArtwork: artwork,
            ),
          ),
        );
        if (mounted) await _load(preserveScroll: true);
      } finally {
        _opening = false;
      }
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
              providerId: Track.localProviderId,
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
  }, playback: true);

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
      if (widget.initialPlaylist != null) {
        Navigator.of(context).pop();
      } else {
        _selected = null;
        _name.clear();
        await _load(reset: true);
      }
    });
  }

  Future<void> _playEntry(LocalPlaylistEntry item) => _run(() async {
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    final request = _request;
    final entry = item.track;
    if (!await _checkPlaybackSource(entry, isCurrentIntent)) return;
    if (request != _request) return;
    final onPlayQueue = widget.onPlayQueue;
    if (onPlayQueue != null) {
      final snapshot = await widget.library.playlistPlayback(_selected!.id);
      if (!mounted || !isCurrentIntent() || request != _request) return;
      // The viewport already owns the complete playlist order and text filter.
      // Keep only members still present and playable in the native snapshot.
      final playable = {
        for (final track in snapshot.tracks) track.asset.id: track,
      };
      final memberView = _memberTrackSnapshot(playback: true);
      final tracks = [
        for (final member in memberView.visibleEntries)
          if (playable.containsKey(member.track.asset.id))
            _playbackTrack(playable[member.track.asset.id]!),
      ];
      final startIndex = tracks.indexWhere(
        (track) => track.raw['assetId'] == entry.asset.id,
      );
      if (startIndex < 0) throw StateError('local_queue_track_unavailable');
      for (final source
          in snapshot.tracks.map((track) => track.asset.sourceId).toSet()) {
        final current = await widget.library.source(source);
        if (!mounted || !isCurrentIntent() || request != _request) return;
        if (current.availability != LocalSourceAvailability.available) {
          throw StateError('local_playlist_source_unavailable');
        }
      }
      await onPlayQueue(tracks, startIndex: startIndex);
      return;
    }
    await widget.onPlay(
      Track(
        providerId: Track.localProviderId,
        id: entry.asset.trackId,
        title: entry.metadata?.title ?? tr('未读取标题'),
        artists: entry.metadata?.artists ?? const [],
        album: entry.metadata?.album,
        durationMs: entry.metadata?.durationMs,
        raw: {'assetId': entry.asset.id},
      ),
    );
  }, playback: true);

  Widget _card(Widget child, {VoidCallback? onPressed, Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 12),
    child: BakaCard(
      onPressed: onPressed,
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    ),
  );

  Track _playbackTrack(LocalMetadataEntry entry) => Track(
    providerId: Track.localProviderId,
    id: entry.asset.trackId,
    title: entry.metadata?.title ?? tr('未读取标题'),
    artists: entry.metadata?.artists ?? const [],
    album: entry.metadata?.album,
    durationMs: entry.metadata?.durationMs,
    raw: {'assetId': entry.asset.id, 'localQuality': entry.metadata?.quality},
  );

  CollectionTrackViewSnapshot<LocalPlaylistEntry> _memberTrackSnapshot({
    bool playback = false,
  }) => _memberTrackView.update(
    entries: _entries,
    revision: _memberDataRevision,
    locale: activeLanguage,
    query: playback
        ? _detailFilter.text.trim()
        : _detailFilter.text.trim().toLowerCase(),
  );

  Widget _collectionDetail(BuildContext context, LocalPlaylist selected) {
    final disabled = _loading || _busy;
    final embedded = DetailPaneScope.embeddedOf(context);
    final memberView = _memberTrackSnapshot();
    final entries = memberView.visibleEntries;
    final tracks = memberView.visibleTracks;
    return CollectionPageFrame(
      child: Stack(
        children: [
          CollectionView(
            controller: _scroll,
            title: selected.title,
            subtitle: tr('歌单'),
            artwork: _detailArtwork,
            alphabeticSections: _alphaSections,
            sort: _alphabetic ? 'title' : 'default',
            availableSorts: const ['default', 'title'],
            onSort: (value) {
              setState(() {
                _alphabetic = value == 'title';
                _alphaSections = {};
                ++_alphaGeneration;
              });
              _load(reset: true);
            },
            count: selected.trackCount,
            loadedCount: _entries.length,
            playCount: selected.trackCount,
            itemCount: entries.length,
            tracks: tracks,
            currentTrack: PlayerService.instance.currentTrack,
            closeButton: embedded,
            bottomClearance: embedded ? 16 : 80,
            showDownload: false,
            onBack: () => Navigator.of(context).pop(),
            onRefresh: () => _load(reset: true),
            onSearch: () => setState(() => _detailSearch = !_detailSearch),
            onPlay:
                disabled ||
                    selected.trackCount == 0 ||
                    widget.onPlayQueue == null
                ? null
                : _playAll,
            extraActions: [
              BakaMenuItem(
                'rename',
                tr('重命名'),
                icon: Icons.edit_outlined,
                enabled: !disabled,
              ),
              BakaMenuItem(
                'delete',
                tr('删除'),
                icon: Icons.delete_outline,
                enabled: !disabled,
              ),
            ],
            onExtraAction: (action) {
              if (action == 'delete') {
                _delete();
              } else {
                _name.text = selected.title;
                setState(() => _showNameEditor = true);
              }
            },
            filter: !_detailSearch
                ? null
                : Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: TextField(
                      controller: _detailFilter,
                      decoration: musicSearchDecoration(context, tr('在此列表中搜索')),
                      onChanged: (_) {
                        setState(() {});
                        _orderAlphabetically();
                      },
                    ),
                  ),
            sectionHeader: !_failed
                ? null
                : Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      tr(
                        _tooLarge
                            ? '歌单过大，无法整单播放。请拆分歌单后重试，当前队列保持不变。'
                            : '歌单操作失败，请重试。',
                      ),
                    ),
                  ),
            itemBuilder: (context, index) =>
                _playlistTrack(entries[index], selected, tracks[index]),
            footer: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  if (_loading || _busy) Text(tr('正在处理…')),
                  if (!_loading && entries.isEmpty) Text(tr('这里还没有歌曲')),
                ],
              ),
            ),
          ),
          LibraryPlaylistEditor(
            show: _showNameEditor,
            title: tr('重命名歌单'),
            controller: _name,
            fieldKey: const ValueKey('local-playlist-name'),
            busy: disabled,
            errorText: _nameRequired ? tr('请输入歌单名称') : null,
            onDismiss: () => setState(() => _showNameEditor = false),
            onSave: _saveName,
          ),
        ],
      ),
    );
  }

  Widget _playlistTrack(
    LocalPlaylistEntry item,
    LocalPlaylist selected,
    Track track,
  ) {
    final disabled = _loading || _busy;
    return MusicTrackTile(
      leading: IconButton(
        tooltip: tr('播放'),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 50, minHeight: 50),
        onPressed:
            disabled ||
                !item.track.asset.available ||
                item.sourceAvailability != LocalSourceAvailability.available
            ? null
            : () => _playEntry(item),
        icon: LocalTrackArtwork(
          library: widget.library,
          entry: item.track,
          enabled: item.sourceAvailability == LocalSourceAvailability.available,
        ),
      ),
      track: track,
      onTap:
          disabled ||
              !item.track.asset.available ||
              item.sourceAvailability != LocalSourceAvailability.available
          ? null
          : () => _playEntry(item),
      subtitle: Text(
        !item.track.asset.available
            ? tr('文件缺失')
            : item.sourceAvailability != LocalSourceAvailability.available
            ? tr('来源暂不可用')
            : [
                if (item.track.metadata?.artists.isNotEmpty ?? false)
                  item.track.metadata!.artists.join(' / '),
                if (item.track.metadata?.album?.isNotEmpty ?? false)
                  item.track.metadata!.album!,
              ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13),
      ),
      onMore: disabled
          ? null
          : () async {
              await showTrackActions(
                context,
                track,
                localLibrary: widget.library,
                extraItems: [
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
                onExtraAction: (action) => _run(() async {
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
              );
              if (mounted && !_failed) await _load();
            },
    );
  }

  Widget _libraryOverview(BuildContext context) {
    final disabled = _loading || _busy;
    return MiuixPopupScope(
      // Use the shell's full-window host. Standalone routes still own a host.
      establishRoot: MiuixPopupScope.maybeOf(context, root: true) == null,
      child: MiuixPopupHost(
        child: Stack(
          children: [
            WorkspacePageScaffold(
              title: tr('音乐库'),
              subtitle: tr('收藏热爱，随时重听'),
              content: (padding) => AdaptivePageBody(
                padding: padding,
                maxWidth: 960,
                builder: (context, insets) => AlphabeticRail(
                  sections: _alphaSections,
                  onEnable:
                      _alphabetic ||
                          (_selected == null
                              ? _playlists.isEmpty
                              : _entries.isEmpty)
                      ? null
                      : _enableAlphabetic,
                  onSelect: (i) => _scroll.scrollToIndex(
                    i,
                    preferPosition: AutoScrollPosition.begin,
                  ),
                  top: insets.top + 72,
                  bottom: insets.bottom + 24,
                  child: ListView(
                    controller: _scroll,
                    padding: insets.copyWith(
                      left: 16,
                      right: 16,
                      bottom: insets.bottom + 24,
                    ),
                    children: [
                      ...LibraryOverviewSections(
                        onCreatePlaylist: disabled
                            ? null
                            : () => setState(() => _showNameEditor = true),
                        favoriteCount: _favoriteCount,
                        historyCount: _history.length,
                        stats: _stats,
                        onFavorites: _openFavorites,
                        onHistory: () async {
                          if (_opening) return;
                          final artwork = _history.firstOrNull?.artwork;
                          final request = _request;
                          final route = ModalRoute.of(context);
                          _opening = true;
                          try {
                            if (artwork != null) {
                              await warmCollectionCover(context, artwork);
                            }
                            if (!context.mounted ||
                                request != _request ||
                                route?.isCurrent == false ||
                                !TickerMode.valuesOf(context).enabled) {
                              return;
                            }

                            await Navigator.of(context).push(
                              AdaptivePageRoute<void>(
                                builder: (_) => CollectionPage(
                                  entity: MusicEntity.local(
                                    kind: SearchKind.sheet,
                                    ownerId: Track.localProviderId,
                                    raw: {
                                      'id': 'local-history',
                                      'title': tr('最近播放'),
                                      'artwork': artwork,
                                    },
                                  ),
                                  localLoader: () async =>
                                      (await LibraryService.open()).history(
                                        localOnly: true,
                                      ),
                                  removeTrack: (track) async =>
                                      (await LibraryService.open())
                                          .removeFromHistory(track),
                                ),
                              ),
                            );
                            if (mounted) await _loadHistory();
                          } finally {
                            _opening = false;
                          }
                        },
                        playlistActions: [
                          IconButton(
                            tooltip: tr('刷新'),
                            onPressed: disabled
                                ? null
                                : () {
                                    _load(reset: true);
                                    _loadHistory();
                                    _loadListeningStats();
                                    _loadFavoriteCount();
                                  },
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                          IconButton(
                            tooltip: tr('创建歌单'),
                            onPressed: disabled
                                ? null
                                : () {
                                    setState(() => _showNameEditor = true);
                                  },
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                        playlists: [
                          for (final (index, playlist) in _playlists.indexed)
                            AutoScrollTag(
                              key: ValueKey(playlist.id),
                              controller: _scroll,
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: LibraryPlaylistCard(
                                  artwork: LocalCollectionArtwork(
                                    library: widget.library,
                                    identity: (
                                      playlist.id,
                                      playlist.trackCount,
                                      _request,
                                    ),
                                    loadFirst: () async =>
                                        (await widget.library.playlistPage(
                                          playlist.id,
                                          limit: 1,
                                        )).map((item) => item.track).toList(),
                                    label: playlist.title,
                                    icon: Icons.queue_music_rounded,
                                    size: 48,
                                  ),
                                  title: playlist.title,
                                  trackCount: playlist.trackCount,
                                  onOpen: disabled
                                      ? null
                                      : () => _choose(playlist),
                                  endActions: [
                                    BakaMenu<String>(
                                      tooltip: tr('歌单选项'),
                                      enabled: !disabled,
                                      items: [
                                        BakaMenuItem(
                                          'addSongs',
                                          tr('添加歌曲'),
                                          icon: Icons.playlist_add_rounded,
                                        ),
                                        BakaMenuItem(
                                          'rename',
                                          tr('重命名'),
                                          icon: Icons.edit_outlined,
                                        ),
                                        BakaMenuItem(
                                          'delete',
                                          tr('删除'),
                                          icon: Icons.delete_outline,
                                        ),
                                      ],
                                      onSelected: (action) =>
                                          _choose(playlist, action: action),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ).buildItems(context),
                      if (_loading || _busy) const LinearProgressIndicator(),
                      if (_failed ||
                          _historyFailed ||
                          _statsFailed ||
                          _favoritesFailed)
                        TextButton(
                          onPressed: () {
                            _load();
                            _loadHistory();
                            _loadListeningStats();
                            _loadFavoriteCount();
                          },
                          child: Text(tr('重试')),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            LibraryPlaylistEditor(
              show: _showNameEditor,
              title: tr('创建歌单'),
              controller: _name,
              fieldKey: const ValueKey('local-playlist-name'),
              busy: disabled,
              errorText: _nameRequired ? tr('请输入歌单名称') : null,
              onDismiss: () => setState(() => _showNameEditor = false),
              onSave: _saveName,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return widget.root
        ? _buildPage(context)
        : ThemeWallpaper(child: Builder(builder: _buildPage));
  }

  Widget _buildPage(BuildContext context) {
    final disabled = _loading || _busy;
    final selected = _selected;
    if (selected != null) return _collectionDetail(context, selected);
    if (widget.root && _addTarget == null) return _libraryOverview(context);
    return WorkspacePageScaffold(
      title: tr('歌单'),
      subtitle: tr('把喜欢的歌，留在一起'),
      secondary: !widget.root,
      topBar: widget.root
          ? null
          : WallpaperSmallTopAppBar(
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
        builder: (context, insets) => AlphabeticRail(
          sections: _alphaSections,
          onEnable:
              _alphabetic ||
                  (_selected == null ? _playlists.isEmpty : _entries.isEmpty)
              ? null
              : _enableAlphabetic,
          onSelect: (i) => _scroll.scrollToIndex(
            i,
            preferPosition: AutoScrollPosition.begin,
          ),
          top: insets.top + 72,
          bottom: insets.bottom + 24,
          child: ListView(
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
                          onClick: _openFavorites,
                        ),
                      ),
                    ],
                  ),
                ),
              if (_failed)
                Text(
                  tr(
                    _tooLarge
                        ? '歌单过大，无法整单播放。请拆分歌单后重试，当前队列保持不变。'
                        : '歌单操作失败，请重试。',
                  ),
                ),
              if (_loading || _busy) Text(tr('正在处理…')),
              _card(
                ExpansionTile(
                  key: const ValueKey('local-playlist-editor'),
                  controller: _editor,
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
                for (final (index, playlist) in _playlists.indexed)
                  AutoScrollTag(
                    key: ValueKey(playlist.id),
                    controller: _scroll,
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: LibraryPlaylistCard(
                        title: playlist.title,
                        trackCount: playlist.trackCount,
                        onOpen: disabled ? null : () => _choose(playlist),
                        endActions: [
                          if (_addTarget != null)
                            IconButton(
                              tooltip: tr('添加到此歌单'),
                              icon: const Icon(Icons.add_rounded),
                              onPressed: disabled
                                  ? null
                                  : () => _choose(playlist),
                            )
                          else
                            BakaMenu<String>(
                              tooltip: tr('歌单选项'),
                              enabled: !disabled,
                              items: [
                                BakaMenuItem(
                                  'addSongs',
                                  tr('添加歌曲'),
                                  icon: Icons.playlist_add_rounded,
                                ),
                                BakaMenuItem(
                                  'rename',
                                  tr('重命名'),
                                  icon: Icons.edit_outlined,
                                ),
                                BakaMenuItem(
                                  'delete',
                                  tr('删除'),
                                  icon: Icons.delete_outline,
                                ),
                              ],
                              onSelected: (action) =>
                                  _choose(playlist, action: action),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
