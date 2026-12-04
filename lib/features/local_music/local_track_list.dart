import '../../widgets/baka_pull_to_refresh.dart';
import '../../widgets/alphabetic_rail.dart';
import '../../widgets/track_actions.dart';
import '../collections/collection_page.dart';
import '../collections/collection_track_filter.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_detail_workspace.dart';
import '../../ui/shell/workspace_content_body.dart';

import 'package:scroll_to_index/scroll_to_index.dart';

import '../../widgets/music_track_tile.dart';
import '../../widgets/batch_selection.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../rust/bridge.dart';
import '../../services/local_library_service.dart';
import 'local_track_artwork.dart';
import '../../widgets/music_search_decoration.dart';
import 'local_playback_intent.dart';
import '../../services/local_artwork_cache.dart';
import '../../player/collection_cover.dart';
import 'local_catalog_controls.dart';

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
    this.pinnedSearch = false,
    this.collapsibleSearch = false,
    this.searchFooter,
    this.browsePages = const [],
    this.browseIndex = 0,
    this.browseController,
    this.onSearch,
    this.onRefresh,
    this.artist,
    this.album,
    this.folder,
    this.collectionDetail = false,
    this.detailCount,
    this.initialArtwork,
    this.selectedAssetIds = const {},
    this.onSelectTrack,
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
  final String? initialArtwork;
  final Set<String> selectedAssetIds;
  final ValueChanged<LocalMetadataEntry>? onSelectTrack;
  final Future<void> Function(Track track) onPlay;
  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;

  /// Owner increments after import/metadata updates; returns to the first page.
  final int revision;

  /// Explicit search action; ordinary tab visits do not open the keyboard.
  final int searchRequest;

  /// Shares the list scroll viewport with source/import controls.
  final Widget? header;
  final bool pinnedSearch;
  final bool collapsibleSearch;
  final Widget? searchFooter;
  final List<Widget> browsePages;
  final int browseIndex;
  final TabController? browseController;
  final VoidCallback? onSearch;
  final Future<void> Function()? onRefresh;
  @override
  State<LocalTrackList> createState() => _LocalTrackListState();
}

class _LocalTrackListState extends State<LocalTrackList> {
  List<Track>? _selectionTracks;
  BatchSelectionIndex<String>? _selectionIndex;
  final _selectedTrackIds = <String>{};
  String? _selectionAnchor;
  bool _rangeSelects = true;
  bool _selectionBusy = false;
  int _selectionEpoch = 0;
  bool Function()? _selectionIntentCurrent;
  bool get _selecting => _selectionTracks != null;

  void _startSelection(List<Track> tracks, [Track? initialTrack]) {
    if (_loading || widget.onSelectTrack != null) return;
    _searchTimer?.cancel();
    _searchFocus.unfocus();
    final snapshot = List<Track>.unmodifiable(tracks);
    final index = BatchSelectionIndex<String>(
      snapshot.map((track) => track.id as String),
    );
    setState(() {
      _selectionEpoch++;
      _selectionIntentCurrent = LocalPlaybackIntent.capture(context);
      _selectionTracks = snapshot;
      _selectionIndex = index;
      _selectedTrackIds.clear();
      if (initialTrack != null) {
        _selectedTrackIds.add(initialTrack.id as String);
      }
      _selectionAnchor = null;
    });
  }

