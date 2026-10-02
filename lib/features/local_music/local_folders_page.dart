import '../../widgets/track_artwork.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'local_workspace_surface.dart';
import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../widgets/baka_card.dart';
import 'local_track_list.dart';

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
  final Future<void> Function(List<Track>)? onPlayQueue;
  @override
  State<LocalFoldersPage> createState() => _LocalFoldersPageState();
}

class _LocalFoldersPageState extends State<LocalFoldersPage> {
  final _scroll = ScrollController();
  final _previous = <String?>[];
  String? _cursor;
  List<LocalFolder> _folders = const [];
  bool _loading = true, _failed = false;
  int _request = 0;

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
      _cursor = null;
      _previous.clear();
      _folders = const [];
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
      final rows = await widget.library.foldersPage(
        widget.source,
        afterId: _cursor,
      );
      if (!mounted || request != _request) return;
      setState(() => _folders = rows);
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
      title: tr('文件夹'),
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
                if (!_loading && !_failed && _folders.isEmpty)
                  Text(tr('暂无文件夹信息，已有曲目仍可在歌曲列表查看。')),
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
                      onPressed: _loading || _failed || _folders.length < 50
                          ? null
                          : () {
                              _previous.add(_cursor);
                              _cursor = _folders.last.directoryId;
                              _load();
                            },
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (!_loading && !_failed)
            for (final folder in _folders)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: BakaCard(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Row(
                      children: [
                        TrackArtwork(
                          placeholderLabel: folder.relativeDirectory.isEmpty
                              ? tr('根目录')
                              : folder.relativeDirectory,
                          placeholderIcon: Icons.folder_open_rounded,
                        ),
                        Expanded(
                          child: MiuixArrowPreference(
                            title: folder.relativeDirectory.isEmpty
                                ? tr('根目录')
                                : folder.relativeDirectory,
                            summary: tr('{0} 首', [folder.trackCount]),
                            onClick: () => Navigator.of(context).push(
                              AdaptivePageRoute<void>(
                                builder: (context) => MiuixScaffold(
                                  containerColor: localWorkspaceSurface(
                                    context,
                                  ),
                                  topBar: MiuixSmallTopAppBar(
                                    title: (folder.relativeDirectory.isEmpty
                                        ? tr('根目录')
                                        : folder.relativeDirectory),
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
                                        folder: folder,
                                        onPlay: widget.onPlay,
                                        onPlayQueue: widget.onPlayQueue,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    ),
  );
}
