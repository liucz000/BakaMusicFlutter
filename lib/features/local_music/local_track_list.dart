import '../collections/collection_page.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_detail_workspace.dart';

import 'package:scroll_to_index/scroll_to_index.dart';

import '../../widgets/baka_menu.dart';
import '../../widgets/music_track_tile.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../services/local_library_service.dart';
import 'local_track_artwork.dart';
import '../../widgets/music_search_decoration.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'local_playlists_page.dart';
import 'local_playback_intent.dart';

/// Bounded source browser with native favorites. Parent owns grants and playback.
/// Requires a bounded viewport. Loading or changing pages never changes a queue.
class LocalTrackList extends StatefulWidget {
  const LocalTrackList({
    super.key,
    required this.library,
    required this.source,
    required this.onPlay,
    this.onPlayQueue,
    this.revision = 0,
    this.searchRequest = 0,
    this.allSources = false,
    this.header,
    this.artist,
    this.album,
    this.folder,
    this.collectionDetail = false,
    this.detailCount,
  });
  final LocalLibraryService library;

  /// Null selects the cross-source favorites overview.
  final String? source;

  /// Null source normally means favorites; this selects every indexed source.
  final bool allSources;
  final String? artist;
  final LocalAlbumGroup? album;
  final LocalFolder? folder;
  final bool collectionDetail;
  final int? detailCount;
  final Future<void> Function(Track track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;

  /// Owner increments after import/metadata updates; returns to the first page.
  final int revision;

  /// Explicit search action; ordinary tab visits do not open the keyboard.
  final int searchRequest;

  /// Shares the list scroll viewport with source/import controls.
  final Widget? header;
  @override
  State<LocalTrackList> createState() => _LocalTrackListState();
}

class _LocalTrackListState extends State<LocalTrackList> {
  static const _pageSize = 50;
  final _scroll = AutoScrollController(suggestedRowHeight: 80);
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<LocalMetadataEntry> _rows = const [];
  final List<String?> _previous = [];
  Timer? _searchTimer;
  String? _cursor;
  LocalSource? _source;
  Map<String, LocalSource> _sources = {};
  String _query = '';
  bool _favoritesOnly = false, _favoriteFailed = false;
  bool _playlistAdded = false, _snapshotTooLarge = false;
  final _favoriteBusy = <String>{};
  bool _loading = true, _failed = false, _playing = false, _playFailed = false;
  int _request = 0;
  int _ownerRevision = 0;
  bool _detailSearch = false;
  String _detailQuery = '';
  String? _detailArtwork;

  @override
  void initState() {
    super.initState();
    LocalLibraryService.favoritesRevision.addListener(_favoritesChanged);
    _favoritesOnly = widget.source == null && !widget.allSources;
    _load(reset: true);
    if (widget.searchRequest > 0) _focusSearch();
  }

  @override
  void didUpdateWidget(LocalTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchRequest != widget.searchRequest) _focusSearch();
    final scopeChanged = oldWidget.allSources != widget.allSources;
    final sourceChanged =
        scopeChanged ||
        oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.artist != widget.artist ||
        oldWidget.album?.key != widget.album?.key ||
        oldWidget.folder?.directoryId != widget.folder?.directoryId;
    if (sourceChanged) {
      _favoritesOnly = widget.source == null && !widget.allSources;
      _ownerRevision++;
      _searchTimer?.cancel();
      if (!scopeChanged) {
        _search.clear();
        _query = '';
      }
      _favoriteBusy.clear();
      _favoriteFailed = false;
      _playlistAdded = false;
    }
    if (scopeChanged ||
        oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.revision != widget.revision ||
        oldWidget.artist != widget.artist ||
        oldWidget.album?.key != widget.album?.key ||
        oldWidget.folder?.directoryId != widget.folder?.directoryId) {
      _load(reset: true);
    }
  }

