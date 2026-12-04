import '../../widgets/batch_selection.dart';
import '../../widgets/baka_category_tab.dart';
import '../../widgets/collection_list_rail.dart';

import 'package:flutter_miuix/miuix.dart'
    show MiuixPopupScope, MiuixPopupHost, MiuixTextButton, MiuixButton;
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:scroll_to_index/scroll_to_index.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../widgets/current_track_locator.dart';
import '../../widgets/floating_player.dart';

import '../../widgets/baka_menu.dart';

import '../../data/model/models.dart';
import '../../player/artwork_network.dart';
import '../../player/collection_cover.dart';
import '../../services/library_service.dart';
import '../../services/collection_sort_preferences.dart';
import '../../services/player_service.dart';
import '../../services/plugin_discovery.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../rust/bridge.dart';
import '../../rust/collection_order.dart';
import '../../ui/adaptive/adaptive_layout.dart';
import '../../ui/adaptive/adaptive_detail_workspace.dart';
import '../../ui/adaptive/adaptive_sheet.dart';
import '../../ui/adaptive/adaptive_dialog.dart';
import '../../widgets/music_track_tile.dart';
import '../../widgets/selection_toolbar.dart';
import '../../widgets/track_artwork.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/batch_download_sheet.dart';
import '../local_music/local_playback_intent.dart';
import 'collection_track_filter.dart';
import 'collection_header_metrics.dart';

export 'collection_track_filter.dart' show collectionTrackMatches;

typedef LocalCollectionLoader = Future<List<Track>> Function();

class CollectionPage extends StatefulWidget {
  const CollectionPage({
    super.key,
    required this.entity,
    this.localLoader,
    this.localRevision,
    this.allowSave = false,
    this.removeTrack,
    this.onTracksChanged,
    this.removeTrackLabel = '从歌单移除',
    this.initialArtwork,
  });
  final MusicEntity entity;
  final LocalCollectionLoader? localLoader;
  final Listenable? localRevision;

  /// Allow saving a transient imported snapshot, not an existing library list.
  final bool allowSave;
  final Future<void> Function(Track)? removeTrack;
  final Future<void> Function()? onTracksChanged;
  final String removeTrackLabel;

  /// Prewarmed automatic cover while the first member order is being restored.
  /// This is a seed, never an explicit cover override.
  final String? initialArtwork;
  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  List<Track>? _selectionTracks;
  BatchSelectionIndex<String>? _selectionIndex;
  final _selectedIds = <String>{};
  String? _selectionAnchor;
  bool _rangeSelecting = true;
  bool _selectionBusy = false;
  int _selectionEpoch = 0;
  bool Function()? _selectionIntentCurrent;
  bool get _selecting => _selectionTracks != null;
  List<Track> get _displayTracks => _selectionTracks ?? _visible;

