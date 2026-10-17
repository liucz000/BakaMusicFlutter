import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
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
  });
  final LocalLibraryService library;
  final LocalBrowseKind kind;
  final String? source;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;

  @override
  State<LocalBrowsePage> createState() => _LocalBrowsePageState();
}

class _LocalBrowsePageState extends State<LocalBrowsePage> {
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
        oldWidget.kind != widget.kind) {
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
    setState(() => _opening = true);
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
      if (mounted) setState(() => _opening = false);
    }
  }

  String _title(LocalCollectionSummary item) => item.title.isEmpty
      ? tr('未知专辑')
      : widget.kind == LocalBrowseKind.folders &&
            item.relativeDirectory.isNotEmpty
      ? item.relativeDirectory.split('/').last
      : item.title;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: MiuixScaffold(
        containerColor: localWorkspaceSurface(context),
        topBar: MiuixSmallTopAppBar(
          title: tr(widget.kind.label),
          navigationIcon: IconButton(
            tooltip: tr('返回'),
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          actions: [
            IconButton(
              tooltip: tr('刷新'),
              onPressed: _loading || _opening ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        content: (padding) => AdaptivePageBody(
          padding: padding,
          maxWidth: 960,
          builder: (context, insets) => RefreshIndicator(
            onRefresh: _load,
            child: AlphabeticListView<LocalCollectionSummary>(
              items: _items,
              label: _title,
              padding: insets + const EdgeInsets.fromLTRB(20, 8, 20, 32),
              header: Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr(widget.source == null ? '全部音乐' : '当前目录'),
                      style: theme.textStyles.footnote1,
                    ),
                    const SizedBox(height: 8),
                    if (_loading) const LinearProgressIndicator(),
                    if (_failed)
                      TextButton(
                        onPressed: _load,
                        child: Text(tr('读取失败，点击重试')),
                      ),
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
                  insideMargin: const EdgeInsets.all(14),
                  onPressed: _loading || _failed || _opening
                      ? null
                      : () => _open(item),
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
          ),
        ),
      ),
    );
  }
}
