import '../../widgets/baka_pull_to_refresh.dart';
import '../../widgets/baka_card.dart';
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

class LocalAlbumsPage extends StatefulWidget {
  const LocalAlbumsPage({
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
  State<LocalAlbumsPage> createState() => _LocalAlbumsPageState();
}

class _LocalAlbumsPageState extends State<LocalAlbumsPage> {
  List<LocalAlbumGroup> _albums = const [];
  bool _loading = true, _failed = false;
  int _request = 0;
  bool _opening = false;

  Future<void> _open(LocalAlbumGroup item) async {
    if (_opening) return;
    _opening = true;
    final request = _request;
    try {
      await openLocalTrackCollection(
        context,
        library: widget.library,
        source: widget.source,
        album: item,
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
  void didUpdateWidget(LocalAlbumsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.library != widget.library) {
      _albums = const [];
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
      final rows = <LocalAlbumGroup>[];
      String? cursor;
      while (true) {
        final page = await widget.library.albumGroupsPage(
          widget.source,
          afterKey: cursor,
        );
        if (!mounted || request != _request) return;
        rows.addAll(page);
        if (page.length < 50 || page.last.key == cursor) break;
        if (rows.length > 50000) throw StateError('Category index too large');
        cursor = page.last.key;
      }
      setState(() => _albums = rows);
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
      title: tr('专辑'),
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
        child: AlphabeticListView<LocalAlbumGroup>(
          items: _albums,
          label: (item) => item.displayAlbum ?? tr('未知专辑'),
          padding: insets + const EdgeInsets.fromLTRB(20, 8, 12, 24),
          header: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              children: [
                if (_loading) const LinearProgressIndicator(),
                if (_failed)
                  TextButton(onPressed: _load, child: Text(tr('读取失败，点击重试'))),
                if (!_loading && !_failed && _albums.isEmpty)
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
                      identity: (widget.source, item.key, _request),
                      loadFirst: () => widget.library.albumGroupTracks(
                        widget.source,
                        item.key,
                        limit: 1,
                      ),
                      label: item.displayAlbum ?? tr('未知专辑'),
                      icon: Icons.album_rounded,
                      size: 50,
                    ),
                    Expanded(
                      child: MiuixArrowPreference(
                        title: item.displayAlbum ?? tr('未知专辑'),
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
