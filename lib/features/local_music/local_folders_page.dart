import '../../widgets/baka_pull_to_refresh.dart';
import '../../widgets/alphabetic_list_view.dart';
import 'local_collection_artwork.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'local_workspace_surface.dart';
import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import 'local_collection_navigation.dart';
import '../../widgets/baka_card.dart';

class LocalFoldersPage extends StatefulWidget {
  const LocalFoldersPage({
    super.key,
    required this.library,
    required this.source,
    required this.onPlay,
    this.onPlayQueue,
  });
  final LocalLibraryService library;
  final String source;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  @override
  State<LocalFoldersPage> createState() => _LocalFoldersPageState();
}

class _LocalFoldersPageState extends State<LocalFoldersPage> {
  List<LocalFolder> _folders = const [];
  bool _loading = true, _failed = false;
  int _request = 0;
  bool _opening = false;

  Future<void> _open(LocalFolder item) async {
    if (_opening) return;
    _opening = true;
    final request = _request;
    try {
      await openLocalTrackCollection(
        context,
        library: widget.library,
        source: widget.source,
        folder: item,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
        detailCount: item.trackCount,
        isCurrent: () => mounted && request == _request,
      );
    } finally {
      _opening = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LocalFoldersPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.library != widget.library) {
      _folders = const [];
      _load();
    }
  }

  @override
  void dispose() {
    _request++;
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows = <LocalFolder>[];
      String? cursor;
      while (true) {
        final page = await widget.library.foldersPage(
          widget.source,
          afterId: cursor,
        );
        if (!mounted || request != _request) return;
        rows.addAll(page);
        if (page.length < 50 || page.last.directoryId == cursor) break;
        if (rows.length > 50000) throw StateError('Category index too large');
        cursor = page.last.directoryId;
      }
      setState(() => _folders = rows);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ThemeWallpaper(child: Builder(builder: _buildPage));

  Widget _buildPage(BuildContext context) => MiuixScaffold(
    containerColor: localWorkspaceSurface(context),
    topBar: WallpaperSmallTopAppBar(
      title: tr('文件夹'),
      navigationIcon: IconButton(
        tooltip: tr('返回'),
        onPressed: () => Navigator.of(context).pop(),
        icon: const Icon(Icons.arrow_back),
      ),
    ),
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => BakaPullToRefresh(
        contentPadding: insets,
        onRefresh: _load,
        child: AlphabeticListView<LocalFolder>(
          items: _folders,
          label: (item) => item.relativeDirectory.isEmpty
              ? tr('根目录')
              : item.relativeDirectory,
          padding: insets + const EdgeInsets.fromLTRB(20, 8, 12, 24),
          header: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_failed)
                  TextButton(onPressed: _load, child: Text(tr('读取失败，点击重试'))),
                if (!_loading && !_failed && _folders.isEmpty)
                  Text(tr('这里还没有内容')),
              ],
            ),
          ),
          itemBuilder: (context, item) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: BakaCard(
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Row(
                  children: [
                    LocalCollectionArtwork(
                      library: widget.library,
                      identity: (widget.source, item.directoryId, _request),
                      loadFirst: () => widget.library.folderTracks(
                        widget.source,
                        item.directoryId,
                        limit: 1,
                      ),
                      label: item.relativeDirectory.isEmpty
                          ? tr('根目录')
                          : item.relativeDirectory,
                      icon: Icons.folder_open_rounded,
                      size: 50,
                    ),
                    Expanded(
                      child: MiuixArrowPreference(
                        title: item.relativeDirectory.isEmpty
                            ? tr('根目录')
                            : item.relativeDirectory,
                        summary: tr('{0} 首', [item.trackCount]),
                        onClick: () => _open(item),
                      ),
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
