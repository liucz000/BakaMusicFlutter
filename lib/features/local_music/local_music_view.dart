import 'local_folders_page.dart';
import 'local_albums_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_music_session.dart';
import '../../widgets/baka_card.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import 'local_playlists_page.dart';
import 'local_artists_page.dart';
import 'local_import_panel.dart';
import 'local_track_list.dart';
import 'local_source_browser.dart';

/// Shared local workspace body. Parent owns the session, platform picker and
/// playback binding. No native grants or sources are created merely by mounting.
class LocalMusicView extends StatefulWidget {
  const LocalMusicView({
    super.key,
    required this.session,
    required this.onChooseDirectory,
    required this.onChooseSource,
    required this.onPlay,
    this.onPlayQueue,
    this.importLabel = '选择音乐目录',
    this.sourceLabel = '切换来源',
    this.description = '选择音乐目录后导入；已有来源可直接浏览。',
  });
  final LocalMusicSession session;
  final String importLabel, sourceLabel, description;
  final Future<void> Function() onChooseDirectory;
  final Future<void> Function() onChooseSource;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;
  @override
  State<LocalMusicView> createState() => _LocalMusicViewState();
}

class _LocalMusicViewState extends State<LocalMusicView> {
  bool _busy = false, _failed = false;
  int _operation = 0;
  bool _allFavorites = false;
  @override
  void didUpdateWidget(LocalMusicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _operation++;
      _allFavorites = false;
      _busy = _failed = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final operation = ++_operation;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
    } catch (_) {
      if (mounted && operation == _operation) setState(() => _failed = true);
    } finally {
      if (mounted && operation == _operation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final disabled = _busy || session.busy;
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BakaCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr('本地音乐'),
                    style: MiuixTheme.of(context).textStyles.title3,
                  ),
                  const SizedBox(height: 8),
                  Text(tr(widget.description)),
                  if (_failed || session.error != null) ...[
                    const SizedBox(height: 8),
                    Text(tr('操作失败，请检查目录访问状态后重试。')),
                  ],
                  if (_busy) Text(tr('正在处理…')),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      MiuixTextButton(
                        tr(widget.importLabel),
                        minHeight: 48,
                        onPressed: disabled
                            ? null
                            : () => _run(widget.onChooseDirectory),
                      ),
                      MiuixTextButton(
                        tr(widget.sourceLabel),
                        minHeight: 48,
                        onPressed: disabled
                            ? null
                            : () => _run(widget.onChooseSource),
                      ),
                      MiuixTextButton(
                        tr(_allFavorites ? '返回来源曲目' : '全部本地收藏'),
                        minHeight: 48,
                        onPressed: disabled
                            ? null
                            : () => setState(
                                () => _allFavorites = !_allFavorites,
                              ),
                      ),
                      if (session.selected != null)
                        MiuixTextButton(
                          tr('文件夹'),
                          minHeight: 48,
                          onPressed: disabled
                              ? null
                              : () => Navigator.of(context).push(
                                  AdaptivePageRoute<void>(
                                    builder: (_) => LocalFoldersPage(
                                      library: session.library,
                                      source: session.selected!.id,
                                      onPlay: widget.onPlay,
                                      onPlayQueue: widget.onPlayQueue,
                                    ),
                                  ),
                                ),
                        ),
                      if (session.selected != null)
                        MiuixTextButton(
                          tr('专辑'),
                          minHeight: 48,
                          onPressed: disabled
                              ? null
                              : () => Navigator.of(context).push(
                                  AdaptivePageRoute<void>(
                                    builder: (_) => LocalAlbumsPage(
                                      library: session.library,
                                      source: session.selected!.id,
                                      onPlay: widget.onPlay,
                                      onPlayQueue: widget.onPlayQueue,
                                    ),
                                  ),
                                ),
                        ),
                      if (session.selected != null)
                        MiuixTextButton(
                          tr('艺术家'),
                          minHeight: 48,
                          onPressed: disabled
                              ? null
                              : () => Navigator.of(context).push(
                                  AdaptivePageRoute<void>(
                                    builder: (_) => LocalArtistsPage(
                                      library: session.library,
                                      source: session.selected!.id,
                                      onPlay: widget.onPlay,
                                      onPlayQueue: widget.onPlayQueue,
                                    ),
                                  ),
                                ),
                        ),
                      MiuixTextButton(
                        tr('本地歌单'),
                        minHeight: 48,
                        onPressed: () => Navigator.of(context).push(
                          AdaptivePageRoute<void>(
                            builder: (_) => LocalPlaylistsPage(
                              library: session.library,
                              onPlay: widget.onPlay,
                              onPlayQueue: widget.onPlayQueue,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  LocalSourceBrowser(
                    key: ObjectKey(session),
                    library: session.library,
                    selectedId: session.selected?.id,
                    revision: session.revision,
                    disabled: disabled,
                    onSelect: (id) => _run(() async {
                      await session.selectSource(id);
                      if (mounted && identical(session, widget.session)) {
                        setState(() => _allFavorites = false);
                      }
                    }),
                  ),
                ],
              ),
            ),
          ),
          if (session.showImportProgress) ...[
            const SizedBox(height: 12),
            LocalImportPanel(
              controller: session.importer,
              onRestart: disabled ? null : () => _run(widget.onChooseDirectory),
            ),
          ],
        ],
      );
      final selected = session.selected;
      if (selected == null && !_allFavorites) {
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [header, const SizedBox(height: 24), Text(tr('尚未选择本地来源'))],
        );
      }
      return LocalTrackList(
        key: ObjectKey(session),
        library: session.library,
        source: _allFavorites ? null : selected!.id,
        revision: session.revision,
        header: header,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
      );
    },
  );
}