  void _startSelection([Track? initialTrack]) {
    if (_loading || _ordering || _showAlbums || _editingOrder) return;
    _debounce?.cancel();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selectionEpoch++;
      _selectionIntentCurrent = LocalPlaybackIntent.capture(context);
      _selectionTracks = List.unmodifiable(_visible);
      _selectionIndex = BatchSelectionIndex(
        _selectionTracks!.map(NativeCollectionOrder.identity),
      );
      _selectedIds.clear();
      if (initialTrack != null) {
        _selectedIds.add(NativeCollectionOrder.identity(initialTrack));
      }
      _selectionAnchor = null;
    });
  }

  void _retireSelection() {
    _selectionEpoch++;
    _selectionTracks = null;
    _selectionIndex = null;
    _selectedIds.clear();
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
      _selectedIds.clear();
      _selectionAnchor = null;
    });
  }

  void _toggleSelected(Track track) {
    if (_selectionBusy || !_selecting) return;
    final id = NativeCollectionOrder.identity(track);
    setState(() {
      if (!_selectedIds.add(id)) _selectedIds.remove(id);
    });
  }

  void _selectRange(Track track) {
    if (_selectionBusy || !_selecting) return;
    final index = _selectionIndex!;
    final id = NativeCollectionOrder.identity(track);
    final target = index.indexOf(id);
    if (target < 0) return;
    final anchor = _selectionAnchor == null
        ? -1
        : index.indexOf(_selectionAnchor!);
    final start = anchor < 0 ? target : anchor;
    setState(() {
      if (anchor < 0) {
        _rangeSelecting = !_selectedIds.contains(id);
      }
      for (
        var i = start < target ? start : target;
        i <= (start > target ? start : target);
        i++
      ) {
        final id = index.keys[i];
        if (_rangeSelecting) {
          _selectedIds.add(id);
        } else {
          _selectedIds.remove(id);
        }
      }
      _selectionAnchor = anchor < 0 ? id : null;
    });
  }

  Future<void> _removeSelection() async {
    final remove = widget.removeTrack;
    if (remove == null || _selectionBusy || !_selecting) return;
    final epoch = _selectionEpoch;
    final request = _requests?.capture();
    if (_requests != null && request == null) return;
    final selected = _displayTracks
        .where((t) => _selectedIds.contains(NativeCollectionOrder.identity(t)))
        .toList();
    setState(() => _selectionBusy = true);
    var failures = 0;
    final removedIds = <String>{};
    try {
      for (final track in selected) {
        if (!mounted ||
            epoch != _selectionEpoch ||
            !TickerMode.valuesOf(context).enabled ||
            _selectionIntentCurrent?.call() == false ||
            request?.current == false ||
            ModalRoute.of(context)?.isCurrent == false) {
          return;
        }
        try {
          await remove(track);
          if (!mounted ||
              epoch != _selectionEpoch ||
              !TickerMode.valuesOf(context).enabled ||
              _selectionIntentCurrent?.call() == false ||
              request?.current == false) {
            return;
          }
          setState(() {
            final id = NativeCollectionOrder.identity(track);
            _selectedIds.remove(id);
            removedIds.add(id);
          });
        } catch (_) {
          failures++;
        }
      }
      if (!mounted ||
          epoch != _selectionEpoch ||
          !TickerMode.valuesOf(context).enabled ||
          _selectionIntentCurrent?.call() == false ||
          request?.current == false) {
        return;
      }
      setState(() {
        _selectionTracks = _selectionTracks!
            .where(
              (track) =>
                  !removedIds.contains(NativeCollectionOrder.identity(track)),
            )
            .toList();
        _selectionIndex = BatchSelectionIndex(
          _selectionTracks!.map(NativeCollectionOrder.identity),
        );
      });
      await _load(reset: true);
      if (!mounted ||
          epoch != _selectionEpoch ||
          !TickerMode.valuesOf(context).enabled ||
          _selectionIntentCurrent?.call() == false ||
          request?.current == false) {
        return;
      }
      final succeeded = selected.length - failures;
      if (succeeded > 0) {
        await _notifyTracksChanged();
        if (!mounted ||
            epoch != _selectionEpoch ||
            !TickerMode.valuesOf(context).enabled ||
            _selectionIntentCurrent?.call() == false ||
            request?.current == false) {
          return;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failures > 0
                ? tr('已处理 {0} 首，{1} 首未能移除，请重试', [succeeded, failures])
                : tr('已处理 {0} 首歌曲', [succeeded]),
          ),
        ),
      );
      if (failures == 0) {
        _selectionBusy = false;
        _doneSelection();
      }
    } finally {
      if (mounted && epoch == _selectionEpoch) {
        setState(() => _selectionBusy = false);
      }
    }
  }

  static const _synchronousOrderLimit = 256;

  Future<void> _notifyTracksChanged() async {
    if (!mounted ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    try {
      await widget.onTracksChanged?.call();
    } catch (error) {
      debugPrint('[Collection] parent refresh failed: $error');
    }
  }

  late MusicEntity _entity = widget.entity;
  late final MusicEntity _requestEntity = widget.entity;
  String? _cursor, _albumCursor;
  late final _scroll = AutoScrollController(
    suggestedRowHeight: 80,
    viewportBoundaryGetter: () => Rect.fromLTRB(
      0,
      MediaQuery.paddingOf(context).top + kToolbarHeight,
      0,
      0,
    ),
  );
  final _filter = TextEditingController();
  final _trackFilter = CollectionTrackFilter();
  final List<Track> _tracks = [];
  List<Track> _visible = [];
  Map<String, int> _alphabeticSections = {};
  int _alphabeticRequest = 0;
  final _keys = <(String, Object?)>{};
  bool _loading = false, _end = false, _search = false;
  int _generation = 0;
  String? _error;
  String _sort = 'default';
  bool _sortSelected = false;
  bool _editingOrder = false;
  List<String> _customOrder = [];
  List<Track>? _customTracks;
  bool _ordering = false;
  Future<void> _orderSave = Future.value();
  SharedPreferences? _preferences;
  late final String? _sortKey = widget.entity.id == null
      ? null
      : collectionSortKey(
          local: widget.localLoader != null,
          ownerId: widget.entity.providerId,
          kind: widget.entity.kind,
          id: widget.entity.id!,
        );
  Timer? _debounce;
  bool _showAlbums = false, _albumsLoading = false, _albumsEnd = false;
  int _albumPage = 0, _albumGeneration = 0;
  int? _albumCount;
  int? _songCount;
  int? get _songTotal => _songCount ?? _entity.artistSongCount;
  String? _albumError;
  final _albums = <MusicEntity>[];
  final _albumKeys = <Object?>{};
  double _songOffset = 0, _albumOffset = 0;
  WorkspacePageRequests? _requests;
  ValueListenable<int>? _catalogRevision;
  bool _initialized = false;
  bool _artistDetailsLoaded = false, _artistDetailsLoading = false;
  int _artistDetailsGeneration = 0;
  bool _tracksResetPending = false, _albumsResetPending = false;
  final _visitedCursors = <String>{}, _visitedAlbumCursors = <String>{};

  void _mergePageEntity(MusicEntity updated) {
    // Page adapters retain the original request fields. Merge only enrichment,
    // so a later page cannot restore an old avatar over a hydrated header.
    _entity = _entity.merged({
      for (final entry in updated.raw.entries)
        if (_requestEntity.raw[entry.key] != entry.value)
          entry.key: entry.value,
    });
  }

  Future<void> _loadArtistDetails({
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (widget.localLoader != null ||
        _entity.kind != SearchKind.artist ||
        !PluginDiscovery(RustBridge.instance)
            .supports(_entity.providerId, 'entities.get') ||
        (cachePolicy != CachePolicy.refresh &&
            (_artistDetailsLoaded || _artistDetailsLoading))) {
      return;
    }
    final request = _requests?.capture();
    if (_requests != null && request == null) return;
    final generation = ++_artistDetailsGeneration;
    _artistDetailsLoading = true;
    try {
      final permit = await request?.permit();
      if (!mounted ||
          request?.current == false ||
          generation != _artistDetailsGeneration) {
        return;
      }
      final updated = await PluginDiscovery(RustBridge.instance).artistDetails(
        _requestEntity,
        workspacePermit: permit,
        cachePolicy: cachePolicy,
      );
      if (!mounted ||
          request?.current == false ||
          generation != _artistDetailsGeneration) {
        return;
      }
      setState(() {
        _mergePageEntity(updated);
        _artistDetailsLoaded = true;
      });
    } catch (_) {
      // The seed and independently loaded collection remain usable offline.
    } finally {
      if (generation == _artistDetailsGeneration) _artistDetailsLoading = false;
    }
  }

  Future<void> _loadAlbums({
    bool reset = false,
    CachePolicy cachePolicy = CachePolicy.preferCache,
  }) async {
    if (_albumsLoading && !reset) return;
    final request = _requests?.capture();
    if (_requests != null && request == null) return;
    final generation = reset ? ++_albumGeneration : _albumGeneration;
    if (reset) _albumsResetPending = true;
    final replace = _albumsResetPending;
    final cursor = replace ? null : _albumCursor;
    setState(() {
      _albumsLoading = true;
      _albumError = null;
    });
    try {
      final permit = await request?.permit();
      if (!mounted ||
          request?.current == false ||
          generation != _albumGeneration) {
        return;
      }
      final (
        items,
        end,
        updated,
        nextCursor,
      ) = await PluginDiscovery(RustBridge.instance).artistAlbums(
        _requestEntity,
        cursor,
        workspacePermit: permit,
        cachePolicy: cachePolicy,
      );
      if (!mounted ||
          request?.current == false ||
          generation != _albumGeneration) {
        return;
      }
      if (replace) {
        _albumPage = 0;
        _albums.clear();
        _albumKeys.clear();
        _visitedAlbumCursors.clear();
        _albumsResetPending = false;
      }
      if (cursor != null) _visitedAlbumCursors.add(cursor);
      for (final item in items) {
        if (item.id == null || _albumKeys.add(item.id)) _albums.add(item);
      }
      _albumPage++;
      _albumCursor = nextCursor;
      _mergePageEntity(updated);
      if (updated.albumCount != null) _albumCount = updated.albumCount;
      _songCount ??= updated.artistSongCount;
      _albumsEnd =
          end ||
          (nextCursor != null && _visitedAlbumCursors.contains(nextCursor));
    } catch (e) {
      if (mounted &&
          request?.current != false &&
          generation == _albumGeneration) {
        _albumError = '$e';
      }
    } finally {
      if (mounted &&
          request?.current != false &&
          generation == _albumGeneration) {
        setState(() => _albumsLoading = false);
      }
    }
  }

  Future<void> _refresh() async {
    if (widget.localLoader != null) return _load(reset: true);
    _artistDetailsLoaded = false;
    await Future.wait([
      _load(reset: true, cachePolicy: CachePolicy.refresh),
      if (_entity.kind == SearchKind.artist) ...[
        _loadAlbums(reset: true, cachePolicy: CachePolicy.refresh),
        _loadArtistDetails(cachePolicy: CachePolicy.refresh),
      ],
    ]);
  }

  void _selectAlbums(bool albums) {
    if (_showAlbums == albums) return;
    if (_scroll.hasClients) {
      if (_showAlbums) {
        _albumOffset = _scroll.offset;
      } else {
        _songOffset = _scroll.offset;
      }
    }
    setState(() {
      _showAlbums = albums;
      _editingOrder = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(
        (albums ? _albumOffset : _songOffset).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
      );
    });
    if (albums && _albumPage == 0 && !_albumsLoading) unawaited(_loadAlbums());
  }

  Widget _albumTile(BuildContext context, int index) {
    final album = _albums[index];
    return Material(
      color: Colors.transparent,
      child: ListTile(
        leading: TrackArtwork(url: album.artwork, size: 56, radius: 10),
        title: Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          album.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.push(
          context,
          AdaptivePageRoute<void>(
            builder: (_) => CollectionPage(entity: album),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    if (RustBridge.isReady) {
      _catalogRevision = RustBridge.instance.catalogRevision
        ..addListener(_pluginMetadataChanged);
    }
    if (widget.localLoader == null) {
      _requests = WorkspacePageRequests(
        bridge: RustBridge.instance,
        runtime: WorkspaceApplication.current?.runtime,
        onChanged: _workspaceChanged,
      );
    }
    _scroll.addListener(_onScroll);
    widget.localRevision?.addListener(_refreshLocal);
    unawaited(_initialize());
  }

  void _pluginMetadataChanged() {
    // Refresh presentation only; loaded tracks, pagination and scroll stay put.
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(CollectionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectionIntentCurrent?.call() == false ||
        oldWidget.entity.providerId != widget.entity.providerId ||
        oldWidget.entity.id != widget.entity.id) {
      _retireSelection();
    }
    if (oldWidget.localRevision != widget.localRevision) {
      oldWidget.localRevision?.removeListener(_refreshLocal);
      widget.localRevision?.addListener(_refreshLocal);
    }
    if (widget.localLoader != null &&
        widget.entity.id == oldWidget.entity.id &&
        widget.entity.providerId == oldWidget.entity.providerId) {
      // Master-side rename/count changes update metadata, not the loaded list,
      // filter, sort or reading anchor.
      _entity = widget.entity;
    }
  }

  void _workspaceChanged(bool active) {
    _selectionEpoch++;
    _selectionTracks = null;
    _selectionIndex = null;
    _selectedIds.clear();
    _selectionAnchor = null;
    _selectionBusy = false;
    _generation++;
    _albumGeneration++;
    _artistDetailsGeneration++;
    _debounce?.cancel();
    _artistDetailsLoaded = false;
    _artistDetailsLoading = false;
    _tracksResetPending = true;
    _albumsResetPending = true;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _albumsLoading = false;
      _albumPage = 0;
      _cursor = null;
      _albumCursor = null;
      _end = false;
      _albumsEnd = false;
      _reindex();
    });
    if (!active) return;
    unawaited(_loadArtistDetails());
    if (!_initialized) {
      unawaited(_initialize());
    } else {
      unawaited(_load());
      if (_showAlbums) unawaited(_loadAlbums());
    }
  }

  Future<void> _initialize() async {
    final request = _requests?.capture();
    if (_requests != null && request == null) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted || request?.current == false) return;
      _preferences = preferences;
      if (_sortKey != null) {
        await migrateCollectionSortPreference(
          preferences,
          local: widget.localLoader != null,
          ownerId: widget.entity.providerId,
          kind: widget.entity.kind,
          id: widget.entity.id!,
        );
        if (!mounted || request?.current == false) return;
        _customOrder = preferences.getStringList('$_sortKey.custom') ?? [];
      }
      final saved = _sortKey == null ? null : preferences.getString(_sortKey);
      if (!_sortSelected &&
          const {
            'default',
            'title',
            'artist',
            'reverse',
            'custom',
          }.contains(saved)) {
        _sort = saved!;
      }
    } catch (error) {
      debugPrint('[Collection] restore sort failed: $error');
    }
    if (mounted && request?.current != false) {
      _initialized = true;
      unawaited(_loadArtistDetails());
      await _load(request: request);
    }
  }

  Future<void> _selectSort(String value) async {
    setState(() {
      _sortSelected = true;
      _sort = value;
      _editingOrder = value == 'custom';
      _reindex();
    });
    if ((value == 'title' || value == 'artist') && !_loading && !_end) {
      // Pagination can outlive this selection or even this page. Save the
      // user's choice now, without a late response overwriting a newer one.
      unawaited(_load());
    }
    if (_sortKey == null) return;
    try {
      final preferences = _preferences ??=
          await SharedPreferences.getInstance();
      if (!await preferences.setString(_sortKey, value)) {
        throw StateError('Failed to persist collection sort');
      }
    } catch (error) {
      debugPrint('[Collection] save sort failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("排序方式保存失败，请重试"))));
      }
    }
  }

  void _onScroll() {
    if (_selecting) return;
    if (_scroll.isAutoScrolling) return;
    if (_showAlbums) {
      if (_scroll.position.extentAfter < 600 &&
          !_albumsLoading &&
          !_albumsEnd &&
          _albumError == null) {
        unawaited(_loadAlbums());
      }
      return;
    }
    if (_scroll.position.extentAfter < 600 &&
        !_loading &&
        !_end &&
        _error == null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _catalogRevision?.removeListener(_pluginMetadataChanged);
    widget.localRevision?.removeListener(_refreshLocal);
    _generation++;
    _albumGeneration++;
    _requests?.dispose();
    _debounce?.cancel();
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _refreshLocal() async {
    if (widget.localLoader == null) return;
    final generation = ++_generation;
    try {
      final tracks = await widget.localLoader!();
      if (!mounted || generation != _generation) return;
      setState(() {
        _tracks
          ..clear()
          ..addAll(tracks);
        _customTracks = null;
        _keys
          ..clear()
          ..addAll(tracks.map((t) => (t.providerId, t.id)));
        _loading = false;
        _end = true;
        _error = null;
        _reindex();
      });
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _error = error.toString();
        });
      }
    }
  }

  Future<void> _load({
    bool reset = false,
    CachePolicy cachePolicy = CachePolicy.preferCache,
    WorkspacePageRequest? request,
  }) async {
    if (_loading && !reset) return;
    request ??= _requests?.capture();
    if (_requests != null && (request == null || !request.current)) return;
    final generation = reset ? ++_generation : _generation;
    if (reset) _tracksResetPending = true;
    final replace = _tracksResetPending;
    final cursor = replace ? null : _cursor;
    setState(() {
      _loading = true;
      _error = null;
      if (replace) {
        _alphabeticRequest++;
        _ordering = false;
      }
    });
    try {
      late List<Track> items;
      late bool end;
      if (widget.localLoader != null) {
        items = await widget.localLoader!();
        end = true;
      } else {
        final entity = _requestEntity;
        final permit = await request?.permit();
        if (!mounted ||
            request?.current == false ||
            generation != _generation) {
          return;
        }
        final result = await PluginDiscovery(RustBridge.instance).collection(
          entity,
          cursor,
          workspacePermit: permit,
          cachePolicy: cachePolicy,
        );
        if (!mounted ||
            request?.current == false ||
            generation != _generation) {
          return;
        }
        _mergePageEntity(result.$1);
        if (_entity.kind == SearchKind.artist &&
            _entity.artistSongCount != null) {
          _songCount = _entity.artistSongCount;
        }
        items = result.$2;
        end = result.$3;
        _cursor = result.$4;
      }
      if (!mounted || request?.current == false || generation != _generation) {
        return;
      }
      if (replace) {
        _tracks.clear();
        _customTracks = null;
        _keys.clear();
        _visitedCursors.clear();
        _tracksResetPending = false;
      }
      if (cursor != null) _visitedCursors.add(cursor);
      var added = 0;
      for (final track in items) {
        if (_keys.add((track.providerId, track.id))) {
          _tracks.add(track);
          added++;
        }
      }
      _end = end || (_cursor != null && _visitedCursors.contains(_cursor));
      if (added > 0) _customTracks = null;
      _reindex();
    } catch (e) {
      if (mounted && request?.current != false && generation == _generation) {
        _error = e.toString();
      }
    } finally {
      if (mounted && request?.current != false && generation == _generation) {
        setState(() => _loading = false);
        if ((_sort == 'title' || _sort == 'artist') &&
            !_end &&
            _error == null &&
            _tracks.length < 50000) {
          unawaited(_load());
        }
      }
    }
  }

  void _reindex() {
    var ordered = _tracks;
    final alphaRequest = ++_alphabeticRequest;
    final query = _filter.text.trim().toLowerCase();
    _alphabeticSections = {};
    _ordering = false;
    final needsCustomOrder =
        _sort == 'custom' ||
        (_entity.kind == SearchKind.sheet &&
            _entity.artwork?.trim().isNotEmpty != true &&
            _customOrder.isNotEmpty);
    if (needsCustomOrder &&
        _customTracks == null &&
        (_tracks.length > _synchronousOrderLimit ||
            _customOrder.length > _synchronousOrderLimit)) {
      final snapshot = List<Track>.of(_tracks);
      _ordering = true;
      unawaited(() async {
        try {
          final result = await NativeCollectionOrder.resolveAsync(
            _customOrder,
            snapshot,
          );
          if (!mounted || alphaRequest != _alphabeticRequest) return;
          setState(() {
            _ordering = false;
            _customOrder = result.order;
            _customTracks = result.tracks;
            _reindex();
          });
        } catch (error) {
          if (!mounted || alphaRequest != _alphabeticRequest) return;
          debugPrint('[Collection] restore custom order failed: $error');
          setState(() {
            _ordering = false;
            _visible = _trackFilter.filter(snapshot, query);
          });
        }
      }());
      return;
    }
    if (needsCustomOrder && _customTracks == null) {
      final result = NativeCollectionOrder.resolve(_customOrder, _tracks);
      _customOrder = result.order;
      _customTracks = result.tracks;
    }
    if (_sort == 'custom') ordered = _customTracks!;
    _visible = _trackFilter.filter(ordered, query);
    if (_sort == 'title' || _sort == 'artist') {
      final visible = List<Track>.of(_visible);
      unawaited(() async {
        try {
          final result = await NativeCollectionOrder.alphabetic(
            visible
                .map((t) => _sort == 'artist' ? t.artists.join(' / ') : t.title)
                .toList(),
          );
          if (mounted && alphaRequest == _alphabeticRequest) {
            setState(() {
              _visible = [for (final i in result.indices) visible[i]];
              _alphabeticSections = _end ? result.sections : {};
            });
          }
        } catch (_) {
          /* Keep the collection usable when ordering fails. */
        }
      }());
    }

    if (_sort == 'reverse') _visible = _visible.reversed.toList();
  }

  String? get _collectionArtwork {
    final explicit = _entity.artwork;
    if (explicit?.trim().isNotEmpty == true) return explicit!.trim();
    if (_entity.kind != SearchKind.sheet) {
      return widget.localLoader == null && _entity.kind == SearchKind.artist
          ? null
          : _tracks.firstOrNull?.artwork;
    }
    // Cover identity follows the saved member order, independently of the
    // current display sort or search. Reuse the native order resolved above.
    if ((_tracks.isEmpty && !_end) || (_ordering && _customTracks == null)) {
      return widget.initialArtwork;
    }
    for (final track in _customTracks ?? _tracks) {
      final artwork = track.artwork?.trim();
      if (artwork?.isNotEmpty == true) {
        return artwork;
      }
    }
    return null;
  }

  Future<List<Track>> _downloadTracks(bool Function() cancelled) async {
    if (widget.localLoader != null) return widget.localLoader!();
    // Independent pagination: filtering, refresh and scrolling on the page do
    // not change the batch snapshot. Dismissal stops subsequent plugin calls.
    final request = _requests?.capture();
    if (_requests != null && request == null) return [];
    final permit = await request?.permit();
    if (!mounted || request?.current == false || cancelled()) return [];
    final entity = _requestEntity;
    final tracks = <Track>[];
    final keys = <(String, Object?)>{};
    final cursors = <String>{};
    String? cursor;
    for (var page = 0; page < 10000 && !cancelled(); page++) {
      final result = await PluginDiscovery(RustBridge.instance)
          .collection(entity, cursor, workspacePermit: permit);
      if (!mounted || request?.current == false || cancelled()) return [];
      for (final track in result.$2) {
        if (keys.add((track.providerId, track.id))) tracks.add(track);
      }
      cursor = result.$4;
      if (cursor == null) return tracks;
      if (!cursors.add(cursor)) {
        throw const FormatException('Provider cursor cycle');
      }
    }
    if (!cancelled()) throw StateError('Collection exceeds import page limit');
    return [];
  }

  void _reorder(int oldIndex, int newIndex) {
    if (!_editingOrder ||
        _ordering ||
        _sort != 'custom' ||
        oldIndex == newIndex) {
      return;
    }
    try {
      final result = NativeCollectionOrder.resolve(
        _customOrder,
        _tracks,
        visible: _visible,
        oldIndex: oldIndex,
        newIndex: newIndex,
      );
      setState(() {
        _customOrder = result.order;
        _customTracks = result.tracks;
        _reindex();
      });
      final snapshot = List<String>.of(_customOrder);
      // Serialize saves so rapid successive drops cannot overwrite newer order.
      _orderSave = _orderSave.then((_) => _persistOrder(snapshot));
    } catch (error) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr("歌曲排序失败：{0}", [error]))));
    }
  }

  Future<void> _persistOrder(List<String> order) async {
    if (_sortKey == null) return;
    try {
      final preferences = _preferences ??=
          await SharedPreferences.getInstance();
      if (!await preferences.setStringList('$_sortKey.custom', order)) {
        throw StateError('Failed to persist collection order');
      }
    } catch (error) {
      debugPrint('[Collection] save custom order failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tr("自定义顺序保存失败，请重新拖拽重试"))));
      }
    }
  }

  Future<void> _play(int index, {bool playAll = false}) async {
    try {
      if (playAll) {
        await PlayerService.instance.playQueue(_visible, startIndex: index);
      } else {
        await PlayerService.instance.playFromList(_visible, startIndex: index);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  bool _saving = false;

  Future<void> _save() async {
    if (_tracks.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      if (widget.allowSave && _entity.raw['isImported'] == true) {
        await LibraryService.instance.saveImportedPlaylist(_entity.raw);
      } else {
        final id = await LibraryService.instance.createPlaylist(_entity.title);
        await LibraryService.instance.addTracksToPlaylist(id, _tracks);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr("已保存 {0} 首已加载歌曲", [_tracks.length]))),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final embedded = DetailPaneScope.embeddedOf(context);
    return CollectionPageFrame(
      child: CollectionView(
        bottomClearance: embedded ? 16 : 80,
        closeButton: embedded,
        controller: _scroll,
        title: _entity.title,
        subtitle:
            _entity.providerId == Track.localProviderId &&
                _entity.id == 'local-history'
            ? tr('最近听过的歌曲')
            : '${_entity.subtitle} · ${_entity.kind.label}',
        description: _entity.description,
        artwork: _collectionArtwork,
        previewArtwork: _requestEntity.artwork,
        count: _showAlbums
            ? _albumCount ?? _entity.albumCount ?? _albums.length
            : (_entity.kind == SearchKind.artist
                      ? _songTotal
                      : _entity.trackCount) ??
                  _tracks.length,
        countKnown:
            widget.localLoader != null ||
            _entity.kind != SearchKind.artist ||
            (_showAlbums ? _albumCount ?? _entity.albumCount : _songTotal) !=
                null,
        albumMode: _showAlbums,
        sectionHeader:
            _entity.kind == SearchKind.artist && widget.localLoader == null
            ? Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    BakaCategoryTab(
                      key: const ValueKey('artist-tab-songs'),
                      label: Text(tr("歌曲")),
                      selected: !_showAlbums,
                      onSelected: (_) {
                        if (!_showAlbums) return;
                        if (_selecting) _doneSelection();
                        _selectAlbums(false);
                      },
                    ),
                    BakaCategoryTab(
                      key: const ValueKey('artist-tab-albums'),
                      label: Text(tr("专辑")),
                      selected: _showAlbums,
                      onSelected: (_) {
                        if (_showAlbums) return;
                        if (_selecting) _doneSelection();
                        _selectAlbums(true);
                      },
                    ),
                  ],
                ),
              )
            : null,
        loadedCount: _tracks.length,
        onBack: () => Navigator.pop(context),
        onRefresh: _selecting ? () {} : _refresh,
        onSearch: _showAlbums || _selecting
            ? null
            : () => setState(() => _search = !_search),
        onPlay: _visible.isEmpty || _selecting
            ? null
            : () => _play(0, playAll: true),
        downloadLoader: _downloadTracks,
        onSave:
            !_showAlbums &&
                (widget.localLoader == null || widget.allowSave) &&
                !_saving &&
                _tracks.isNotEmpty
            ? _save
            : null,
        sort: _sort,
        onSort: _showAlbums ? null : _selectSort,
        onReorder:
            !_showAlbums && !_ordering && _sort == 'custom' && _editingOrder
            ? _reorder
            : null,
        onToggleOrderEditing: !_showAlbums && _sort == 'custom'
            ? () => setState(() => _editingOrder = !_editingOrder)
            : null,
        filter: !_showAlbums && _search
            ? Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: TextField(
                  enabled: !_selecting,
                  controller: _filter,
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: tr("在此列表中搜索"),
                    filled: true,
                    border: OutlineInputBorder(
                      borderSide: BorderSide.none,
                      borderRadius: BorderRadius.all(Radius.circular(24)),
                    ),
                  ),
                  onChanged: (_) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 180), () {
                      if (mounted) setState(_reindex);
                    });
                  },
                ),
              )
            : null,
        alphabeticSections: _showAlbums || _sort != 'title'
            ? const {}
            : _alphabeticSections,
        selecting: _selecting,
        selectedCount: _selectedIds.length,
        selectionBusy: _selectionBusy,
        selectionLimited: !_end,
        allSelected:
            _selecting &&
            _displayTracks.isNotEmpty &&
            _selectedIds.length == _selectionIndex!.uniqueCount,
        onSelectionStart: !_showAlbums && !_editingOrder
            ? _startSelection
            : null,
        onSelectionDone: _doneSelection,
        onSelectAll: () => setState(() {
          if (_selectionBusy || !_selecting) return;
          _selectionAnchor = null;
          final ids = _selectionIndex!.keys;
          if (_selectedIds.containsAll(ids)) {
            _selectedIds.clear();
          } else {
            _selectedIds.addAll(ids);
          }
        }),
        onBatchRemove: widget.removeTrack == null ? null : _removeSelection,
        batchRemoveLabel: widget.removeTrackLabel,
        itemCount: _showAlbums ? _albums.length : _displayTracks.length,
        tracks: _showAlbums ? const [] : _displayTracks,
        currentTrack: PlayerService.instance.currentTrack,
        itemBuilder: _showAlbums
            ? _albumTile
            : (context, i) {
                // A sync can reorder or shrink the list while the menu is open.
                // Its actions must keep targeting the song shown in the menu.
                final track = _displayTracks[i];
                return MusicTrackTile(
                  key: ValueKey((track.providerId, track.id)),
                  track: track,
                  selecting: _selecting,
                  selectionEnabled: !_selectionBusy,
                  selected:
                      _selecting &&
                      _selectedIds.contains(_selectionIndex!.keys[i]),
                  onToggleSelected: () => _toggleSelected(track),
                  onSelectRange: () => _selectRange(track),
                  onLongPress: _editingOrder
                      ? null
                      : () => _startSelection(track),
                  onTap: () => _play(i),
                  onMore: () => showTrackActions(
                    context,
                    track,
                    onRemove: widget.removeTrack == null
                        ? null
                        : () async {
                            await widget.removeTrack!(track);
                            if (mounted) {
                              await _load(reset: true);
                              await _notifyTracksChanged();
                            }
                          },
                  ),
                );
              },
        footer: _showAlbums
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: _albumsLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _albumError != null
                    ? Column(
                        children: [
                          Text(
                            _albumError!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          TextButton(
                            onPressed: () =>
                                _loadAlbums(cachePolicy: CachePolicy.refresh),
                            child: Text(tr("重试")),
                          ),
                        ],
                      )
                    : !_albumsEnd
                    ? TextButton(
                        onPressed: () => _loadAlbums(),
                        child: Text(tr("加载更多")),
                      )
                    : Text(
                        (_albumCount ?? _entity.albumCount) == null ||
                                (_albumCount ?? _entity.albumCount)! >
                                    _albums.length
                            ? tr('已加载 {0} 张专辑', [_albums.length])
                            : _albums.isEmpty
                            ? tr("这里还没有专辑")
                            : tr("共 {0} 张专辑 · 已加载全部", [_albums.length]),
                        textAlign: TextAlign.center,
                      ),
              )
            : Padding(
                padding: const EdgeInsets.all(24),
                child: _loading || _ordering
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                    ? Column(
                        children: [
                          Text(
                            _error!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          TextButton(
                            onPressed: () =>
                                _load(cachePolicy: CachePolicy.refresh),
                            child: Text(tr("重试")),
                          ),
                        ],
                      )
                    : !_end
                    ? TextButton(
                        onPressed: () => _load(),
                        child: Text(tr("加载更多")),
                      )
                    : Text(
                        _entity.kind == SearchKind.artist &&
                                (_songTotal == null ||
                                    _songTotal! > _tracks.length)
                            ? tr('已加载 {0} 首歌曲', [_tracks.length])
                            : _tracks.isEmpty
                            ? tr("这里还没有歌曲")
                            : tr("共 {0} 首 · 已加载全部", [_tracks.length]),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
              ),
      ),
    );
  }
}

