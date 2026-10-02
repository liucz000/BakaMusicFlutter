import '../../widgets/track_artwork.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'local_workspace_surface.dart';
import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'local_track_list.dart';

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
  final Future<void> Function(List<Track>)? onPlayQueue;
  @override
  State<LocalAlbumsPage> createState() => _LocalAlbumsPageState();
}

class _LocalAlbumsPageState extends State<LocalAlbumsPage> {
  final _scroll = ScrollController();
  final _previous = <String?>[];
  String? _cursor;
  List<LocalAlbumGroup> _albums = const [];
  bool _loading = true, _failed = false;
  int _request = 0;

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
      _cursor = null;
      _previous.clear();
      _albums = const [];
      _load();
    }
  }

  @override
  void dispose() {
    _request++;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows = await widget.library.albumGroupsPage(
        widget.source,
        afterKey: _cursor,
      );
      if (!mounted || request != _request) return;
      setState(() => _albums = rows);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => MiuixScaffold(
    containerColor: localWorkspaceSurface(context),
    topBar: MiuixSmallTopAppBar(
      title: tr('专辑'),
      navigationIcon: IconButton(
        tooltip: tr('返回'),
        onPressed: () => Navigator.of(context).pop(),
        icon: const Icon(Icons.arrow_back),
      ),
    ),
    content: (padding) => AdaptivePageBody(
      padding: padding,
      builder: (context, insets) => ListView(
        controller: _scroll,
        padding: insets + const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_loading) Text(tr('正在读取曲目…')),
                if (_failed) Text(tr('曲目读取失败，请重试。')),
                if (!_loading && !_failed && _albums.isEmpty) Text(tr('暂无专辑')),
                Wrap(
                  spacing: 8,
                  children: [
                    MiuixTextButton(
                      tr(_failed ? '重试' : '刷新'),
                      onPressed: _loading
                          ? null
                          : () {
                              if (!_failed) {
                                _cursor = null;
                                _previous.clear();
                              }
                              _load();
                            },
                    ),
                    MiuixTextButton(
                      tr('上一页'),
                      onPressed: _loading || _previous.isEmpty
                          ? null
                          : () {
                              _cursor = _previous.removeLast();
                              _load();
                            },
                    ),
                    MiuixTextButton(
                      tr('下一页'),
                      onPressed: _loading || _failed || _albums.length < 50
                          ? null
                          : () {
                              _previous.add(_cursor);
                              _cursor = _albums.last.key;
                              _load();
                            },
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!_loading && !_failed)
            LayoutBuilder(
              builder: (context, bounds) {
                final columns = MediaQuery.textScalerOf(context).scale(1) > 1.3
                    ? 1
                    : bounds.maxWidth >= 650
                    ? 3
                    : 2;
                final width = (bounds.maxWidth - (columns - 1) * 16) / columns;
                return Wrap(
                  spacing: 16,
                  runSpacing: 24,
                  children: [
                    for (final album in _albums)
                      SizedBox(
                        width: width,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(22),
                            onTap: () => Navigator.of(context).push(
                              AdaptivePageRoute<void>(
                                builder: (context) => MiuixScaffold(
                                  containerColor: localWorkspaceSurface(
                                    context,
                                  ),
                                  topBar: MiuixSmallTopAppBar(
                                    title: (album.displayAlbum ?? tr('未知专辑')),
                                    navigationIcon: IconButton(
                                      tooltip: tr('返回'),
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                      icon: const Icon(Icons.arrow_back),
                                    ),
                                  ),
                                  content: (padding) => AdaptivePageBody(
                                    padding: padding,
                                    builder: (_, insets) => Padding(
                                      padding: insets,
                                      child: LocalTrackList(
                                        library: widget.library,
                                        source: widget.source,
                                        album: album,
                                        onPlay: widget.onPlay,
                                        onPlayQueue: widget.onPlayQueue,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TrackArtwork(
                                  placeholderLabel:
                                      album.displayAlbum ?? tr('未知专辑'),
                                  size: width,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  album.displayAlbum ?? tr('未知专辑'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  [
                                    ...album.displayAlbumArtists,
                                    tr('{0} 首', [album.trackCount]),
                                  ].join(' · '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: MiuixTheme.of(context)
                                        .colors
                                        .onSurfaceVariantSummary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    ),
  );
}
