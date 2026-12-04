import 'dart:async';
import 'dart:math' as math;

import '../../widgets/baka_pull_to_refresh.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/shell/workspace_content_body.dart';
import '../../rust/collection_order.dart';
import '../../widgets/music_search_decoration.dart';
import 'local_catalog_controls.dart';
import 'local_catalog_view.dart';
import 'local_collection_artwork.dart';
import 'local_collection_navigation.dart';
import 'local_workspace_surface.dart';

enum LocalBrowseKind {
  albums('albums', '专辑', Icons.album_outlined),
  artists('artists', '艺术家', Icons.person_outline_rounded),
  folders('folders', '文件夹', Icons.folder_open_outlined);

  const LocalBrowseKind(this.value, this.label, this.icon);
  final String value, label;
  final IconData icon;
}

/// Coalesces lazy card-art metadata requests without hydrating offscreen rows.
class _CollectionArtworkMetadataBatcher {
  _CollectionArtworkMetadataBatcher(this.library);

  static const _batchSize = 64;
  final LocalLibraryService library;
  final _pending = <String, Completer<LocalMetadataEntry?>>{};
  bool _scheduled = false;
  bool _active = false;
  bool _disposed = false;

  Future<List<LocalMetadataEntry>> load(String assetId) {
    if (_disposed) return Future.value(const []);
    final completer = _pending.putIfAbsent(
      assetId,
      Completer<LocalMetadataEntry?>.new,
    );
    _schedule();
    return completer.future.then((entry) => entry == null ? const [] : [entry]);
  }

  void _schedule() {
    if (_disposed || _scheduled || _active || _pending.isEmpty) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      unawaited(_flush());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _flush() async {
    if (_disposed || _active || _pending.isEmpty) return;
    _active = true;
    final batch = _pending.entries.take(_batchSize).toList();
    try {
      final rows = await library.metadataByIds(
        batch.map((entry) => entry.key).toList(growable: false),
      );
      final byId = {for (final row in rows) row.asset.id: row};
      for (final request in batch) {
        if (identical(_pending[request.key], request.value)) {
          _pending.remove(request.key);
          request.value.complete(byId[request.key]);
        }
      }
    } catch (_) {
      for (final request in batch) {
        if (identical(_pending[request.key], request.value)) {
          _pending.remove(request.key);
          request.value.complete(null);
        }
      }
    } finally {
      _active = false;
      _schedule();
    }
  }

  void dispose() {
    _disposed = true;
    for (final request in _pending.values) {
      if (!request.isCompleted) request.complete(null);
    }
    _pending.clear();
  }
}

class LocalBrowsePage extends StatefulWidget {
  const LocalBrowsePage({
    super.key,
    required this.library,
    required this.kind,
    required this.onPlay,
    this.source,
    this.onPlayQueue,
    this.embedded = false,
    this.header,
    this.revision = 0,
    this.onRefresh,
  });
  final LocalLibraryService library;
  final LocalBrowseKind kind;
  final String? source;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  final bool embedded;
  final Widget? header;
  final int revision;
  final Future<void> Function()? onRefresh;

  @override
  State<LocalBrowsePage> createState() => _LocalBrowsePageState();
}

class _LocalBrowsePageState extends State<LocalBrowsePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => widget.embedded;
  List<LocalCollectionSummary> _items = const [];
  // Retain source order so stable sorts keep the same tie-breaking order.
  List<LocalCollectionSummary>? _catalogItems;
  final _catalogView = LocalCatalogView();
  bool _loading = true, _failed = false, _opening = false;
  int _request = 0;
  String _sort = 'title';
  late String _layout = widget.kind == LocalBrowseKind.folders
      ? 'list'
      : 'grid';
  bool _savingLayout = false;
  final _scroll = ScrollController();
  late _CollectionArtworkMetadataBatcher _artworkMetadata;
  final _headerKey = GlobalKey();
  int _columns = 1;
  double _rowExtent = 80;
  double _contentTop = 0;
  int _layoutRequest = 0;
  bool _searching = false;
  final _search = TextEditingController();

  @override
  void dispose() {
    _request++;
    _artworkMetadata.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _artworkMetadata = _CollectionArtworkMetadataBatcher(widget.library);
    _load();
  }