/// The same route shell and player overlay for every collection source.
class CollectionPageFrame extends StatelessWidget {
  const CollectionPageFrame({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: MiuixPopupScope(
      establishRoot: true,
      child: MiuixPopupHost(
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            if (!DetailPaneScope.embeddedOf(context))
              const Positioned.fill(child: FloatingPlayer()),
          ],
        ),
      ),
    ),
  );
}

/// A single lazy viewport; no shrink-wrapped song column, even for 10k tracks.
class CollectionView extends StatefulWidget {
  const CollectionView({
    super.key,
    this.controller,
    this.selecting = false,
    this.selectedCount = 0,
    this.selectionBusy = false,
    this.selectionLimited = false,
    this.allSelected = false,
    this.onSelectionStart,
    this.onSelectionDone,
    this.onSelectAll,
    this.onBatchRemove,
    this.batchRemoveLabel = '从歌单移除',
    this.tracks = const [],
    this.currentTrack,
    required this.title,
    required this.subtitle,
    this.description = '',
    this.artwork,
    this.previewArtwork,
    required this.count,
    this.countKnown = true,
    required this.loadedCount,
    required this.itemCount,
    required this.itemBuilder,
    required this.onBack,
    required this.onRefresh,
    this.onSearch,
    this.onPlay,
    this.onSave,
    this.downloadLoader,
    this.sort = 'default',
    this.onSort,
    this.onReorder,
    this.onToggleOrderEditing,
    this.filter,
    this.footer,
    this.sectionHeader,
    this.albumMode = false,
    this.bottomClearance = 0,
    this.closeButton = false,
    this.showDownload = true,
    this.playCount,
    this.alphabeticSections = const {},
    this.onAlphabeticSelect,
    this.availableSorts = const [
      'default',
      'title',
      'artist',
      'reverse',
      'custom',
    ],
    this.extraActions = const [],
    this.onExtraAction,
  });
  final bool selecting, selectionBusy, selectionLimited, allSelected;
  final int selectedCount;
  final VoidCallback? onSelectionStart, onSelectionDone, onSelectAll;

