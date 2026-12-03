import '../../widgets/baka_pull_to_refresh.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../ui/shell/workspace_content_body.dart';
import '../../widgets/alphabetic_list_view.dart';
import '../../widgets/baka_card.dart';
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
  bool _loading = true, _failed = false, _opening = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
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
      _load();
    }
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final items = await widget.library.collectionIndex(
        widget.kind.value,
        source: widget.source,
      );
      if (mounted && request == _request) setState(() => _items = items);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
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
      _opening = false;
    }
  }

  String _title(LocalCollectionSummary item) => item.title.isEmpty
      ? tr('未知专辑')
      : widget.kind == LocalBrowseKind.folders &&
            item.relativeDirectory.isNotEmpty
      ? item.relativeDirectory.split('/').last
      : item.title;

  Future<void> _refresh() async {
    try {
      await Future.wait([
        if (widget.onRefresh != null) widget.onRefresh!(),
        Future<void>.delayed(const Duration(milliseconds: 1100)),
      ]);
      if (mounted) await _load();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.embedded
        ? _buildPage(context)
        : ThemeWallpaper(child: Builder(builder: _buildPage));
  }

  Widget _buildPage(BuildContext context) {
    final theme = MiuixTheme.of(context);
    Widget content(EdgeInsets insets) => BakaPullToRefresh(
      contentPadding: insets,
      onRefresh: _refresh,
      child: AlphabeticListView<LocalCollectionSummary>(
        items: _items,
        label: _title,
        padding: insets + const EdgeInsets.fromLTRB(20, 8, 20, 32),
        header: Padding(
          padding: EdgeInsets.only(bottom: widget.embedded ? 4 : 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.header != null) widget.header!,
              if (!widget.embedded)
                Text(
                  tr(widget.source == null ? '全部音乐' : '当前目录'),
                  style: theme.textStyles.footnote1,
                ),
              if (!widget.embedded) const SizedBox(height: 8),
              if (_failed)
                TextButton(onPressed: _load, child: Text(tr('读取失败，点击重试'))),
              if (!_loading && !_failed && _items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Text(
                    tr('还没有可浏览的内容，添加音乐目录后再来看看。'),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
        itemBuilder: (context, item) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: BakaCard(
            key: ValueKey((item.sourceId, item.key)),
            insideMargin: const EdgeInsets.all(14),
            // Keep the interactive subtree mounted while preparing a route.
            // MiuixCard changes its subtree when onPressed becomes null.
            onPressed: () => _open(item),
            child: Row(
              children: [
                LocalCollectionArtwork(
                  library: widget.library,
                  identity: (item.sourceId, item.key, _request),
                  loadFirst: () =>
                      widget.library.metadataByIds([item.firstAssetId]),
                  label: _title(item),
                  icon: widget.kind.icon,
                  size: 72,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title(item),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textStyles.subtitle,
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tr('{0} 首', [item.trackCount]),
                        style: theme.textStyles.footnote1,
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
                          style: theme.textStyles.footnote1.copyWith(
                            color: theme.colors.onSurfaceVariantSummary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  color: theme.colors.onSurfaceVariantSummary,
                ),
              ],
            ),
          ),
        ),
      ),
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