  void _retireSelection() {
    _selectionEpoch++;
    _selectionTracks = null;
    _selectionIndex = null;
    _selectedTrackIds.clear();
    _selectionAnchor = null;
    _selectionBusy = false;
    _selectionIntentCurrent = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled ||
        _selectionIntentCurrent?.call() == false) {
      _retireSelection();
    }
  }

  void _doneSelection() {
    if (_selectionBusy) return;
    setState(() {
      _selectionEpoch++;
      _selectionTracks = null;
      _selectionIndex = null;
      _selectedTrackIds.clear();
      _selectionAnchor = null;
    });
    _reload();
  }

  void _toggleTrack(Track track) {
    if (_selectionBusy || !_selecting) return;
    final id = track.id as String;
    setState(() {
      if (!_selectedTrackIds.add(id)) _selectedTrackIds.remove(id);
    });
  }

  void _selectRange(Track track) {
    if (_selectionBusy || !_selecting) return;
    final tracks = _selectionTracks!;
    final index = _selectionIndex;
    if (index == null) return;
    final target = index.indexOf(track.id as String);
    if (target < 0) return;
    final anchorId = _selectionAnchor;
    final anchor = anchorId == null ? -1 : index.indexOf(anchorId);
    final start = anchor < 0 ? target : anchor;
    setState(() {
      if (anchor < 0) {
        _rangeSelects = !_selectedTrackIds.contains(track.id);
      }
      for (
        var i = start < target ? start : target;
        i <= (start > target ? start : target);
        i++
      ) {
        final id = tracks[i].id as String;
        if (_rangeSelects) {
          _selectedTrackIds.add(id);
        } else {
          _selectedTrackIds.remove(id);
        }
      }
      _selectionAnchor = anchor < 0 ? track.id as String : null;
    });
  }

  Future<void> _removeSelectedFavorites() async {
    if (_selectionBusy || !_selecting || !_favoritesOnly) return;
    final owner = _ownerRevision;
    final epoch = _selectionEpoch;
    final library = widget.library;
    final tracks = _selectionTracks!
        .where((t) => _selectedTrackIds.contains(t.id))
        .toList();
    setState(() => _selectionBusy = true);
    var failures = 0;
    final removedIds = <String>{};
    try {
      for (final track in tracks) {
        if (!mounted ||
            owner != _ownerRevision ||
            epoch != _selectionEpoch ||
            !TickerMode.valuesOf(context).enabled ||
            _selectionIntentCurrent?.call() == false ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        try {
          await library.setFavorite(
            trackId: track.id as String,
            assetId: track.raw['assetId'] as String,
            favorite: false,
          );
          if (!mounted ||
              owner != _ownerRevision ||
              epoch != _selectionEpoch ||
              !TickerMode.valuesOf(context).enabled ||
              _selectionIntentCurrent?.call() == false) {
            return;
          }
          setState(() {
            _selectedTrackIds.remove(track.id);
            removedIds.add(track.id as String);
          });
        } catch (_) {
          failures++;
        }
      }
      if (!mounted ||
          owner != _ownerRevision ||
          epoch != _selectionEpoch ||
          !TickerMode.valuesOf(context).enabled ||
          _selectionIntentCurrent?.call() == false) {
        return;
      }
      final succeeded = tracks.length - failures;
      setState(() {
        _selectionTracks = _selectionTracks!
            .where((track) => !removedIds.contains(track.id))
            .toList();
        _selectionIndex = BatchSelectionIndex<String>(
          _selectionTracks!.map((track) => track.id as String),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failures > 0
                ? tr('已取消喜欢 {0} 首，{1} 首未能处理，请重试', [succeeded, failures])
                : tr('已取消喜欢 {0} 首歌曲', [succeeded]),
          ),
        ),
      );
      if (failures == 0) {
        _selectionBusy = false;
        _doneSelection();
      }
    } finally {
      if (mounted && owner == _ownerRevision && epoch == _selectionEpoch) {
        setState(() => _selectionBusy = false);
      }
    }
  }

  static const _pageSize = 50;
  List<Map<String, dynamic>>? _index;
  Map<String, dynamic>? _indexPlayCounts;
  Map<String, int> _sections = {};
  final Map<String, LocalMetadataEntry> _cache = {};
  int _detailMetadataRevision = 0;
  late final _detailTrackView = CollectionTrackView<Object>(
    materialize: (entry) => entry is LocalMetadataEntry
        ? _collectionTrack(entry)
        : _indexedCollectionTrack(entry as Map<String, dynamic>),
  );
  final Set<int> _pendingPages = {};
  final Set<int> _failedPages = {};
  bool _legacyEnd = false, _fetching = false;
  int get _itemCount => _index?.length ?? _rows.length;

  Future<void> _ensurePage(int index) async {
    if (widget.pinnedSearch && _loading) return;
    final items = _index;
    if (items == null) return;
    final page = index ~/ _pageSize;
    if (_failedPages.contains(page) || !_pendingPages.add(page)) return;
    final owner = _request;
    try {
      final start = page * _pageSize;
      final ids = items
          .skip(start)
          .take(_pageSize)
          .map((e) => e['assetId'] as String)
          .toList();
      // Alphabetic jumps can revisit an already hydrated page. Refreshes fetch
      // fresh metadata in _loadIndex; navigation must not invalidate the view.
      if (ids.every(_cache.containsKey)) return;
      final rows = await widget.library.metadataByIds(ids);
      if (!mounted || owner != _request || !identical(items, _index)) return;
      setState(() {
        for (final row in rows) {
          _cache[row.asset.id] = row;
        }
        _detailMetadataRevision++;
        if (rows.length != ids.length) _failedPages.add(page);
      });
    } catch (_) {
      if (mounted && owner == _request) setState(() => _failedPages.add(page));
    } finally {
      if (owner == _request) _pendingPages.remove(page);
    }
  }

  Widget _indexedRow(BuildContext context, int i, {VoidCallback? onLongPress}) {
    if (_index == null) {
      return _trackRow(
        context,
        _rows[i],
        onLongPress: onLongPress,
        position: i + 1,
      );
    }
    final item = _index![i];
    final entry = _cache[item['assetId']];
    if (entry != null) {
      return _trackRow(
        context,
        entry,
        onLongPress: onLongPress,
        position: i + 1,
      );
    }
    final page = i ~/ _pageSize;
    if (!_failedPages.contains(page)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ensurePage(i);
      });
    }
    final retry = _failedPages.contains(page)
        ? () {
            _failedPages.remove(page);
            _ensurePage(i);
          }
        : null;
    if (widget.collectionDetail) {
      return MusicTrackTile(
        track: _indexedCollectionTrack(item),
        onLongPress: onLongPress,
        leading: const SizedBox.square(
          dimension: 50,
          child: Icon(Icons.music_note_rounded),
        ),
        subtitle: Text(
          tr(_failedPages.contains(page) ? '读取失败，点击重试' : '正在读取曲目…'),
        ),
        onTap: retry,
      );
    }
    return ListTile(
      title: Text(
        item['title'] as String,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      leading: const SizedBox.square(
        dimension: 50,
        child: Icon(Icons.music_note_rounded),
      ),
      subtitle: Text(tr(_failedPages.contains(page) ? '读取失败，点击重试' : '正在读取曲目…')),
      onTap: retry,
    );
  }

  Future<bool> _loadIndex(
    int request,
    LocalSource? source, {
    bool retainMetadata = false,
  }) async {
    try {
      final result = await widget.library.browseIndex({
        'source': widget.source,
        'favorites': _favoritesOnly,
        'artist': widget.artist,
        'album': widget.album?.key,
        'folder': widget.folder?.directoryId,
        'query': _query.isEmpty ? null : _query,
        if (widget.pinnedSearch) 'sort': _catalogSort,
      });
      if (!mounted || request != _request) return true;
      final items = (result['entries'] as List)
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
      final sources = source == null
          ? await Future.wait(
              items
                  .map((v) => v['sourceId'] as String)
                  .toSet()
                  .map(widget.library.source),
            )
          : [source];
      final ids = items
          .take(_pageSize)
          .map((item) => item['assetId'] as String)
          .toSet();
      if (retainMetadata) {
        ids.addAll(
          items
              .map((item) => item['assetId'] as String)
              .where(_cache.containsKey),
        );
      }
      final requested = ids.toList();
      final fresh = <LocalMetadataEntry>[];
      for (var start = 0; start < requested.length; start += _pageSize) {
        fresh.addAll(
          await widget.library.metadataByIds(
            requested.skip(start).take(_pageSize).toList(),
          ),
        );
        if (!mounted || request != _request) return true;
      }
      final firstIds = items
          .take(_pageSize)
          .map((item) => item['assetId'])
          .toSet();
      final first = fresh
          .where((row) => firstIds.contains(row.asset.id))
          .toList();
      if (!mounted || request != _request) return true;
      setState(() {
        _index = items;
        _indexPlayCounts = (result['playCounts'] as Map?)
            ?.cast<String, dynamic>();
        _sections = (result['sections'] as Map).cast<String, int>();
        _cache.clear();
        _pendingPages.clear();
        _failedPages.clear();
        for (final row in fresh) {
          _cache[row.asset.id] = row;
        }
        _detailMetadataRevision++;
        _rows = first;
        _source = source;
        _sources = {for (final s in sources) s.id: s};
        _loading = false;
      });
      await _updateDetailArtwork(first, request);
      return true;
    } catch (_) {
      if (widget.pinnedSearch && _catalogSort != 'title') rethrow;
      return false;
    }
  }

  final _scroll = AutoScrollController(suggestedRowHeight: 80);
  bool _resettingSearchScroll = false;

  void _resetResultsScroll({required bool searchUpdate}) {
    if (!_scroll.hasClients) return;
    _resettingSearchScroll = widget.pinnedSearch && searchUpdate;
    try {
      _scroll.jumpTo(0);
    } finally {
      _resettingSearchScroll = false;
    }
  }

  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  List<LocalMetadataEntry> _rows = const [];
  final List<String?> _previous = [];
  Timer? _searchTimer;
  String? _cursor;
  LocalSource? _source;
  Map<String, LocalSource> _sources = {};
  String _query = '';
  bool _favoritesOnly = false;
  bool _snapshotTooLarge = false;
  bool _loading = true, _failed = false, _playing = false, _playFailed = false;
  int _request = 0;
  int _ownerRevision = 0;
  bool _detailSearch = false;
  bool _catalogSearch = false;
  String _catalogSort = 'title';
  String _catalogLayout = 'list';
  int _layoutGeneration = 0;

  Future<void> _restoreCatalogLayout() async {
    final generation = _layoutGeneration;
    final layout = await LocalCatalogPreferences.readLayout('songs');
    if (mounted && generation == _layoutGeneration) {
      setState(() => _catalogLayout = layout);
    }
  }

  Future<void> _changeCatalogLayout(String value) async {
    final generation = ++_layoutGeneration;
    try {
      await LocalCatalogPreferences.writeLayout('songs', value);
      if (mounted && generation == _layoutGeneration) {
        setState(() => _catalogLayout = value);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(tr('无法保存排布，请重试'))));
      }
    }
  }

  int _sortGeneration = 0;

  Future<void> _restoreCatalogSort() async {
    final generation = _sortGeneration;
    final sort = await LocalCatalogPreferences.read('songs');
    if (!mounted || generation != _sortGeneration || sort == _catalogSort) {
      return;
    }
    setState(() => _catalogSort = sort);
    await _load(reset: true, retainResults: true);
  }

  Future<void> _changeCatalogSort(String sort) async {
    if (_loading || sort == _catalogSort) return;
    final generation = ++_sortGeneration;
    try {
      await LocalCatalogPreferences.write('songs', sort);
      if (!mounted || generation != _sortGeneration) return;
      setState(() => _catalogSort = sort);
      await _load(reset: true, retainResults: true);
    } catch (_) {
      if (mounted && generation == _sortGeneration) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(tr('无法保存排序，请重试'))));
      }
    }
  }

  void _closeCatalogSearch() {
    _searchFocus.unfocus();
    _searchTimer?.cancel();
    setState(() {
      _catalogSearch = false;
      _search.clear();
    });
    if (_query.isNotEmpty || _loading || _failed) {
      _load(reset: true, query: '', retainResults: true);
    }
  }

  String _detailQuery = '';
  String? _detailArtwork;

  Future<void> _updateDetailArtwork(
    List<LocalMetadataEntry> rows,
    int request,
  ) async {
    if (!widget.collectionDetail || _cursor != null) return;
    final library = widget.library;
    final source = widget.source;
    try {
      final members = source == null
          ? rows
          : widget.album != null
          ? await library.albumGroupTracks(source, widget.album!.key, limit: 1)
          : widget.artist != null
          ? await library.artistTracks(source, widget.artist!, limit: 1)
          : widget.folder != null
          ? await library.folderTracks(
              source,
              widget.folder!.directoryId,
              limit: 1,
            )
          : rows;
      if (!mounted || request != _request) return;
      final entry = members.firstOrNull;
      final artwork = entry?.asset.available == true
          ? await LocalArtworkCache.resolve(library, entry!.asset)
          : null;
      if (!mounted || request != _request) return;
      if (artwork != null) await warmCollectionCover(context, artwork);
      if (mounted && request == _request && _detailArtwork != artwork) {
        setState(() => _detailArtwork = artwork);
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _catalogSearch = !widget.collapsibleSearch;
    _detailArtwork = widget.initialArtwork;
    _scroll.addListener(() {
      if (_index == null &&
          !_selecting &&
          !_legacyEnd &&
          !_fetching &&
          !_loading &&
          !_failed &&
          _rows.length >= _pageSize &&
          _scroll.hasClients &&
          _scroll.position.extentAfter < 500) {
        _cursor = _rows.last.asset.id;
        _load(preserveScroll: true);
      }
    });
    LocalLibraryService.favoritesRevision.addListener(_favoritesChanged);
    _favoritesOnly = widget.source == null && !widget.allSources;
    _load(reset: true);
    if (widget.pinnedSearch) {
      _restoreCatalogSort();
      _restoreCatalogLayout();
    }
    if (widget.searchRequest > 0) _focusSearch();
  }

  @override
  void didUpdateWidget(LocalTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectionIntentCurrent?.call() == false) _retireSelection();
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
      _selectionEpoch++;
      _selectionTracks = null;
      _selectionIndex = null;
      _selectedTrackIds.clear();
      _selectionAnchor = null;
      _selectionBusy = false;
      _favoritesOnly = widget.source == null && !widget.allSources;
      _ownerRevision++;
      _searchTimer?.cancel();
      if (!scopeChanged) {
        _search.clear();
        _query = '';
      }
    }
    if (scopeChanged ||
        oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.revision != widget.revision ||
        oldWidget.artist != widget.artist ||
        oldWidget.album?.key != widget.album?.key ||
        oldWidget.folder?.directoryId != widget.folder?.directoryId) {
      if (sourceChanged) {
        _load(reset: true);
      } else {
        _scheduleReload();
      }
    }
  }

  void _focusSearch() {
    if (widget.pinnedSearch) _catalogSearch = true;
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
      if (target != null && !widget.pinnedSearch) {
        Scrollable.ensureVisible(target, alignment: .15);
      }
    });
  }

  @override
  void dispose() {
    LocalLibraryService.favoritesRevision.removeListener(_favoritesChanged);
    _cancelScheduledReload();
    _request++;
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    widget.onSearch?.call();
    _searchTimer?.cancel();
    _query = value.trim();
    _request++;
    _cursor = null;
    _previous.clear();
    setState(() {
      if (!widget.pinnedSearch) _rows = const [];
      _loading = true;
      _failed = false;
      _playFailed = false;
      _snapshotTooLarge = false;
    });
    final query = _query;
    _searchTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        _load(reset: true, query: query, retainResults: widget.pinnedSearch);
      }
    });
  }

  void _favoritesChanged() {
    if (_selecting) return;
    if (_searchTimer?.isActive ?? false) return;
    _scheduleReload();
  }

  Completer<void>? _scheduledReload;

  Future<void> _scheduleReload() {
    final pending = _scheduledReload;
    if (pending != null) return pending.future;
    final completion = Completer<void>();
    _scheduledReload = completion;
    // Fence old results immediately; admit one read after notification-driven
    // parent builds and menu completion have joined this frame's refresh.
    final request = ++_request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_scheduledReload, completion)) _scheduledReload = null;
      if (mounted && request == _request) {
        completion.complete(_reload());
      } else {
        completion.complete();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return completion.future;
  }

  void _cancelScheduledReload() {
    final pending = _scheduledReload;
    _scheduledReload = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> _load({
    bool reset = false,
    String? query,
    bool preserveScroll = false,
    bool retainResults = false,
  }) async {
    // Explicit search, source changes and manual refresh supersede a queued
    // refresh. Later mutations must be able to schedule a new one.
    _cancelScheduledReload();
    final request = ++_request;
    _fetching = true;
    if (query != null) _query = query.trim();
    if (reset) {
      _cursor = null;
      _legacyEnd = false;
      _previous.clear();
      if (!retainResults) {
        _rows = const [];
        _index = null;
        _sections = {};
        _cache.clear();
        _source = null;
      }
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
      if (_cursor == null &&
          await _loadIndex(
            request,
            source,
            retainMetadata: retainResults && preserveScroll,
          )) {
        if (retainResults &&
            !preserveScroll &&
            mounted &&
            request == _request &&
            _scroll.hasClients) {
          _resetResultsScroll(searchUpdate: true);
        }
        return;
      }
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
        if (retainResults) {
          _index = null;
          _sections = {};
          _cache.clear();
        }
        _sources = {for (final item in sources) item.id: item};
        _source = source;
        _legacyEnd = rows.length < _pageSize;
        _rows = preserveScroll && _cursor != null ? [..._rows, ...rows] : rows;
        _loading = false;
      });
      await _updateDetailArtwork(rows, request);
      if (!preserveScroll) {
        _resetResultsScroll(searchUpdate: retainResults);
      }
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    } finally {
      if (request == _request) _fetching = false;
    }
  }

  Future<void> _reload() =>
      _load(reset: true, retainResults: true, preserveScroll: true);

  bool _syncFailed = false;
  Future<void> _refresh() async {
    if (mounted) setState(() => _syncFailed = false);
    try {
      await Future.wait([
        if (widget.onRefresh != null) widget.onRefresh!(),
        Future<void>.delayed(const Duration(milliseconds: 1100)),
      ]);
    } catch (_) {
      if (mounted) setState(() => _syncFailed = true);
    }
    if (mounted) await _reload();
  }

  void _beginPlayback() {
    _playing = true;
    if (_playFailed || _snapshotTooLarge) {
      setState(() {
        _playFailed = false;
        _snapshotTooLarge = false;
      });
    }
  }

  void _endPlayback() {
    _playing = false;
  }

  Future<void> _playSnapshot() async {
    if (_playing || _loading || (widget.pinnedSearch && _failed)) return;
    final request = _request;
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    final library = widget.library;
    final onPlayQueue = widget.onPlayQueue!;
    final artist = widget.artist;
    final album = widget.album;
    final folder = widget.folder;
    final sourceId = widget.source;
    final songs = widget.pinnedSearch;
    _beginPlayback();
    try {
      final snapshot = songs
          ? await library.browsePlayback(
              scope: {
                'source': sourceId,
                'query': _query.isEmpty ? null : _query,
                'sort': _catalogSort,
                if (_catalogSort == 'playCountDesc' && _indexPlayCounts != null)
                  'playCounts': _indexPlayCounts,
              },
            )
          : sourceId != null && folder != null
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
                songs
                    ? '没有可播放的歌曲，当前队列保持不变。'
                    : folder != null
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
            songs
                ? tr('播放全部')
                : folder != null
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
      for (final sourceId
          in snapshot.tracks.map((entry) => entry.asset.sourceId).toSet()) {
        final source = await library.source(sourceId);
        if (!mounted || !isCurrentIntent() || request != _request) return;
        if (source.availability != LocalSourceAvailability.available) {
          throw StateError('local_snapshot_source_unavailable');
        }
      }
      await onPlayQueue(
        snapshot.tracks
            .map(
              (entry) => Track(
                providerId: Track.localProviderId,
                id: entry.asset.trackId,
                title: entry.metadata?.title ?? tr('未读取标题'),
                artists: entry.metadata?.artists ?? const [],
                album: entry.metadata?.album,
                durationMs: entry.metadata?.durationMs,
                raw: {
                  'assetId': entry.asset.id,
                  'localQuality': entry.metadata?.quality,
                },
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
                  error.message.contains('local_library_browse_too_large') ||
                  error.message.contains('local_library_artist_too_large') ||
                  error.message.contains('local_library_album_too_large') ||
                  error.message.contains('local_library_folder_too_large'));
        });
      }
    } finally {
      _endPlayback();
    }
  }

  Future<void> _play(LocalMetadataEntry entry) async {
    if (_playing || (widget.pinnedSearch && (_loading || _failed))) return;
    final request = _request;
    final isCurrentIntent = LocalPlaybackIntent.capture(context);
    _beginPlayback();
    final metadata = entry.metadata;
    final library = widget.library;
    final onPlay = widget.onPlay;
    try {
      final source = await library.source(entry.asset.sourceId);
      if (!mounted || !isCurrentIntent() || request != _request) return;
      final previous = widget.source == null ? _sources[source.id] : _source;
      _sources[source.id] = source;
      if (widget.source != null) _source = source;
      if (previous?.availability != source.availability ||
          previous?.label != source.label) {
        setState(() {});
      }
      if (!entry.asset.available ||
          source.availability != LocalSourceAvailability.available) {
        setState(() => _playFailed = true);
        return;
      }
      final onPlayQueue = widget.onPlayQueue;
      if (onPlayQueue != null) {
        final snapshot = await library.browsePlayback(
          scope: {
            'source': widget.source,
            'favorites': _favoritesOnly,
            'artist': widget.artist,
            'album': widget.album?.key,
            'folder': widget.folder?.directoryId,
            'query': _query.isEmpty ? null : _query,
            if (widget.pinnedSearch) 'sort': _catalogSort,
            if (_catalogSort == 'playCountDesc' && _indexPlayCounts != null)
              'playCounts': _indexPlayCounts,
          },
        );
        if (!mounted || !isCurrentIntent() || request != _request) return;
        final startIndex = snapshot.tracks.indexWhere(
          (candidate) => candidate.asset.id == entry.asset.id,
        );
        if (startIndex < 0) throw StateError('local_queue_track_unavailable');
        for (final id
            in snapshot.tracks.map((item) => item.asset.sourceId).toSet()) {
          final current = await library.source(id);
          if (!mounted || !isCurrentIntent() || request != _request) return;
          if (current.availability != LocalSourceAvailability.available) {
            throw StateError('local_snapshot_source_unavailable');
          }
        }
        await onPlayQueue(
          snapshot.tracks.map(_playbackTrack).toList(growable: false),
          startIndex: startIndex,
        );
        return;
      }
      await onPlay(
        Track(
          providerId: Track.localProviderId,
          id: entry.asset.trackId,
          title: metadata?.title ?? tr('未读取标题'),
          artists: metadata?.artists ?? const [],
          album: metadata?.album,
          durationMs: metadata?.durationMs,
          raw: {
            'assetId': entry.asset.id,
            'localQuality': entry.metadata?.quality,
          },
        ),
      );
    } catch (_) {
      if (mounted && isCurrentIntent() && request == _request) {
        setState(() => _playFailed = true);
      }
    } finally {
      _endPlayback();
    }
  }

  Track _playbackTrack(LocalMetadataEntry entry) => Track(
    providerId: Track.localProviderId,
    id: entry.asset.trackId,
    title: entry.metadata?.title ?? tr('未读取标题'),
    artists: entry.metadata?.artists ?? const [],
    album: entry.metadata?.album,
    durationMs: entry.metadata?.durationMs,
    raw: {'assetId': entry.asset.id, 'localQuality': entry.metadata?.quality},
  );

  @override
  Widget build(BuildContext context) {
    if (widget.collectionDetail) return _collectionDetail(context);
    final theme = MiuixTheme.of(context);
    final browser = Material(
      type: MaterialType.transparency,
      child: AlphabeticRail(
        sections: _sections,
        top: 16,
        bottom: 24 + WorkspaceDockInsets.bottomOf(context),
        onSelect: (i) {
          _ensurePage(i);
          _scroll.scrollToIndex(
            i + 1,
            preferPosition: AutoScrollPosition.begin,
          );
        },
        child: BakaPullToRefresh(
          onRefresh: _refresh,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              20,
              widget.pinnedSearch ? 8 : 12,
              20,
              12 + WorkspaceDockInsets.bottomOf(context),
            ),
            itemCount: _itemCount + 2,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.header != null) ...[
                      widget.header!,
                      if (!widget.pinnedSearch) const SizedBox(height: 12),
                    ],
                    Padding(
                      padding: EdgeInsets.symmetric(
                        vertical: widget.pinnedSearch ? 0 : 12,
                      ),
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
                                  : widget.artist ??
                                        _source?.label ??
                                        tr('本地曲目'),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: theme.colors.onSurfaceVariantSummary,
                              ),
                            ),
                          if (_source?.availability ==
                              LocalSourceAvailability.offline)
                            Text(tr('来源离线')),
                          if (_source?.availability ==
                              LocalSourceAvailability.permissionRequired)
                            Text(tr('请重新授予文件访问权限')),
                          if (_loading && !widget.pinnedSearch)
                            Text(tr('正在读取曲目…')),
                          if (_failed) Text(tr('曲目读取失败，请重试。')),
                          if (_syncFailed) Text(tr('同步失败，请检查音乐访问权限后重试')),
                          if (_failed)
                            TextButton(
                              onPressed: () => _load(preserveScroll: true),
                              child: Text(tr('重试')),
                            ),
                          if (_playFailed)
                            Text(
                              tr(
                                _snapshotTooLarge
                                    ? (widget.pinnedSearch
                                          ? '歌曲较多，请缩小搜索范围或选择单曲播放。当前队列保持不变。'
                                          : widget.folder != null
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
                              onPressed: _loading ? null : _playSnapshot,
                            ),
                          if (widget.artist == null &&
                              widget.album == null &&
                              widget.folder == null &&
                              !widget.pinnedSearch)
                            _searchField(context),
                        ],
                      ),
                    ),
                  ],
                );
              }
              if (i == _itemCount + 1) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Column(
                    children: [
                      if (!_loading && !_failed && _itemCount == 0)
                        Text(tr(_query.isEmpty ? '这里还没有歌曲' : '没有找到匹配的歌曲')),
                    ],
                  ),
                );
              }
              return AutoScrollTag(
                key: ValueKey(i),
                controller: _scroll,
                index: i,
                child: _indexedRow(context, i - 1),
              );
            },
          ),
        ),
      ),
    );
    if (!widget.pinnedSearch) return browser;
    final songs = Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: LocalCatalogToolbar(
              count: Text(
                tr('{0} 首歌曲', [_itemCount]),
                key: const ValueKey('local-song-count'),
                style: theme.textStyles.footnote1,
              ),
              search: IconButton(
                key: const ValueKey('local-song-search-toggle'),
                tooltip: tr(_catalogSearch ? '关闭搜索' : '搜索'),
                icon: Icon(
                  _catalogSearch ? Icons.close_rounded : Icons.search_rounded,
                ),
                onPressed: _catalogSearch
                    ? _closeCatalogSearch
                    : () {
                        setState(() => _catalogSearch = true);
                        _focusSearch();
                      },
              ),
              layout: LocalCatalogLayoutMenu(
                category: 'songs',
                value: _catalogLayout,
                onChanged: _changeCatalogLayout,
              ),
              sort: LocalCatalogSortMenu(
                category: 'songs',
                value: _catalogSort,
                onChanged: _changeCatalogSort,
              ),
            ),
          ),
          if (_catalogSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: _searchField(context),
            ),
          Expanded(child: browser),
        ],
      ),
    );
    Widget guardSearchReset(Widget child) =>
        NotificationListener<ScrollNotification>(
          onNotification: (_) => _resettingSearchScroll,
          child: child,
        );
    // TabBarView adds a viewport depth. Listen inside each page so only its
    // primary vertical list reaches the same home-style collapse behavior.
    // The outer listener continues to ignore horizontal swipes and nested lists.
    final behavior = context
        .findAncestorWidgetOfExactType<MiuixScrollBehaviorListener>()
        ?.behavior;
    Widget tabPage(Widget child) => behavior == null
        ? child
        : MiuixScrollBehaviorListener(behavior: behavior, child: child);
    return Column(
      children: [
        if (widget.searchFooter != null) widget.searchFooter!,
        Expanded(
          child: widget.browsePages.isEmpty
              ? guardSearchReset(songs)
              : TabBarView(
                  controller: widget.browseController,
                  children: [
                    _RetainedMusicPage(child: tabPage(guardSearchReset(songs))),
                    for (final page in widget.browsePages) tabPage(page),
                  ],
                ),
        ),
      ],
    );
  }

  void _submitSearch() {
    widget.onSearch?.call();
    _searchTimer?.cancel();
    _load(reset: true, query: _search.text, retainResults: widget.pinnedSearch);
    _searchFocus.unfocus();
  }

  Widget _searchField(BuildContext context) => TextField(
    key: const ValueKey('local-library-search'),
    controller: _search,
    focusNode: _searchFocus,
    onChanged: _onSearchChanged,
    onSubmitted: widget.pinnedSearch ? (_) => _submitSearch() : null,
    textInputAction: TextInputAction.search,
    decoration: musicSearchDecoration(
      context,
      tr(
        widget.allSources
            ? '搜索歌曲、歌手、专辑'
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
            tooltip: tr('搜索'),
            icon: const Icon(Icons.arrow_forward_rounded, size: 21),
            onPressed: _loading ? null : _submitSearch,
          ),
        ],
      ),
    ),
  );

  Track _collectionTrack(LocalMetadataEntry entry) => Track(
    providerId: Track.localProviderId,
    id: entry.asset.trackId,
    title: entry.metadata?.title ?? tr('未读取标题'),
    artists: entry.metadata?.artists ?? const [],
    album: entry.metadata?.album,
    durationMs: entry.metadata?.durationMs,
    raw: {'assetId': entry.asset.id, 'localQuality': entry.metadata?.quality},
  );

  Track _indexedCollectionTrack(Map<String, dynamic> item) {
    final entry = _cache[item['assetId']];
    if (entry != null) return _collectionTrack(entry);
    return Track(
      providerId: Track.localProviderId,
      id: item['trackId'],
      title: item['title'] as String,
      raw: {'assetId': item['assetId']},
    );
  }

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
    final detailView = _detailTrackView.update(
      entries: _index ?? _rows,
      revision: (_request, _detailMetadataRevision),
      locale: activeLanguage,
      query: _index == null ? query : '',
    );
    final rows = _index == null
        ? detailView.visibleEntries.cast<LocalMetadataEntry>()
        : query.isEmpty
        ? _rows
        : _rows
              .where(
                (entry) =>
                    collectionTrackMatches(_collectionTrack(entry), query),
              )
              .toList();
    final tracks = _selectionTracks ?? detailView.visibleTracks;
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
        sort: 'title',
        alphabeticSections: _sections,
        onAlphabeticSelect: (i) {
          _ensurePage(i);
          _scroll.scrollToIndex(i, preferPosition: AutoScrollPosition.begin);
        },
        count: _index?.length ?? count,
        loadedCount: _index == null ? _rows.length : _cache.length,
        playCount: count,
        selecting: _selecting,
        selectedCount: _selectedTrackIds.length,
        selectionBusy: _selectionBusy,
        selectionLimited: _index == null && !_legacyEnd,
        allSelected:
            tracks.isNotEmpty && _selectedTrackIds.length == tracks.length,
        onSelectionStart: () => _startSelection(tracks),
        onSelectionDone: _doneSelection,
        onSelectAll: () => setState(() {
          if (_selectionBusy || !_selecting) return;
          _selectionAnchor = null;
          final ids = tracks.map((t) => t.id as String).toSet();
          if (_selectedTrackIds.containsAll(ids)) {
            _selectedTrackIds.clear();
          } else {
            _selectedTrackIds.addAll(ids);
          }
        }),
        onBatchRemove: _favoritesOnly ? _removeSelectedFavorites : null,
        batchRemoveLabel: '取消喜欢',
        itemCount: tracks.length,
        tracks: tracks,
        currentTrack: PlayerService.instance.currentTrack,
        closeButton: embedded,
        bottomClearance: embedded ? 16 : 80,
        showDownload: false,
        onBack: () => Navigator.of(context).pop(),
        onRefresh: _selecting ? () {} : _refresh,
        onSearch: _selecting
            ? null
            : () => setState(() => _detailSearch = !_detailSearch),
        onPlay:
            _selecting || _loading || count == 0 || widget.onPlayQueue == null
            ? null
            : _playSnapshot,
        filter: !_detailSearch
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: TextField(
                  key: const ValueKey('local-library-search'),
                  enabled: !_selecting,
                  controller: _search,
                  decoration: musicSearchDecoration(context, tr('在此列表中搜索')),
                  onChanged: (value) {
                    if (_index != null || widget.source == null) {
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
        itemBuilder: (context, index) => _selecting
            ? MusicTrackTile(
                key: ValueKey(('selected-local', tracks[index].id)),
                track: tracks[index],
                onTap: null,
                selecting: true,
                selectionEnabled: !_selectionBusy,
                selected: _selectedTrackIds.contains(tracks[index].id),
                onToggleSelected: () => _toggleTrack(tracks[index]),
                onSelectRange: () => _selectRange(tracks[index]),
                leading: _selectionArtwork(tracks[index]),
              )
            : _index == null
            ? _trackRow(
                context,
                rows[index],
                onLongPress: _loading || widget.onSelectTrack != null
                    ? null
                    : () => _startSelection(tracks, tracks[index]),
              )
            : _indexedRow(
                context,
                index,
                onLongPress: _loading || widget.onSelectTrack != null
                    ? null
                    : () => _startSelection(tracks, tracks[index]),
              ),
        footer: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              if (_loading) const CircularProgressIndicator(),
              if (_failed) Text(tr('曲目读取失败，请重试。')),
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
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selectionArtwork(Track track) {
    final entry =
        _cache[track.raw['assetId']] ??
        _rows.where((e) => e.asset.id == track.raw['assetId']).firstOrNull;
    return entry == null
        ? const Icon(Icons.music_note_rounded, size: 50)
        : LocalTrackArtwork(library: widget.library, entry: entry);
  }

  final _actionBusy = <String>{};
  Future<void> _openActions(LocalMetadataEntry entry) async {
    final owner = _ownerRevision;
    final library = widget.library;
    if (!_actionBusy.add(entry.asset.trackId)) return;
    setState(() {});
    try {
      await showTrackActions(
        context,
        _collectionTrack(entry),
        localLibrary: library,
        onRemove: _favoritesOnly
            ? () => library.setFavorite(
                trackId: entry.asset.trackId,
                assetId: entry.asset.id,
                favorite: false,
              )
            : null,
        onFeedback: (message) {
          if (mounted &&
              owner == _ownerRevision &&
              identical(widget.library, library)) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(message)));
          }
        },
      );
      if (mounted && owner == _ownerRevision) await _scheduleReload();
    } finally {
      _actionBusy.remove(entry.asset.trackId);
      if (mounted) setState(() {});
    }
  }

  Widget _trackRow(
    BuildContext context,
    LocalMetadataEntry entry, {
    VoidCallback? onLongPress,
    int? position,
  }) {
    final compact = widget.pinnedSearch && _catalogLayout == 'compact';
    final source = widget.source == null
        ? _sources[entry.asset.sourceId]
        : _source;
    final playable =
        !(widget.pinnedSearch && (_loading || _failed)) &&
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
      compact: compact,
      onLongPress: onLongPress,
      track: _collectionTrack(entry),
      selected: widget.selectedAssetIds.contains(entry.asset.id),
      onTap: widget.onSelectTrack != null
          ? () => widget.onSelectTrack!(entry)
          : playable
          ? () => _play(entry)
          : null,
      leading: compact && widget.onSelectTrack == null
          ? SizedBox(
              width: 32,
              height: 40,
              child: Center(
                child: Text(
                  position?.toString() ?? '♪',
                  style: MiuixTheme.of(context).textStyles.footnote1.copyWith(
                    color: MiuixTheme.of(context)
                        .colors
                        .onSurfaceVariantSummary,
                  ),
                ),
              ),
            )
          : widget.onSelectTrack != null
          ? LocalTrackArtwork(
              library: widget.library,
              entry: entry,
              enabled:
                  source?.availability == LocalSourceAvailability.available,
            )
          : IconButton(
              tooltip: tr('播放'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 50, minHeight: 50),
              onPressed: playable ? () => _play(entry) : null,
              icon: Opacity(
                opacity: playable ? 1 : .4,
                child: LocalTrackArtwork(
                  library: widget.library,
                  entry: entry,
                  enabled:
                      source?.availability == LocalSourceAvailability.available,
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
      trailing: widget.onSelectTrack != null
          ? Checkbox(
              value: widget.selectedAssetIds.contains(entry.asset.id),
              onChanged: (_) => widget.onSelectTrack!(entry),
            )
          : IconButton(
              key: ValueKey('local-favorite-${entry.asset.trackId}'),
              tooltip: tr('歌曲选项'),
              onPressed:
                  _actionBusy.contains(entry.asset.trackId) ||
                      (widget.pinnedSearch && (_loading || _failed))
                  ? null
                  : () => _openActions(entry),
              icon: const Icon(Icons.more_vert_rounded, size: 21),
            ),
    );
  }
}

/// Keep the lazy song viewport and its scroll position when browsing categories.
class _RetainedMusicPage extends StatefulWidget {
  const _RetainedMusicPage({required this.child});
  final Widget child;
  @override
  State<_RetainedMusicPage> createState() => _RetainedMusicPageState();
}

class _RetainedMusicPageState extends State<_RetainedMusicPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