  /// Called only after shared confirmation. The owner awaits durable mutation.
  final Future<void> Function()? onBatchRemove;
  final String batchRemoveLabel;
  final AutoScrollController? controller;
  final List<Track> tracks;
  final ValueListenable<Track?>? currentTrack;
  final String title, subtitle, description, sort;
  final String? artwork;

  /// Stable entry thumbnail, independent of asynchronously hydrated originals.
  final String? previewArtwork;
  final int count, loadedCount, itemCount;
  final bool countKnown;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback onBack, onRefresh;
  final VoidCallback? onSearch, onPlay, onSave;
  final BatchTrackLoader? downloadLoader;
  final ValueChanged<String>? onSort;
  final ReorderCallback? onReorder;
  final VoidCallback? onToggleOrderEditing;
  final Widget? filter, footer, sectionHeader;
  final bool albumMode;
  final bool closeButton;
  final bool showDownload;
  final int? playCount;
  final List<BakaMenuItem<String>> extraActions;
  final ValueChanged<String>? onExtraAction;
  final Map<String, int> alphabeticSections;
  final ValueChanged<int>? onAlphabeticSelect;
  final List<String> availableSorts;
  final double bottomClearance;
  @override
  State<CollectionView> createState() => _CollectionViewState();
}

class _CollectionViewState extends State<CollectionView> {
  final _headerMetrics = CollectionHeaderMetrics();
  final _viewportKey = GlobalKey();
  final _trackSliverKey = GlobalKey();
  bool _showAlphabetic = true;
  int _selectionEpoch = 0;
  bool _confirming = false;
  LocalHistoryEntry? _selectionHistory;
  bool _removingHistory = false;
  bool get _alphabeticEligible =>
      widget.sort == 'title' &&
      !widget.albumMode &&
      widget.onReorder == null &&
      !widget.selecting;
  bool get _indexVisible =>
      _alphabeticEligible &&
      _showAlphabetic &&
      widget.alphabeticSections.isNotEmpty;
  (Size, double, double)? _lastLayout;
  int _layoutRevision = 0;
  late final _ownedScroll = AutoScrollController(
    suggestedRowHeight: 80,
    viewportBoundaryGetter: () => Rect.fromLTRB(
      0,
      MediaQuery.paddingOf(context).top + kToolbarHeight,
      0,
      0,
    ),
  );
  AutoScrollController get _scroll => widget.controller ?? _ownedScroll;

