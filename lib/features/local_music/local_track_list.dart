import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../services/local_library_service.dart';
import '../../widgets/baka_card.dart';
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
    this.header,
    this.artist,
    this.album,
    this.folder,
  });
  final LocalLibraryService library;

  /// Null selects the cross-source favorites overview.
  final String? source;
  final String? artist;
  final LocalAlbumGroup? album;
  final LocalFolder? folder;
  final Future<void> Function(Track track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;

  /// Owner increments after import/metadata updates; returns to the first page.
  final int revision;

  /// Shares the list scroll viewport with source/import controls.
  final Widget? header;
  @override
  State<LocalTrackList> createState() => _LocalTrackListState();
}

class _LocalTrackListState extends State<LocalTrackList> {
  static const _pageSize = 50;
  final _scroll = ScrollController();
  final _search = TextEditingController();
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

  @override
  void initState() {
    super.initState();
    LocalLibraryService.favoritesRevision.addListener(_favoritesChanged);
    _favoritesOnly = widget.source == null;
    _load(reset: true);
  }

  @override
  void didUpdateWidget(LocalTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged =
        oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.artist != widget.artist ||
        oldWidget.album?.key != widget.album?.key ||
        oldWidget.folder?.directoryId != widget.folder?.directoryId;
    if (sourceChanged) {
      _favoritesOnly = widget.source == null;
      _ownerRevision++;
      _searchTimer?.cancel();
      _search.clear();
      _query = '';
      _favoriteBusy.clear();
      _favoriteFailed = false;
      _playlistAdded = false;
    }
    if (oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.revision != widget.revision ||
        oldWidget.artist != widget.artist ||
        oldWidget.album?.key != widget.album?.key ||
        oldWidget.folder?.directoryId != widget.folder?.directoryId) {
      _load(reset: true);
    }
  }

  @override
  void dispose() {
    LocalLibraryService.favoritesRevision.removeListener(_favoritesChanged);
    _request++;
    _searchTimer?.cancel();
    _search.dispose();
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
          ? await library.allFavoritesPage(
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
    final theme = MiuixTheme.of(context);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.header != null) ...[
          widget.header!,
          const SizedBox(height: 12),
        ],
        BakaCard(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.source == null
                      ? tr('全部本地收藏')
                      : widget.folder != null
                      ? (widget.folder!.relativeDirectory.isEmpty
                            ? tr('根目录')
                            : widget.folder!.relativeDirectory)
                      : widget.album != null
                      ? widget.album!.displayAlbum ?? tr('未知专辑')
                      : widget.artist ?? _source?.label ?? tr('本地曲目'),
                  style: theme.textStyles.title3,
                ),
                if (_source?.availability == LocalSourceAvailability.offline)
                  Text(tr('来源离线')),
                if (_source?.availability ==
                    LocalSourceAvailability.permissionRequired)
                  Text(tr('请重新授予目录访问权限')),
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
                          : '本地播放失败，请检查文件和目录访问状态。',
                    ),
                  ),
                if ((widget.source == null ||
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
                if (widget.artist == null &&
                    widget.album == null &&
                    widget.folder == null)
                  TextField(
                    key: const ValueKey('local-library-search'),
                    controller: _search,
                    onChanged: _onSearchChanged,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: tr('搜索本地曲库'),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: tr('清除'),
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _search.clear();
                                _onSearchChanged('');
                              },
                            ),
                    ),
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
                    MiuixTextButton(
                      tr(_failed ? '重试' : '刷新'),
                      minHeight: 48,
                      onPressed: _loading ? null : () => _load(reset: !_failed),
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
        ),
        if (!_loading && !_failed)
          for (final entry in _rows)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: BakaCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.metadata?.title ?? tr('未读取标题'),
                        style: theme.textStyles.body1,
                      ),
                      if (entry.metadata?.artists.isNotEmpty ?? false)
                        Text(entry.metadata!.artists.join(' / ')),
                      if (widget.source == null) ...[
                        Text(_sources[entry.asset.sourceId]?.label ?? ''),
                        if (_sources[entry.asset.sourceId]?.availability ==
                            LocalSourceAvailability.offline)
                          Text(tr('来源离线')),
                        if (_sources[entry.asset.sourceId]?.availability ==
                            LocalSourceAvailability.permissionRequired)
                          Text(tr('需要重新授予目录访问权限')),
                      ],
                      IconButton(
                        key: ValueKey('local-favorite-${entry.asset.trackId}'),
                        tooltip: tr(entry.favorite ? '取消收藏' : '收藏'),
                        isSelected: entry.favorite,
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        icon: const Icon(Icons.favorite_border),
                        selectedIcon: const Icon(Icons.favorite),
                        onPressed: _favoriteBusy.contains(entry.asset.trackId)
                            ? null
                            : () => _setFavorite(entry),
                      ),
                      if (!entry.asset.available)
                        Text(tr('文件缺失'))
                      else if (entry.metadata == null)
                        Text(tr('标签尚未解析'))
                      else if (entry.stale)
                        Text(tr('标签待更新')),
                      MiuixTextButton(
                        tr('添加到歌单'),
                        minHeight: 48,
                        onPressed: () => _addToPlaylist(entry),
                      ),
                      MiuixTextButton(
                        tr('播放'),
                        minHeight: 48,
                        onPressed:
                            !_playing &&
                                entry.asset.available &&
                                (widget.source == null
                                            ? _sources[entry.asset.sourceId]
                                            : _source)
                                        ?.availability ==
                                    LocalSourceAvailability.available
                            ? () => _play(entry)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}
