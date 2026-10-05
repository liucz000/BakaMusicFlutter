import '../library/library_stat_card.dart';
import 'local_folders_page.dart';
import 'local_albums_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_music_session.dart';
import '../../services/local_library_service.dart';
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
    this.searchRequest = 0,
    this.importLabel = '选择音乐目录',
    this.sourceLabel = '切换来源',
    this.description = '选择音乐目录后导入；已有来源可直接浏览。',
  });
  final LocalMusicSession session;
  final int searchRequest;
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
  bool _allSources = false;
  @override
  void didUpdateWidget(LocalMusicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _operation++;
      _allFavorites = false;
      _allSources = false;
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

  void _open(Widget page) =>
      Navigator.of(context).push(AdaptivePageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final disabled = _busy || session.busy;
      final selected = session.selected;
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(tr('当前来源')),
                selected: !_allSources && !_allFavorites,
                onSelected: disabled || selected == null
                    ? null
                    : (_) => setState(() {
                        _allSources = false;
                        _allFavorites = false;
                      }),
              ),
              ChoiceChip(
                label: Text(tr('全部来源')),
                selected: _allSources && !_allFavorites,
                onSelected: disabled
                    ? null
                    : (_) => setState(() {
                        _allSources = true;
                        _allFavorites = false;
                      }),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, bounds) {
              final columns = bounds.maxWidth >= 650 ? 4 : 2;
              final entries = <(String, IconData, VoidCallback?)>[
                (
                  tr(_allFavorites ? '歌曲' : '收藏'),
                  Icons.favorite_rounded,
                  disabled
                      ? null
                      : () => setState(() => _allFavorites = !_allFavorites),
                ),
                (
                  tr('专辑'),
                  Icons.album_rounded,
                  disabled || selected == null || _allSources
                      ? null
                      : () => _open(
                          LocalAlbumsPage(
                            library: session.library,
                            source: selected.id,
                            onPlay: widget.onPlay,
                            onPlayQueue: widget.onPlayQueue,
                          ),
                        ),
                ),
                (
                  tr('艺术家'),
                  Icons.person_outline_rounded,
                  disabled || selected == null || _allSources
                      ? null
                      : () => _open(
                          LocalArtistsPage(
                            library: session.library,
                            source: selected.id,
                            onPlay: widget.onPlay,
                            onPlayQueue: widget.onPlayQueue,
                          ),
                        ),
                ),
                (
                  tr('文件夹'),
                  Icons.folder_open_rounded,
                  disabled || selected == null || _allSources
                      ? null
                      : () => _open(
                          LocalFoldersPage(
                            library: session.library,
                            source: selected.id,
                            onPlay: widget.onPlay,
                            onPlayQueue: widget.onPlayQueue,
                          ),
                        ),
                ),
              ];
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < entries.length; i++)
                    SizedBox(
                      width: (bounds.maxWidth - (columns - 1) * 10) / columns,
                      child: LibraryStatCard(
                        label: entries[i].$1,
                        icon: entries[i].$2,
                        onPressed: entries[i].$3,
                        selected: i == 0 && _allFavorites,
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          BakaCard(
            child: ExpansionTile(
              key: ObjectKey(session),
              initiallyExpanded: selected == null,
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: const EdgeInsets.symmetric(horizontal: 16),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              leading: const Icon(Icons.tune_rounded, size: 22),
              title: Text(
                tr('音乐来源'),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: selected == null
                  ? null
                  : Text(
                      selected.availability == LocalSourceAvailability.available
                          ? selected.label
                          : tr('{0} · {1}', [
                              selected.label,
                              localSourceStatus(selected),
                            ]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
              children: [
                Text(
                  tr(widget.description),
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.5,
                    color: MiuixTheme.of(context)
                        .colors
                        .onSurfaceVariantSummary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    MiuixTextButton(
                      tr(widget.importLabel),
                      minHeight: 48,
                      onPressed: disabled
                          ? null
                          : () => _run(widget.onChooseDirectory),
                    ),
                    MiuixTextButton(
                      tr(
                        selected?.grantRef?.startsWith(
                                  'android-original-document-v1:',
                                ) ==
                                true
                            ? '重新选择原文件'
                            : widget.sourceLabel,
                      ),
                      minHeight: 48,
                      onPressed: disabled
                          ? null
                          : () => _run(widget.onChooseSource),
                    ),
                    MiuixTextButton(
                      tr('本地歌单'),
                      minHeight: 48,
                      onPressed: () => _open(
                        LocalPlaylistsPage(
                          library: session.library,
                          onPlay: widget.onPlay,
                          onPlayQueue: widget.onPlayQueue,
                        ),
                      ),
                    ),
                  ],
                ),
                LocalSourceBrowser(
                  key: ObjectKey(session),
                  library: session.library,
                  selectedId: selected?.id,
                  revision: session.revision,
                  disabled: disabled,
                  onSelect: (id) => _run(() async {
                    await session.selectSource(id);
                    if (mounted && identical(session, widget.session)) {
                      setState(() {
                        _allFavorites = false;
                        _allSources = false;
                      });
                    }
                  }),
                ),
              ],
            ),
          ),
          if (!_allFavorites &&
              !_allSources &&
              selected != null &&
              selected.availability != LocalSourceAvailability.available) ...[
            const SizedBox(height: 12),
            BakaCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      localSourceStatus(selected),
                      style: MiuixTheme.of(context).textStyles.subtitle,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      tr(
                        selected.grantRef?.startsWith(
                                  'android-original-document-v1:',
                                ) ==
                                true
                            ? '请重新选择原音乐文件并允许访问。音乐记录、收藏和歌单会保留。'
                            : selected.availability ==
                                  LocalSourceAvailability.permissionRequired
                            ? '请重新选择原音乐目录并允许访问。已加入曲库的音乐记录会保留。'
                            : '请检查存储设备是否连接，然后重新扫描。已加入曲库的音乐记录会保留。',
                      ),
                    ),
                    const SizedBox(height: 8),
                    MiuixTextButton(
                      tr(
                        selected.grantRef?.startsWith(
                                  'android-original-document-v1:',
                                ) ==
                                true
                            ? '重新选择原文件'
                            : selected.availability ==
                                  LocalSourceAvailability.permissionRequired
                            ? widget.importLabel
                            : widget.sourceLabel,
                      ),
                      minHeight: 48,
                      onPressed: disabled
                          ? null
                          : () => _run(
                              selected.grantRef?.startsWith(
                                            'android-original-document-v1:',
                                          ) !=
                                          true &&
                                      selected.grantRef?.startsWith(
                                            LocalLibraryService
                                                .documentTreePrefix,
                                          ) !=
                                          true &&
                                      selected.availability ==
                                          LocalSourceAvailability
                                              .permissionRequired
                                  ? widget.onChooseDirectory
                                  : widget.onChooseSource,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_failed || session.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(tr('操作失败，请检查目录访问状态后重试。')),
            ),
          if (_busy)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(tr('正在处理…')),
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
      if (selected == null && !_allFavorites && !_allSources) {
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          children: [
            header,
            const SizedBox(height: 32),
            Center(child: Text(tr('尚未选择本地来源'))),
          ],
        );
      }
      return LocalTrackList(
        key: ObjectKey(session),
        library: session.library,
        source: _allFavorites || _allSources ? null : selected!.id,
        allSources: _allSources && !_allFavorites,
        revision: session.revision,
        header: header,
        searchRequest: widget.searchRequest,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
      );
    },
  );
}