  @override
  void dispose() {
    artworkEpoch.removeListener(_artworkScopeChanged);
    _removeSelectionHistory();
    PaintingBinding.instance.systemFonts.removeListener(_headerMetrics.clear);
    _ownedScroll.dispose();
    super.dispose();
  }

  Uint8List? _bytes;
  String? _bytesUrl, _bytesScope;
  Color? _accent;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_headerMetrics.clear);
    artworkEpoch.addListener(_artworkScopeChanged);
    _seedCover();
    unawaited(_cover());
  }

  @override
  void didUpdateWidget(covariant CollectionView old) {
    super.didUpdateWidget(old);
    if (old.previewArtwork != widget.previewArtwork) {
      _bytes = null;
      _accent = null;
      _seedCover();
    }
    if (old.artwork != widget.artwork ||
        old.previewArtwork != widget.previewArtwork) {
      unawaited(_cover());
    }
    if (old.selecting != widget.selecting) {
      _selectionEpoch++;
      if (widget.selecting) {
        _installSelectionHistory();
      } else {
        _removeSelectionHistory();
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (!visible && widget.selecting) {
      _selectionEpoch++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !TickerMode.valuesOf(context).enabled) {
          widget.onSelectionDone?.call();
        }
      });
    } else if (widget.selecting) {
      _installSelectionHistory();
    }
  }

  void _installSelectionHistory() {
    if (_selectionHistory != null) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    _selectionHistory = LocalHistoryEntry(
      onRemove: () {
        _selectionHistory = null;
        if (!_removingHistory && mounted) widget.onSelectionDone?.call();
      },
    );
    route.addLocalHistoryEntry(_selectionHistory!);
  }

  void _removeSelectionHistory() {
    _removingHistory = true;
    _selectionHistory?.remove();
    _selectionHistory = null;
    _removingHistory = false;
  }

  Future<void> _confirmRemove() async {
    if (_confirming ||
        widget.selectionBusy ||
        widget.selectedCount == 0 ||
        widget.onBatchRemove == null) {
      return;
    }
    final epoch = _selectionEpoch;
    final count = widget.selectedCount;
    final label = tr(widget.batchRemoveLabel);
    _confirming = true;
    // Let the shared overflow menu finish dismissal before showing the dialog.
    await Future<void>.delayed(Duration.zero);
    if (!mounted || epoch != _selectionEpoch || !widget.selecting) {
      _confirming = false;
      return;
    }
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierColor: Colors.transparent,
        builder: (dialogContext) => MiuixPopupScope(
          establishRoot: true,
          child: MiuixPopupHost(
            child: AdaptiveOverlayDialog(
              show: true,
              title: label,
              summary: tr('确定对已选 {0} 首歌曲执行“{1}”？只移除当前集合记录，不会删除原始文件。', [
                count,
                label,
              ]),
              onDismissRequest: () => Navigator.pop(dialogContext, false),
              content: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  MiuixTextButton(
                    tr('取消'),
                    onPressed: () => Navigator.pop(dialogContext, false),
                  ),
                  MiuixButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(tr('确认')),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (confirmed == true &&
          mounted &&
          epoch == _selectionEpoch &&
          widget.selecting &&
          !widget.selectionBusy &&
          TickerMode.valuesOf(context).enabled &&
          ModalRoute.of(context)?.isCurrent != false) {
        await widget.onBatchRemove?.call();
      }
    } catch (error) {
      if (mounted && epoch == _selectionEpoch) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(tr('操作失败，请重试'))));
      }
    } finally {
      _confirming = false;
    }
  }

  void _back() {
    if (widget.selecting) {
      if (!widget.selectionBusy) widget.onSelectionDone?.call();
    } else {
      widget.onBack();
    }
  }

  void _seedCover() {
    final preview = widget.previewArtwork;
    final url = preview != null && peekArtworkBytes(preview) != null
        ? preview
        : widget.artwork;
    _bytes = peekArtworkBytes(url);
    _bytesUrl = _bytes == null ? null : url;
    _bytesScope = _bytesUrl == null ? null : artworkCacheKey(_bytesUrl!);
    _accent = peekCollectionAccent(_bytesUrl);
  }

  void _artworkScopeChanged() {
    if (_bytesUrl != null && _bytesScope != artworkCacheKey(_bytesUrl!)) {
      setState(() {
        _bytes = null;
        _bytesUrl = null;
        _bytesScope = null;
        _accent = null;
      });
    }
    unawaited(_cover());
  }

  Future<void> _cover() async {
    final gen = ++_generation;
    final url = widget.artwork;
    if (url?.isNotEmpty != true) {
      _bytes = null;
      _bytesUrl = null;
      _bytesScope = null;
      _accent = null;
      return;
    }
    final preview = widget.previewArtwork;
    if (_bytes == null && preview?.isNotEmpty == true && preview != url) {
      unawaited(_loadCover(preview!, gen, preview: true));
    }
    await _loadCover(url!, gen);
  }

  Future<void> _loadCover(String url, int gen, {bool preview = false}) async {
    final scope = artworkCacheKey(url);
    var displayed = false;
    bool current() {
      if (!mounted || scope != artworkCacheKey(url)) return false;
      if (preview || gen != _generation) {
        return widget.previewArtwork == url && _bytes == null;
      }
      return widget.artwork == url;
    }

    try {
      final bytes = await fetchArtworkBytesCached(url);
      if (!mounted || !current()) return;
      await decodeCollectionCover(context, bytes);
      if (!current()) return;
      setState(() {
        _bytes = bytes;
        _bytesUrl = url;
        _bytesScope = scope;
        _accent = peekCollectionAccent(url) ?? _accent;
      });
      displayed = true;
      // Palette extraction never blocks the first usable image.
      final accent = await collectionAccent(url, bytes);
      if (mounted &&
          scope == artworkCacheKey(url) &&
          _bytesUrl == url &&
          identical(_bytes, bytes) &&
          _accent != accent) {
        setState(() => _accent = accent);
      }
    } catch (_) {
      // A failed original (including invalid image bytes) retains its preview.
      // Workspace revocation clears retained frames through artworkEpoch.
      if (mounted &&
          !displayed &&
          !preview &&
          gen == _generation &&
          widget.previewArtwork == null) {
        setState(() {
          _bytes = null;
          _bytesUrl = null;
          _bytesScope = null;
          _accent = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = Color.lerp(
      colors.surface,
      _accent ?? colors.primary,
      dark ? .24 : .18,
    )!;
    // Local route history is consumed only after every popup PopScope allows
    // the back event. Two sibling PopScope callbacks would both fire.
    return PopScope<Object?>(
      canPop: !widget.selectionBusy,
      child: ColoredBox(
        color: tint,
        child: SafeArea(
          top: false,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, bounds) => _buildViewport(context, bounds, tint),
          ),
        ),
      ),
    );
  }

  Widget _buildViewport(
    BuildContext context,
    BoxConstraints bounds,
    Color tint,
  ) {
    final colors = Theme.of(context).colorScheme;
    final viewport = bounds.biggest;
    final safe = MediaQuery.paddingOf(context);
    // The Scaffold viewport shrinks for the IME; it is not orientation.
    final layout = AdaptiveLayout.of(context);
    final landscape = layout.safeSize.width > layout.safeSize.height;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final compact =
        landscape && viewport.height + keyboard - safe.vertical < 480;
    final overflowActions =
        compact || viewport.width < 400 || widget.extraActions.isNotEmpty;
    final contentPadding = boundedContentPadding(
      viewport.width,
      EdgeInsets.zero,
      maxWidth: 1060,
    );
    final textScaler = MediaQuery.textScalerOf(context);
    _preserveReadingPosition(viewport, textScaler.scale(20), safe.top);
    const titleStyle = TextStyle(
      fontSize: 24,
      height: 1.2,
      fontWeight: FontWeight.w800,
    );
    const subtitleStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    const countStyle = TextStyle(fontSize: 14, height: 1.3);
    const descriptionStyle = TextStyle(fontSize: 13, height: 1.4);
    double textHeight(String text, TextStyle style, int maxLines) {
      return _headerMetrics.height(
        text: text,
        style: style,
        direction: Directionality.of(context),
        scaler: textScaler,
        maxLines: maxLines,
        width: (viewport.width - contentPadding.horizontal - 8).clamp(
          1.0,
          double.infinity,
        ),
      );
    }

    final playHeight = (textScaler.scale(16) * 1.3 + 20).clamp(
      48.0,
      double.infinity,
    );
    // Keep the hero near 42% of the screen instead of width + 80. Reserve
    // measured text space so long titles / accessibility fonts clear the toolbar.
    final contentHeight = compact
        ? 0.0
        : textHeight(widget.subtitle, subtitleStyle, 1) +
              8 +
              textHeight(widget.title, titleStyle, 2) +
              8 +
              textHeight(_countLabel, countStyle, 1) +
              (widget.description.isEmpty
                  ? 0
                  : 8 + textHeight(widget.description, descriptionStyle, 2)) +
              16 +
              playHeight +
              12;
    final minimumHeight = kToolbarHeight + 16 + contentHeight;
    final height = (layout.safeSize.height * .42)
        .clamp(300.0, 380.0)
        .clamp(minimumHeight, double.infinity);
    return CurrentTrackLocator(
      controller: _scroll,
      tracks: widget.tracks,
      currentTrack: widget.currentTrack,
      highlightCurrentTrack: true,
      bottom: 16 + widget.bottomClearance,
      child: CollectionListRail(
        sliverKey: _trackSliverKey,
        enabled: _indexVisible,
        right: contentPadding.right,
        minimumTop: safe.top + kToolbarHeight,
        bottomClearance: 24 + widget.bottomClearance,
        sections: widget.alphabeticSections,
        onSelect:
            widget.onAlphabeticSelect ??
            (i) => _scroll.scrollToIndex(
              i,
              preferPosition: AutoScrollPosition.begin,
            ),
        child: CustomScrollView(
          key: _viewportKey,
          controller: _scroll,

          slivers: [
            SliverAppBar(
              key: const ValueKey('collection-toolbar'),
              pinned: true,
              expandedHeight: compact ? kToolbarHeight : height,
              title: compact
                  ? Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18),
                    )
                  : null,
              backgroundColor: tint,
              surfaceTintColor: Colors.transparent,
              leadingWidth: kToolbarHeight + 8,
              leading: Padding(
                padding: const EdgeInsetsDirectional.only(start: 8),
                child: _roundIcon(
                  widget.closeButton
                      ? Icons.close_rounded
                      : Icons.arrow_back_rounded,
                  _back,
                  colors,
                  tooltip: widget.closeButton ? tr('关闭') : tr('返回'),
                ),
              ),
              actions: [
                if (overflowActions) ...[
                  if (widget.onSearch != null)
                    _roundIcon(
                      Icons.search_rounded,
                      widget.onSearch,
                      colors,
                      tooltip: tr('搜索'),
                    ),
                  BakaMenu<String>(
                    tooltip: tr('更多操作'),
                    onSelected: _selectAction,
                    items: [
                      if (landscape)
                        BakaMenuItem(
                          'details',
                          tr('详情'),
                          icon: Icons.info_outline_rounded,
                        ),
                      if (!widget.albumMode && widget.showDownload)
                        BakaMenuItem(
                          'download',
                          tr('批量下载'),
                          icon: Icons.file_download_outlined,
                          enabled:
                              widget.downloadLoader != null ||
                              widget.tracks.isNotEmpty,
                        ),
                      if (widget.onSave != null)
                        BakaMenuItem(
                          'save',
                          tr('保存到我的歌单'),
                          icon: Icons.playlist_add_rounded,
                        ),
                      BakaMenuItem(
                        'refresh',
                        tr('刷新'),
                        icon: Icons.refresh_rounded,
                      ),
                      ...widget.extraActions,
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surface.withValues(alpha: .72),
                        ),
                        child: Icon(
                          Icons.more_vert_rounded,
                          size: 22,
                          color: colors.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  if (landscape)
                    _roundIcon(
                      Icons.info_outline_rounded,
                      _showDetails,
                      colors,
                      tooltip: tr('详情'),
                    ),
                  if (!widget.albumMode && widget.showDownload)
                    _roundIcon(
                      Icons.file_download_outlined,
                      widget.downloadLoader == null && widget.tracks.isEmpty
                          ? null
                          : _download,
                      colors,
                      tooltip: tr("批量下载"),
                    ),
                  if (widget.onSave != null)
                    _roundIcon(
                      Icons.playlist_add_rounded,
                      widget.onSave!,
                      colors,
                      tooltip: tr("保存到我的歌单"),
                    ),
                  _roundIcon(
                    Icons.refresh_rounded,
                    widget.onRefresh,
                    colors,
                    tooltip: tr('刷新'),
                  ),
                  if (widget.onSearch != null)
                    _roundIcon(
                      Icons.search_rounded,
                      widget.onSearch!,
                      colors,
                      tooltip: tr('搜索'),
                    ),
                ],
                const SizedBox(width: 8),
              ],
              flexibleSpace: compact
                  ? null
                  : FlexibleSpaceBar(
                      background: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_bytes != null)
                            Image(
                              image: collectionCoverImage(_bytes!),
                              fit: BoxFit.cover,
                              alignment: Alignment.topCenter,
                              gaplessPlayback: true,
                            ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  tint.withValues(alpha: .04),
                                  tint.withValues(alpha: .25),
                                  tint.withValues(alpha: .92),
                                  tint,
                                ],
                                stops: const [0, .36, .78, 1],
                              ),
                            ),
                          ),
                          Positioned(
                            left: contentPadding.left + 4,
                            right: contentPadding.right + 4,
                            bottom: 12,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: subtitleStyle.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  widget.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle.copyWith(
                                    color: colors.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _countLabel,
                                  style: countStyle.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                if (widget.description.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                      widget.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: descriptionStyle.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 16),
                                if (!widget.albumMode)
                                  SizedBox(
                                    width: double.infinity,
                                    height: playHeight,
                                    child: FilledButton.icon(
                                      onPressed: widget.onPlay,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: colors.onSurface
                                            .withValues(alpha: .72),
                                        foregroundColor: colors.surface,
                                      ),
                                      icon: const Icon(
                                        Icons.play_arrow_rounded,
                                      ),
                                      label: Text(
                                        tr("播放全部 ({0})", [
                                          widget.playCount ??
                                              widget.loadedCount,
                                        ]),
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            // Keep sibling identities stable when the hero changes form.
            SliverToBoxAdapter(
              key: const ValueKey('collection-summary'),
              child: compact
                  ? _compactSummary(contentPadding, viewport.width)
                  : const SizedBox.shrink(),
            ),
            if (widget.sectionHeader != null)
              SliverToBoxAdapter(
                key: const ValueKey('collection-section'),
                child: widget.sectionHeader,
              ),
            SliverToBoxAdapter(
              key: const ValueKey('collection-list-heading'),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  contentPadding.left + 4,
                  compact ? 0 : 10,
                  contentPadding.right,
                  compact ? 4 : 10,
                ),
                child: widget.selecting
                    ? SelectionToolbar(
                        title: tr('已选 {0} 首', [widget.selectedCount]),
                        allSelected: widget.allSelected,
                        busy: widget.selectionBusy,
                        onSelectAll: widget.onSelectAll,
                        onDone: widget.onSelectionDone,
                        selectAllHint: widget.selectionLimited
                            ? tr('全选已加载 {0} 首', [widget.itemCount])
                            : null,
                        removeKey: const ValueKey('collection-batch-remove'),
                        removeLabel: widget.onBatchRemove == null
                            ? null
                            : tr(widget.batchRemoveLabel),
                        onRemove: widget.selectedCount == 0
                            ? null
                            : _confirmRemove,
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: GestureDetector(
                                key: const ValueKey(
                                  'collection-selection-entry',
                                ),
                                behavior: HitTestBehavior.deferToChild,
                                onLongPress: widget.albumMode
                                    ? null
                                    : widget.onSelectionStart,
                                child: Text(
                                  widget.albumMode
                                      ? tr('专辑列表 ({0})', [widget.itemCount])
                                      : tr('歌曲列表 ({0})', [widget.itemCount]),
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (widget.onToggleOrderEditing != null)
                            if (widget.onReorder != null)
                              TextButton.icon(
                                onPressed: widget.onToggleOrderEditing,
                                icon: const Icon(Icons.check_rounded, size: 18),
                                label: Text(tr("完成")),
                              )
                            else
                              IconButton(
                                tooltip: tr("调整顺序"),
                                onPressed: widget.onToggleOrderEditing,
                                icon: const Icon(Icons.edit_rounded, size: 20),
                              ),
                          if (_alphabeticEligible && widget.itemCount > 0)
                            IconButton(
                              tooltip: tr(
                                _showAlphabetic ? '隐藏字母索引' : '显示字母索引',
                              ),
                              onPressed: () => setState(
                                () => _showAlphabetic = !_showAlphabetic,
                              ),
                              icon: Icon(Icons.sort_by_alpha, size: 18),
                            ),
                          if (widget.onSort != null && widget.onReorder == null)
                            BakaMenu<String>(
                              tooltip: tr("排序"),
                              selected: widget.sort,
                              onSelected: widget.onSort,
                              items: [
                                for (final e
                                    in {
                                      'default': tr("默认排序"),
                                      'title': tr("按歌曲名称"),
                                      'artist': tr("按作者"),
                                      'reverse': tr("倒序"),
                                      'custom': tr("自定义"),
                                    }.entries.where(
                                      (e) =>
                                          widget.availableSorts.contains(e.key),
                                    ))
                                  BakaMenuItem(e.key, e.value),
                              ],
                              child: Padding(
                                padding: EdgeInsets.all(10),
                                child: Row(
                                  children: [
                                    Icon(Icons.sort_rounded, size: 18),
                                    SizedBox(width: 4),
                                    Text(tr("排序")),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            if (widget.filter != null)
              SliverToBoxAdapter(
                key: const ValueKey('collection-filter'),
                child: widget.filter,
              ),
            // The rail only needs the sliver's render geometry. A layout
            // builder recreates the delegate on every scroll offset, rebuilding
            // every cached row (and restarting its artwork FutureBuilder).
            KeyedSubtree(
              key: _trackSliverKey,
              child: SliverPadding(
                key: const ValueKey('collection-tracks'),
                padding: contentPadding.copyWith(
                  right: contentPadding.right + (_indexVisible ? 30 : 0),
                ),
                sliver: widget.onReorder != null
                    ? SliverReorderableList(
                        itemCount: widget.itemCount,
                        onReorderItem: (oldIndex, newIndex) =>
                            widget.onReorder!(
                              oldIndex,
                              newIndex > oldIndex ? newIndex + 1 : newIndex,
                            ),
                        itemBuilder: (context, i) => AutoScrollTag(
                          key: ValueKey(
                            NativeCollectionOrder.identity(widget.tracks[i]),
                          ),
                          controller: _scroll,
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(child: widget.itemBuilder(context, i)),
                                ReorderableDragStartListener(
                                  index: i,
                                  child: Tooltip(
                                    message: tr("拖动排序"),
                                    child: SizedBox(
                                      width: 48,
                                      height: 56,
                                      child: Icon(Icons.drag_handle_rounded),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    : SliverList.builder(
                        itemCount: widget.itemCount,
                        itemBuilder: (context, i) => AutoScrollTag(
                          key: ValueKey(i),
                          controller: _scroll,
                          index: i,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: widget.itemBuilder(context, i),
                          ),
                        ),
                      ),
              ),
            ),
            if (widget.footer != null)
              SliverToBoxAdapter(
                key: const ValueKey('collection-footer'),
                child: widget.footer,
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height:
                    MediaQuery.paddingOf(context).bottom +
                    24 +
                    widget.bottomClearance,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String get _countLabel => !widget.countKnown
      ? widget.albumMode
            ? tr('已加载 {0} 张专辑', [widget.count])
            : tr('已加载 {0} 首歌曲', [widget.count])
      : widget.albumMode
      ? tr('{0} 张专辑', [widget.count])
      : tr('{0} 首歌曲', [widget.count]);

  Widget _compactSummary(EdgeInsets padding, double width) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: padding + const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          if (width >= 360) ...[
            TrackArtwork(url: widget.artwork, size: 96, radius: 18),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 20,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (widget.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                Text(
                  _countLabel,
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            children: [
              if (!widget.albumMode)
                IconButton.filled(
                  tooltip: tr('播放全部 ({0})', [widget.loadedCount]),
                  onPressed: widget.onPlay,
                  style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              IconButton(
                tooltip: tr('详情'),
                onPressed: _showDetails,
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.info_outline_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _download() => unawaited(
    showBatchDownloadSheet(
      context,
      load: widget.downloadLoader ?? (_) async => List.of(widget.tracks),
    ),
  );

  void _selectAction(String action) {
    switch (action) {
      case 'details':
        _showDetails();
      case 'download':
        _download();
      case 'save':
        widget.onSave?.call();
      case 'refresh':
        widget.onRefresh();
      default:
        widget.onExtraAction?.call(action);
    }
  }

  void _showDetails() => unawaited(
    showAdaptiveSheet<void>(
      context,
      builder: (context) => AdaptiveSheetBody(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text(widget.subtitle),
              const SizedBox(height: 8),
              Text(_countLabel),
              if (widget.description.isNotEmpty) ...[
                const SizedBox(height: 16),
                SelectableText(widget.description),
              ],
              const SizedBox(height: 16),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('关闭')),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Rect? _renderRect(BuildContext? context) {
    final render = context?.findRenderObject();
    if (render is! RenderBox || !render.attached || !render.hasSize) {
      return null;
    }
    final offset = render.localToGlobal(Offset.zero);
    return offset.isFinite ? offset & render.size : null;
  }

  /// Preserve the first visible row and the fraction hidden by the pinned bar,
  /// not a pixel offset that includes the old hero height. Only inspect mounted
  /// tags; a resize must never eagerly build the entire collection.
  void _preserveReadingPosition(Size size, double fontSize, double topInset) {
    final previous = _lastLayout;
    final next = (size, fontSize, topInset);
    if (previous == next) return;
    _lastLayout = next;
    final revision = ++_layoutRevision;
    if (previous == null ||
        !_scroll.hasClients ||
        _scroll.offset <= 0 ||
        _scroll.position.isScrollingNotifier.value) {
      return;
    }
    final viewport = _renderRect(_viewportKey.currentContext);
    if (viewport == null) return;
    final top = viewport.top + previous.$3 + kToolbarHeight;
    for (final entry in _scroll.tagMap.entries) {
      final row = _renderRect(entry.value.context);
      if (row == null ||
          row.height <= 0 ||
          row.top > top ||
          row.bottom <= top) {
        continue;
      }
      final index = entry.key;
      final fraction = ((top - row.top) / row.height).clamp(0.0, 1.0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_restoreReadingPosition(index, fraction, topInset, revision));
      });
      break;
    }
  }

  Future<void> _restoreReadingPosition(
    int index,
    double fraction,
    double topInset,
    int revision,
  ) async {
    bool valid() =>
        mounted &&
        revision == _layoutRevision &&
        _scroll.hasClients &&
        index < widget.itemCount;
    if (!valid()) return;
    // Large text/hero changes can move the anchor beyond the cache extent.
    if (!_scroll.tagMap.containsKey(index)) {
      await _scroll.scrollToIndex(
        index,
        preferPosition: AutoScrollPosition.begin,
        duration: const Duration(milliseconds: 40),
      );
    }
    if (!valid()) return;
    final viewport = _renderRect(_viewportKey.currentContext);
    final row = _tagRect(index);
    if (viewport == null || row == null) return;
    final delta =
        row.top +
        row.height * fraction -
        (viewport.top + topInset + kToolbarHeight);
    if (delta.abs() > .5) {
      _scroll.jumpTo(
        (_scroll.offset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  Rect? _tagRect(int index) {
    final tag = _scroll.tagMap[index];
    return tag?.mounted == true ? _renderRect(tag!.context) : null;
  }

  Widget _roundIcon(
    IconData icon,
    VoidCallback? action,
    ColorScheme colors, {
    String? tooltip,
  }) => Padding(
    padding: const EdgeInsets.all(4),
    child: IconButton.filledTonal(
      tooltip: tooltip,
      onPressed: action,
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: colors.surface.withValues(alpha: .72),
      ),
      icon: Icon(icon, size: 22),
    ),
  );
}