  @override
  void didUpdateWidget(covariant LocalBrowsePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library != widget.library ||
        oldWidget.source != widget.source ||
        oldWidget.kind != widget.kind ||
        oldWidget.revision != widget.revision) {
      _items = const [];
      _catalogItems = null;
      if (oldWidget.library != widget.library ||
          oldWidget.source != widget.source ||
          oldWidget.kind != widget.kind) {
        _search.clear();
        _searching = false;
        _sort = 'title';
        _layoutRequest++;
        _savingLayout = false;
        _layout = widget.kind == LocalBrowseKind.folders ? 'list' : 'grid';
      }
      _load();
    }
  }

  Future<void> _load({String? sort}) async {
    _artworkMetadata.dispose();
    _artworkMetadata = _CollectionArtworkMetadataBatcher(widget.library);
    final request = ++_request;
    final layoutRequest = _layoutRequest;
    _opening = false;
    final library = widget.library;
    final kind = widget.kind;
    final source = widget.source;
    final cachedItems = sort != null && !_failed ? _catalogItems : null;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final selectedSort =
          sort ?? await LocalCatalogPreferences.read(kind.value);
      final layout = await LocalCatalogPreferences.readLayout(kind.value);
      if (!mounted || request != _request) return;
      final items =
          cachedItems ??
          await library.collectionIndex(kind.value, source: source);
      if (!mounted || request != _request) return;
      final indices = items.isEmpty
          ? <int>[]
          : await NativeCollectionOrder.catalog([
              for (final item in items)
                {
                  'title': _title(item),
                  'artist': item.album?.displayAlbumArtists.join(' / ') ?? '',
                  'trackCount': item.trackCount,
                },
            ], selectedSort);
      if (!mounted || request != _request) return;
      if (sort != null) {
        await LocalCatalogPreferences.write(kind.value, selectedSort);
      }
      if (!mounted || request != _request) return;
      if (cachedItems == null) {
        _catalogItems = items;
      }
      setState(() {
        _sort = selectedSort;
        if (!_savingLayout && layoutRequest == _layoutRequest) {
          _layout = layout;
        }
        _items = [for (final index in indices) items[index]];
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _changeLayout(String value) async {
    if (_savingLayout || value == _layout) return;
    final request = ++_layoutRequest;
    final kind = widget.kind;
    final owner = widget.library;
    final source = widget.source;
    setState(() => _savingLayout = true);
    try {
      await LocalCatalogPreferences.writeLayout(kind.value, value);
      if (!mounted ||
          request != _layoutRequest ||
          kind != widget.kind ||
          owner != widget.library ||
          source != widget.source) {
        return;
      }
      final headerHeight = _headerKey.currentContext?.size?.height ?? 0;
      final contentOffset = _scroll.hasClients
          ? math.max(0.0, _scroll.offset - headerHeight - _contentTop)
          : 0.0;
      final anchor = (contentOffset / _rowExtent).floor() * _columns;
      final withinRow = contentOffset % _rowExtent;
      final wasInContent =
          _scroll.hasClients && _scroll.offset > headerHeight + _contentTop;
      setState(() => _layout = value);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            request != _layoutRequest ||
            !_scroll.hasClients ||
            !wasInContent) {
          return;
        }
        final newHeaderHeight = _headerKey.currentContext?.size?.height ?? 0;
        final target =
            newHeaderHeight +
            _contentTop +
            (anchor ~/ _columns) * _rowExtent +
            math.min(withinRow, _rowExtent - 1);
        _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
      });
    } catch (_) {
      if (mounted && request == _layoutRequest) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(tr('无法保存布局，请重试'))));
      }
    } finally {
      if (mounted && request == _layoutRequest) {
        setState(() => _savingLayout = false);
      }
    }
  }

  void _closeSearch() {
    setState(() {
      _searching = false;
      _search.clear();
    });
  }

  Future<void> _open(LocalCollectionSummary item) async {
    if (_opening || _loading || _failed) return;
    _opening = true;
    final request = _request;
    try {
      await openLocalTrackCollection(
        context,
        library: widget.library,
        source: item.sourceId,
        album: item.album,
        artist: widget.kind == LocalBrowseKind.artists ? item.key : null,
        folder: widget.kind == LocalBrowseKind.folders
            ? LocalFolder.fromJson({
                'directoryId': item.key,
                'relativeDirectory': item.relativeDirectory,
                'trackCount': item.trackCount,
              })
            : null,
        detailCount: item.trackCount,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
        isCurrent: () => mounted && request == _request,
      );
    } finally {
      if (request == _request) _opening = false;
    }
  }

  String _title(LocalCollectionSummary item) => item.title.isEmpty
      ? tr('未知专辑')
      : widget.kind == LocalBrowseKind.folders &&
            item.relativeDirectory.isNotEmpty
      ? item.relativeDirectory.split('/').last
      : item.title;

  Future<void> _refresh() async {
    final request = _request;
    try {
      await Future.wait([
        if (widget.onRefresh != null) widget.onRefresh!(),
        Future<void>.delayed(const Duration(milliseconds: 1100)),
      ]);
      if (mounted && request == _request) await _load();
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.embedded
        ? _buildPage(context)
        : ThemeWallpaper(child: Builder(builder: _buildPage));
  }

  Widget _categoryTile(
    BuildContext context,
    LocalCollectionSummary item, {
    required bool grid,
    required double artSize,
  }) {
    final theme = MiuixTheme.of(context);
    final artist = widget.kind == LocalBrowseKind.artists;
    final folder = widget.kind == LocalBrowseKind.folders;
    final secondary = theme.textStyles.footnote1.copyWith(
      color: theme.colors.onSurfaceVariantSummary,
    );
    Widget artwork = LocalCollectionArtwork(
      library: widget.library,
      identity: (item.sourceId, item.key, _request),
      loadFirst: () => _artworkMetadata.load(item.firstAssetId),
      label: _title(item),
      icon: widget.kind.icon,
      size: artSize,
    );
    if (artist) artwork = ClipOval(child: artwork);
    if (folder) {
      artwork = Stack(
        clipBehavior: Clip.none,
        children: [
          artwork,
          PositionedDirectional(
            end: -4,
            bottom: -4,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: theme.colors.surfaceContainer,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                Icons.folder_rounded,
                size: 18,
                color: theme.colors.primary,
              ),
            ),
          ),
        ],
      );
    }
    final labels = Column(
      crossAxisAlignment: grid && artist
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _title(item),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: grid && artist ? TextAlign.center : TextAlign.start,
          style: theme.textStyles.subtitle,
        ),
        const SizedBox(height: 4),
        if (item.album?.displayAlbumArtists.isNotEmpty ?? false)
          Text(
            item.album!.displayAlbumArtists.join(' / '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: secondary,
          ),
        Text(
          tr('{0} 首', [item.trackCount]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: secondary,
        ),
        if (folder && item.relativeDirectory.isNotEmpty)
          Text(
            item.relativeDirectory,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: secondary,
          ),
        if (!widget.embedded ||
            widget.source != null ||
            item.availability != 'available')
          Text(
            item.availability == 'available'
                ? item.sourceLabel
                : '${item.sourceLabel} · ${tr(item.availability == 'offline' ? '来源离线' : '需要目录访问权限')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: secondary,
          ),
      ],
    );
    return Material(
      key: ValueKey((item.sourceId, item.key)),
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _open(item),
        child: grid
            ? Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 8),
                child: Column(
                  crossAxisAlignment: artist
                      ? CrossAxisAlignment.center
                      : CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: artist
                          ? Alignment.center
                          : AlignmentDirectional.centerStart,
                      child: artwork,
                    ),
                    const SizedBox(height: 12),
                    labels,
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    artwork,
                    const SizedBox(width: 16),
                    Expanded(child: labels),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final query = _search.text.trim().toLowerCase();
    final view = _catalogView.update(
      items: _items,
      query: query,
      presentation: (widget.kind, activeLanguage),
      titleOf: _title,
    );
    final visible = view.items;
    Widget content(EdgeInsets insets) => LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final textScale = textScaler.scale(16) / 16;
        final width = math.max(
          1.0,
          constraints.maxWidth - insets.horizontal - 40,
        );
        final grid = _layout == 'grid';
        final minimumWidth = 136 + 70 * math.max(0.0, textScale - 1);
        final columns = grid
            ? ((width + 16) / (minimumWidth + 16)).floor().clamp(1, 6)
            : 1;
        final cellWidth = (width - 16 * (columns - 1)) / columns;
        final artSize = grid
            ? widget.kind == LocalBrowseKind.artists
                  ? cellWidth * .82
                  : cellWidth
            : 56.0;
        double lineHeight(TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(
              text: 'Ag 首目录',
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: textScaler,
          )..layout();
          final height = painter.height;
          painter.dispose();
          return height;
        }

        final titleHeight = lineHeight(theme.textStyles.subtitle) * 2;
        final summaryHeight = lineHeight(theme.textStyles.footnote1);
        final summaryLines =
            1 +
            (view.hasAlbumArtists ? 1 : 0) +
            (widget.kind == LocalBrowseKind.folders && view.hasDirectory
                ? 1
                : 0) +
            (!widget.embedded || widget.source != null || view.hasUnavailable
                ? 1
                : 0);
        // Reserve captions that are actually shown, including offline status.
        final labelHeight = titleHeight + summaryHeight * summaryLines + 8;
        final extent = grid
            ? artSize + labelHeight + 24
            : math.max(80.0, labelHeight + 20);
        _columns = columns;
        _rowExtent = extent + (grid ? 16 : 2);
        _contentTop = insets.top + 8;
        final header = Column(
          key: _headerKey,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.header != null) widget.header!,
            LocalCatalogToolbar(
              count: Text(
                tr(
                  switch (widget.kind) {
                    LocalBrowseKind.albums => '{0} 张专辑',
                    LocalBrowseKind.artists => '{0} 位艺术家',
                    LocalBrowseKind.folders => '{0} 个文件夹',
                  },
                  [visible.length],
                ),
                key: const ValueKey('local-category-count'),
                style: theme.textStyles.footnote1,
              ),
              search: IconButton(
                key: const ValueKey('local-category-search-toggle'),
                tooltip: tr(_searching ? '关闭搜索' : '搜索'),
                onPressed: _searching
                    ? _closeSearch
                    : () => setState(() => _searching = true),
                icon: Icon(
                  _searching ? Icons.close_rounded : Icons.search_rounded,
                ),
              ),
              layout: LocalCatalogLayoutMenu(
                category: widget.kind.value,
                value: _layout,
                onChanged: _changeLayout,
              ),
              sort: LocalCatalogSortMenu(
                category: widget.kind.value,
                value: _sort,
                onChanged: (value) {
                  if (!_loading && value != _sort) _load(sort: value);
                },
              ),
            ),
            if (_searching)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  key: const ValueKey('local-category-search'),
                  controller: _search,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                  decoration: musicSearchDecoration(context, tr('在此列表中搜索')),
                ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_failed)
              TextButton(
                onPressed: () => _load(),
                child: Text(tr('读取失败，点击重试')),
              ),
            if (!_loading && !_failed && visible.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Column(
                  children: [
                    Icon(
                      widget.kind.icon,
                      size: 40,
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      tr(query.isEmpty ? '还没有可浏览的内容，请先添加目录并扫描音乐' : '没有匹配的结果'),
                      textAlign: TextAlign.center,
                    ),
                    if (query.isNotEmpty)
                      TextButton(
                        onPressed: _closeSearch,
                        child: Text(tr('清除搜索')),
                      ),
                  ],
                ),
              ),
          ],
        );

        return BakaPullToRefresh(
          contentPadding: insets,
          onRefresh: _refresh,
          child: CustomScrollView(
            key: PageStorageKey(('local-catalog', widget.kind, widget.source)),
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: insets + const EdgeInsets.fromLTRB(20, 8, 20, 32),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(child: header),
                    SliverGrid(
                      key: ValueKey('local-category-$_layout'),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisExtent: extent,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: grid ? 16 : 2,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _categoryTile(
                          context,
                          visible[index],
                          grid: grid,
                          artSize: artSize,
                        ),
                        childCount: visible.length,
                        findChildIndexCallback: (key) {
                          if (key is! ValueKey<(String, String)>) return null;
                          return view.indexOf(key.value);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    if (widget.embedded) {
      return content(
        EdgeInsets.only(bottom: WorkspaceDockInsets.bottomOf(context)),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: MiuixScaffold(
        containerColor: localWorkspaceSurface(context),
        topBar: WallpaperSmallTopAppBar(
          title: tr(widget.kind.label),
          navigationIcon: IconButton(
            tooltip: tr('返回'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
        ),
        content: (padding) => AdaptivePageBody(
          padding: padding,
          maxWidth: 960,
          builder: (context, insets) => content(insets),
        ),
      ),
    );
  }
}