  void _focusSearch() {
    final request = widget.searchRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          widget.searchRequest != request ||
          !TickerMode.valuesOf(context).enabled ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      _searchFocus.requestFocus();
      final target = _searchFocus.context;
      if (target != null) Scrollable.ensureVisible(target, alignment: .15);
    });
  }

  @override
  void dispose() {
    LocalLibraryService.favoritesRevision.removeListener(_favoritesChanged);
    _request++;
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    _query = value.trim();
    _request++;
    _cursor = null;
    _previous.clear();
    setState(() {
      _rows = const [];
      _loading = true;
      _failed = false;
      _playFailed = false;
      _snapshotTooLarge = false;
    });
    final query = _query;
    _searchTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _load(reset: true, query: query);
    });
  }

  void _favoritesChanged() {
    if (_searchTimer?.isActive ?? false) return;
    _load(preserveScroll: true);
  }

  Future<void> _setFavorite(LocalMetadataEntry entry) async {
    final library = widget.library;
    final source = widget.source;
    final ownerRevision = _ownerRevision;
    final id = entry.asset.trackId;
    if (!_favoriteBusy.add(id)) return;
    setState(() => _favoriteFailed = false);
    try {
      await library.setFavorite(
        trackId: id,
        assetId: entry.asset.id,
        favorite: !entry.favorite,
      );
      if (mounted && ownerRevision == _ownerRevision) {
        await _load(preserveScroll: true);
      }
    } catch (_) {
      if (mounted &&
          ownerRevision == _ownerRevision &&
          identical(widget.library, library) &&
          widget.source == source) {
        setState(() => _favoriteFailed = true);
      }
    } finally {
      if (mounted &&
          ownerRevision == _ownerRevision &&
          identical(widget.library, library) &&
          widget.source == source) {
        setState(() => _favoriteBusy.remove(id));
      }
    }
  }

  Future<void> _load({
    bool reset = false,
    String? query,
    bool preserveScroll = false,
  }) async {
    final request = ++_request;
    if (query != null) _query = query.trim();
    if (reset) {
      _cursor = null;
      _previous.clear();
      _rows = const [];
      _source = null;
    }
    setState(() {
      if (!preserveScroll) _loading = true;
      _failed = false;
      _playFailed = false;
      _snapshotTooLarge = false;
    });
    try {
      final library = widget.library;
      final sourceId = widget.source;
      final source = sourceId == null ? null : await library.source(sourceId);
      if (!mounted || request != _request) return;
      final rows = sourceId == null
          ? widget.allSources
                ? await library.allMetadataPage(
                    query: _query.isEmpty ? null : _query,
                    afterId: _cursor,
                    limit: _pageSize,
                  )
                : await library.allFavoritesPage(
                    query: _query.isEmpty ? null : _query,
                    afterId: _cursor,
                    limit: _pageSize,
                  )
          : widget.folder != null
          ? await library.folderTracks(
              sourceId,
              widget.folder!.directoryId,
              afterId: _cursor,
              limit: _pageSize,
            )
          : widget.album != null
          ? await library.albumGroupTracks(
              sourceId,
              widget.album!.key,
              afterId: _cursor,
              limit: _pageSize,
            )
          : widget.artist != null
          ? await library.artistTracks(
              sourceId,
              widget.artist!,
              afterId: _cursor,
              limit: _pageSize,
            )
          : _favoritesOnly
          ? await library.favoritePage(
              sourceId,
              query: _query.isEmpty ? null : _query,
              afterId: _cursor,
              limit: _pageSize,
            )
          : _query.isEmpty
          ? await library.metadataPage(
              sourceId,
              afterId: _cursor,
              limit: _pageSize,
            )
          : await library.searchMetadata(
              sourceId,
              _query,
              afterId: _cursor,
              limit: _pageSize,
            );
      if (!mounted || request != _request) return;
      final sources = sourceId == null
          ? await Future.wait(
              rows.map((e) => e.asset.sourceId).toSet().map(library.source),
            )
          : <LocalSource>[source!];
      if (!mounted || request != _request) return;
      setState(() {
        _sources = {for (final item in sources) item.id: item};
        _source = source;
        _rows = rows;
        _loading = false;
      });
      if (widget.collectionDetail) {
        _detailArtwork = null;
        final coverEntry = rows
            .where(
              (e) =>
                  e.asset.available &&
                  _sources[e.asset.sourceId]?.availability ==
                      LocalSourceAvailability.available,
            )
            .firstOrNull;
        if (coverEntry != null) {
          unawaited(() async {
            try {
              final artwork = await library.resolveArtwork(coverEntry.asset.id);
              if (mounted && request == _request) {
                setState(() => _detailArtwork = artwork);
              }
            } catch (_) {
              /* A missing cover does not prevent browsing. */
            }
          }());
        }
      }
      if (!preserveScroll && _scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _playSnapshot() async {
    if (_playing || _loading) return;
    final request = _request;
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    final library = widget.library;
    final onPlayQueue = widget.onPlayQueue!;
    final artist = widget.artist;
    final album = widget.album;
    final folder = widget.folder;
    final sourceId = widget.source;
    setState(() {
      _playing = true;
      _playFailed = false;
      _snapshotTooLarge = false;
    });
    try {
      final snapshot = sourceId != null && folder != null
          ? await library.folderPlayback(sourceId, folder.directoryId)
          : sourceId != null && album != null
          ? await library.albumPlayback(sourceId, album.key)
          : sourceId != null && artist != null
          ? await library.artistPlayback(sourceId, artist)
          : await library.favoritesPlayback(
              query: _query.isEmpty ? null : _query,
            );
      if (!mounted || !isCurrentIntent() || request != _request) return;
      if (snapshot.tracks.isEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('暂无可播放曲目')),
            content: Text(
              tr(
                folder != null
                    ? '文件夹曲目为空或来源暂不可用，当前队列保持不变。'
                    : album != null
                    ? '专辑曲目为空或来源暂不可用，当前队列保持不变。'
                    : artist == null
                    ? '收藏结果为空或来源暂不可用，当前队列保持不变。'
                    : '艺术家曲目为空或来源暂不可用，当前队列保持不变。',
              ),
            ),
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
          title: Text(
            folder != null
                ? tr('播放文件夹全部曲目')
                : album != null
                ? tr('播放整张专辑')
                : artist == null
                ? tr('播放收藏结果')
                : tr('播放艺术家全部曲目'),
          ),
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
      if (!mounted ||
          !isCurrentIntent() ||
          request != _request ||
          confirmed != true) {
        return;
      }
      final source = await library.source(snapshot.tracks.first.asset.sourceId);
      if (!mounted || !isCurrentIntent() || request != _request) return;
      if (source.availability != LocalSourceAvailability.available) {
        throw StateError('local_snapshot_source_unavailable');
      }
      await onPlayQueue(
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
    } catch (error) {
      if (mounted && isCurrentIntent() && request == _request) {
        setState(() {
          _playFailed = true;
          _snapshotTooLarge =
              error is RustBridgeException &&
              (error.message.contains('local_library_favorites_too_large') ||
                  error.message.contains('local_library_artist_too_large') ||
                  error.message.contains('local_library_album_too_large') ||
                  error.message.contains('local_library_folder_too_large'));
        });
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _play(LocalMetadataEntry entry) async {
    if (_playing) return;
    final request = _request;
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    setState(() {
      _playing = true;
      _playFailed = false;
      _snapshotTooLarge = false;
    });
    final metadata = entry.metadata;
    final library = widget.library;
    final onPlay = widget.onPlay;
    try {
      final source = await library.source(entry.asset.sourceId);
      if (!mounted || !isCurrentIntent() || request != _request) return;
      setState(() {
        _sources[source.id] = source;
        if (widget.source != null) _source = source;
      });
      if (!entry.asset.available ||
          source.availability != LocalSourceAvailability.available) {
        setState(() => _playFailed = true);
        return;
      }
      await onPlay(
        Track(
          platform: Track.localPlatform,
          id: entry.asset.trackId,
          title: metadata?.title ?? tr('未读取标题'),
          artists: metadata?.artists ?? const [],
          album: metadata?.album,
          durationMs: metadata?.durationMs,
          raw: {'assetId': entry.asset.id},
        ),
      );
    } catch (_) {
      if (mounted && isCurrentIntent() && request == _request) {
        setState(() => _playFailed = true);
      }
    } finally {
      if (mounted) setState(() => _playing = false);
    }
  }

  Future<void> _addToPlaylist(LocalMetadataEntry entry) async {
    final ownerRevision = _ownerRevision;
    final library = widget.library;
    final onPlay = widget.onPlay;
    final added = await Navigator.of(context).push<bool>(
      AdaptivePageRoute<bool>(
        builder: (_) => LocalPlaylistsPage(
          library: library,
          onPlay: onPlay,
          addEntry: entry,
        ),
      ),
    );
    if (mounted && ownerRevision == _ownerRevision && added == true) {
      setState(() => _playlistAdded = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.collectionDetail) return _collectionDetail(context);
    final theme = MiuixTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: ListView(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          if (widget.header != null) ...[
            widget.header!,
            const SizedBox(height: 12),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.header == null)
                  Text(
                    widget.allSources
                        ? tr('全部本地音乐')
                        : widget.source == null
                        ? tr('全部本地收藏')
                        : widget.folder != null
                        ? (widget.folder!.relativeDirectory.isEmpty
                              ? tr('根目录')
                              : widget.folder!.relativeDirectory)
                        : widget.album != null
                        ? widget.album!.displayAlbum ?? tr('未知专辑')
                        : widget.artist ?? _source?.label ?? tr('本地曲目'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ),
                if (_source?.availability == LocalSourceAvailability.offline)
                  Text(tr('来源离线')),
                if (_source?.availability ==
                    LocalSourceAvailability.permissionRequired)
                  Text(tr('请重新授予文件访问权限')),
                if (_loading) Text(tr('正在读取曲目…')),
                if (_failed) Text(tr('曲目读取失败，请重试。')),
                if (_playFailed)
                  Text(
                    tr(
                      _snapshotTooLarge
                          ? (widget.folder != null
                                ? '文件夹曲目过多，请选择单曲播放。当前队列保持不变。'
                                : widget.album != null
                                ? '专辑曲目过多，请选择单曲播放。当前队列保持不变。'
                                : widget.artist == null
                                ? '收藏结果过多，请缩小搜索范围后重试。当前队列保持不变。'
                                : '艺术家曲目过多，请选择单曲播放。当前队列保持不变。')
                          : '本地播放失败，请检查原文件的访问状态。',
                    ),
                  ),
                if (((widget.source == null && !widget.allSources) ||
                        widget.artist != null ||
                        widget.album != null ||
                        widget.folder != null) &&
                    widget.onPlayQueue != null)
                  MiuixTextButton(
                    tr(
                      widget.folder != null
                          ? '播放文件夹全部曲目'
                          : widget.album != null
                          ? '播放整张专辑'
                          : widget.artist != null
                          ? '播放艺术家全部曲目'
                          : (_query.isEmpty ? '播放全部收藏' : '播放收藏结果'),
                    ),
                    minHeight: 48,
                    onPressed: _loading || _playing ? null : _playSnapshot,
                  ),
                if (_favoriteFailed) Text(tr('收藏更新失败，请重试。')),
                if (_playlistAdded) Text(tr('已添加到歌单')),
                if (widget.header != null && widget.source != null) ...[
                  Text(
                    tr('当前来源：{0}', [_source?.label ?? tr('本地曲目')]),
                    style: TextStyle(
                      color: MiuixTheme.of(context)
                          .colors
                          .onSurfaceVariantSummary,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (widget.artist == null &&
                    widget.album == null &&
                    widget.folder == null)
                  TextField(
                    key: const ValueKey('local-library-search'),
                    controller: _search,
                    focusNode: _searchFocus,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: musicSearchDecoration(
                      context,
                      tr(
                        widget.allSources
                            ? '搜索全部来源'
                            : widget.source == null
                            ? '搜索全部本地收藏'
                            : '搜索当前来源',
                      ),
                      suffix: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_query.isNotEmpty)
                            IconButton(
                              tooltip: tr('清除'),
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _search.clear();
                                _onSearchChanged('');
                              },
                            ),
                          IconButton(
                            tooltip: tr(_failed ? '重试' : '刷新'),
                            icon: const Icon(Icons.refresh_rounded, size: 21),
                            onPressed: _loading
                                ? null
                                : () => _load(reset: !_failed),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (widget.source != null &&
                    widget.artist == null &&
                    widget.album == null &&
                    widget.folder == null)
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(tr('全部曲目')),
                        selected: !_favoritesOnly,
                        onSelected: _loading
                            ? null
                            : (_) {
                                _searchTimer?.cancel();
                                _favoritesOnly = false;
                                _load(reset: true);
                              },
                      ),
                      ChoiceChip(
                        label: Text(tr('我喜欢')),
                        selected: _favoritesOnly,
                        onSelected: _loading
                            ? null
                            : (_) {
                                _searchTimer?.cancel();
                                _favoritesOnly = true;
                                _load(reset: true);
                              },
                      ),
                    ],
                  ),
                if (!_loading && !_failed && _rows.isEmpty)
                  Text(
                    tr(
                      _query.isEmpty
                          ? (_favoritesOnly ? '本页没有收藏曲目' : '本页没有曲目')
                          : '没有找到匹配项',
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (widget.artist != null ||
                        widget.album != null ||
                        widget.folder != null)
                      MiuixTextButton(
                        tr(_failed ? '重试' : '刷新'),
                        minHeight: 48,
                        onPressed: _loading
                            ? null
                            : () => _load(reset: !_failed),
                      ),
                    if (_previous.isNotEmpty)
                      MiuixTextButton(
                        tr('上一页'),
                        minHeight: 48,
                        onPressed: _loading
                            ? null
                            : () {
                                _cursor = _previous.removeLast();
                                _load();
                              },
                      ),
                    if (!_failed && _rows.length == _pageSize)
                      MiuixTextButton(
                        tr('下一页'),
                        minHeight: 48,
                        onPressed: _loading
                            ? null
                            : () {
                                _previous.add(_cursor);
                                _cursor = _rows.last.asset.id;
                                _load();
                              },
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (!_loading && !_failed)
            for (final entry in _rows) _trackRow(context, entry),
        ],
      ),
    );
  }

  Track _collectionTrack(LocalMetadataEntry entry) => Track(
    platform: Track.localPlatform,
    id: entry.asset.trackId,
    title: entry.metadata?.title ?? tr('未读取标题'),
    artists: entry.metadata?.artists ?? const [],
    album: entry.metadata?.album,
    durationMs: entry.metadata?.durationMs,
    raw: {'assetId': entry.asset.id},
  );

  Widget _collectionDetail(BuildContext context) {
    final embedded = DetailPaneScope.embeddedOf(context);
    final title = widget.album != null
        ? widget.album!.displayAlbum ?? tr('未知专辑')
        : widget.artist ??
              (widget.folder == null
                  ? tr('我喜欢')
                  : widget.folder!.relativeDirectory.isEmpty
                  ? tr('根目录')
                  : widget.folder!.relativeDirectory);
    final type = widget.album != null
        ? tr('专辑')
        : widget.artist != null
        ? tr('艺术家')
        : widget.folder != null
        ? tr('文件夹')
        : tr('歌单');
    final query = _detailQuery.trim().toLowerCase();
    final rows = query.isEmpty
        ? _rows
        : _rows
              .where(
                (entry) =>
                    collectionTrackMatches(_collectionTrack(entry), query),
              )
              .toList();
    final tracks = rows.map(_collectionTrack).toList();
    final count =
        widget.album?.trackCount ??
        widget.folder?.trackCount ??
        widget.detailCount ??
        _rows.length;
    return CollectionPageFrame(
      child: CollectionView(
        controller: _scroll,
        title: title,
        artwork: _detailArtwork,
        subtitle: [if (_source != null) _source!.label, type].join(' · '),
        count: count,
        loadedCount: _rows.length,
        playCount: count,
        itemCount: rows.length,
        tracks: tracks,
        currentTrack: PlayerService.instance.currentTrack,
        closeButton: embedded,
        bottomClearance: embedded ? 16 : 80,
        showDownload: false,
        onBack: () => Navigator.of(context).pop(),
        onRefresh: () => _load(reset: true),
        onSearch: () => setState(() => _detailSearch = !_detailSearch),
        onPlay: _loading || _playing || count == 0 || widget.onPlayQueue == null
            ? null
            : _playSnapshot,
        filter: !_detailSearch
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: TextField(
                  key: const ValueKey('local-library-search'),
                  controller: _search,
                  decoration: musicSearchDecoration(context, tr('在此列表中搜索')),
                  onChanged: (value) {
                    if (widget.source == null) {
                      _searchTimer?.cancel();
                      _searchTimer = Timer(
                        const Duration(milliseconds: 250),
                        () => _load(reset: true, query: value),
                      );
                    } else {
                      setState(() => _detailQuery = value);
                    }
                  },
                ),
              ),
        sectionHeader: !_playFailed
            ? null
            : Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    if (_playFailed)
                      Text(
                        tr(
                          _snapshotTooLarge
                              ? (widget.folder != null
                                    ? '文件夹曲目过多，请选择单曲播放。当前队列保持不变。'
                                    : widget.album != null
                                    ? '专辑曲目过多，请选择单曲播放。当前队列保持不变。'
                                    : widget.artist == null
                                    ? '收藏结果过多，请缩小搜索范围后重试。当前队列保持不变。'
                                    : '艺术家曲目过多，请选择单曲播放。当前队列保持不变。')
                              : '本地播放失败，请检查原文件的访问状态。',
                        ),
                      ),
                  ],
                ),
              ),
        itemBuilder: (context, index) => _trackRow(context, rows[index]),
        footer: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              if (_loading) const CircularProgressIndicator(),
              if (_failed) Text(tr('曲目读取失败，请重试。')),
              if (_favoriteFailed) Text(tr('收藏操作失败，请重试。')),
              if (_playlistAdded) Text(tr('已加入歌单')),
              if (_source?.availability == LocalSourceAvailability.offline)
                Text(tr('来源离线')),
              if (_source?.availability ==
                  LocalSourceAvailability.permissionRequired)
                Text(tr('请重新授予文件访问权限')),
              if (!_loading && rows.isEmpty) Text(tr('这里还没有歌曲')),
              Wrap(
                spacing: 8,
                children: [
                  if (_failed)
                    TextButton(onPressed: () => _load(), child: Text(tr('重试'))),
                  if (_previous.isNotEmpty)
                    TextButton(
                      onPressed: _loading
                          ? null
                          : () {
                              _cursor = _previous.removeLast();
                              _load();
                            },
                      child: Text(tr('上一页')),
                    ),
                  if (!_failed && _rows.length == _pageSize)
                    TextButton(
                      onPressed: _loading
                          ? null
                          : () {
                              _previous.add(_cursor);
                              _cursor = _rows.last.asset.id;
                              _load();
                            },
                      child: Text(tr('下一页')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _trackRow(BuildContext context, LocalMetadataEntry entry) {
    final source = widget.source == null
        ? _sources[entry.asset.sourceId]
        : _source;
    final playable =
        !_playing &&
        entry.asset.available &&
        source?.availability == LocalSourceAvailability.available;
    final details = <String>[
      if (!entry.asset.available)
        tr('文件缺失')
      else if (widget.source == null &&
          source?.availability == LocalSourceAvailability.offline)
        tr('来源离线')
      else if (widget.source == null &&
          source?.availability == LocalSourceAvailability.permissionRequired)
        tr('需要重新授予文件访问权限'),
      if (entry.metadata?.artists.isNotEmpty ?? false)
        entry.metadata!.artists.join(' / '),
      if (entry.metadata?.album?.isNotEmpty ?? false) entry.metadata!.album!,
      if (widget.source == null && source != null) source.label,
    ];
    return MusicTrackTile(
      key: ValueKey('local-track-${entry.asset.trackId}'),
      track: _collectionTrack(entry),
      onTap: playable ? () => _play(entry) : null,
      leading: IconButton(
        tooltip: tr('播放'),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 50, minHeight: 50),
        onPressed: playable ? () => _play(entry) : null,
        icon: Opacity(
          opacity: playable ? 1 : .4,
          child: LocalTrackArtwork(
            library: widget.library,
            entry: entry,
            enabled: source?.availability == LocalSourceAvailability.available,
          ),
        ),
      ),
      subtitle: details.isEmpty
          ? null
          : Text(
              details.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: BakaMenu<String>(
        key: ValueKey('local-favorite-${entry.asset.trackId}'),
        tooltip: tr('歌曲选项'),
        onSelected: (action) =>
            action == 'favorite' ? _setFavorite(entry) : _addToPlaylist(entry),
        items: [
          BakaMenuItem(
            'favorite',
            tr(entry.favorite ? '取消收藏' : '收藏'),
            enabled: !_favoriteBusy.contains(entry.asset.trackId),
            icon: entry.favorite
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
          ),
          BakaMenuItem(
            'playlist',
            tr('添加到歌单'),
            icon: Icons.playlist_add_rounded,
          ),
        ],
        child: const Icon(Icons.more_vert_rounded, size: 21),
      ),
    );
  }
}
