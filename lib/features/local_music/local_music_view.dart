import '../../widgets/baka_menu.dart';
import 'local_browse_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_music_session.dart';
import '../../services/local_music_runtime.dart';
import '../../services/local_library_service.dart';
import '../../widgets/baka_card.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/shell/workspace_content_body.dart';
import 'local_import_panel.dart';
import 'local_track_list.dart';
import 'local_source_browser.dart';
import 'local_source_management_page.dart';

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
    this.onScanDevice,
    this.searchRequest = 0,
    this.importLabel = '添加音乐目录',
    this.sourceLabel = '重新扫描当前目录',
    this.description = '选择设备上的文件夹，直接播放原文件',
  });
  final LocalMusicSession session;
  final int searchRequest;
  final String importLabel, sourceLabel, description;
  final Future<void> Function() onChooseDirectory;
  final Future<void> Function() onChooseSource;
  final Future<void> Function(Track) onPlay;
  final Future<void> Function(List<Track>)? onPlayQueue;
  final Future<void> Function()? onScanDevice;
  @override
  State<LocalMusicView> createState() => _LocalMusicViewState();
}

class _LocalMusicViewState extends State<LocalMusicView> {
  bool _busy = false, _failed = false;
  int _operation = 0;
  bool _allSources = true;
  @override
  void didUpdateWidget(LocalMusicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _operation++;
      _allSources = true;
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

  void _openSources() {
    final session = widget.session;
    final navigator = Navigator.of(context);
    late AdaptivePageRoute<void> route;
    route = AdaptivePageRoute<void>(
      builder: (_) => LocalSourceManagementPage(
        session: session,
        onChooseDirectory: widget.onChooseDirectory,
        onScanDevice: widget.onScanDevice,
        onSelect: (id) async {
          await session.selectSource(id);
          if (mounted && identical(session, widget.session)) {
            setState(() => _allSources = false);
            if (route.isCurrent) navigator.pop();
          }
        },
      ),
    );
    navigator.push(route);
  }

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
          Row(
            children: [
              Expanded(
                child: BakaMenu<String>(
                  tooltip: tr('浏览范围'),
                  selected: _allSources ? 'all' : 'current',
                  items: [
                    BakaMenuItem('all', tr('全部音乐')),
                    BakaMenuItem(
                      'current',
                      selected?.label ?? tr('当前目录'),
                      enabled: selected != null,
                    ),
                  ],
                  onSelected: (value) =>
                      setState(() => _allSources = value == 'all'),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            _allSources
                                ? tr('全部音乐')
                                : selected?.label ?? tr('音乐'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MiuixTheme.of(context).textStyles.title3,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: tr(widget.onScanDevice != null ? '扫描设备音乐' : '添加音乐目录'),
                onPressed: disabled
                    ? null
                    : () =>
                          _run(widget.onScanDevice ?? widget.onChooseDirectory),
                icon: Icon(
                  widget.onScanDevice != null
                      ? Icons.search_rounded
                      : Icons.create_new_folder_outlined,
                ),
              ),
              BakaMenu<String>(
                tooltip: tr('更多操作'),
                enabled: !disabled,
                items: [
                  BakaMenuItem(
                    'add',
                    tr(
                      widget.onScanDevice != null
                          ? '扫描设备音乐'
                          : widget.importLabel,
                    ),
                    icon: Icons.add_rounded,
                  ),
                  if (widget.onScanDevice != null)
                    BakaMenuItem(
                      'folder',
                      tr('添加音乐目录'),
                      icon: Icons.create_new_folder_outlined,
                    ),
                  if (LocalMusicRuntime.supportsCopyImport)
                    BakaMenuItem(
                      'copy',
                      tr('复制导入音乐'),
                      icon: Icons.file_copy_outlined,
                    ),
                  BakaMenuItem(
                    'scan',
                    tr(widget.sourceLabel),
                    icon: Icons.refresh_rounded,
                    enabled: selected != null,
                  ),
                  BakaMenuItem(
                    'sources',
                    tr('管理音乐目录'),
                    icon: Icons.folder_open_outlined,
                  ),
                ],
                onSelected: (value) {
                  if (value == 'add') {
                    _run(widget.onScanDevice ?? widget.onChooseDirectory);
                  } else if (value == 'folder') {
                    _run(widget.onChooseDirectory);
                  } else if (value == 'copy') {
                    _run(() async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: Text(tr('复制导入音乐')),
                          content: Text(tr('选择音乐文件并复制到应用内，占用额外空间；原文件保持不变')),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: Text(tr('取消')),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: Text(tr('继续')),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true && mounted) {
                        await LocalMusicRuntime.importCopies(session);
                      }
                    });
                  } else if (value == 'scan') {
                    _run(widget.onChooseSource);
                  } else {
                    _openSources();
                  }
                },
                child: const SizedBox.square(
                  dimension: 48,
                  child: Icon(Icons.more_horiz_rounded),
                ),
              ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 8),
            BakaCard(
              insideMargin: EdgeInsets.zero,
              child: Row(
                children: [
                  for (final kind in LocalBrowseKind.values)
                    Expanded(
                      child: TextButton(
                        key: ValueKey('local-browse-${kind.value}'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            vertical: 18,
                            horizontal: 4,
                          ),
                        ),
                        onPressed: disabled
                            ? null
                            : () => _open(
                                LocalBrowsePage(
                                  library: session.library,
                                  kind: kind,
                                  source: _allSources ? null : selected.id,
                                  onPlay: widget.onPlay,
                                  onPlayQueue: widget.onPlayQueue,
                                ),
                              ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(kind.icon, size: 25),
                            const SizedBox(height: 8),
                            Text(tr(kind.label), textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (!_allSources &&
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
                        selected.kind == LocalSourceKind.mediaStore
                            ? '请允许访问音频，然后重新扫描。音乐记录、收藏和歌单会保留。'
                            : selected.grantRef?.startsWith(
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
                        selected.kind == LocalSourceKind.mediaStore
                            ? '扫描设备音乐'
                            : selected.grantRef?.startsWith(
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
                              selected.kind != LocalSourceKind.mediaStore &&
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
              compactCompleted: true,
              controller: session.importer,
              onRestart: disabled ? null : () => _run(widget.onChooseDirectory),
            ),
          ],
        ],
      );
      if (selected == null) {
        return ListView(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            12 + WorkspaceDockInsets.bottomOf(context),
          ),
          children: [
            header,
            const SizedBox(height: 48),
            const Icon(Icons.library_music_outlined, size: 48),
            const SizedBox(height: 16),
            Center(
              child: Text(
                tr('把喜欢的音乐带在身边'),
                style: MiuixTheme.of(context).textStyles.title3,
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(tr(widget.description), textAlign: TextAlign.center),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                tr(
                  widget.onScanDevice != null
                      ? '查找设备上的音频，直接播放原文件'
                      : '添加一个音乐目录，就能在这里浏览和播放。',
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: FilledButton.icon(
                onPressed: disabled
                    ? null
                    : () =>
                          _run(widget.onScanDevice ?? widget.onChooseDirectory),
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  tr(
                    widget.onScanDevice != null ? '扫描设备音乐' : widget.importLabel,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: TextButton(
                onPressed: disabled ? null : _openSources,
                child: Text(tr('管理音乐目录')),
              ),
            ),
          ],
        );
      }
      return LocalTrackList(
        key: ObjectKey(session),
        pinnedSearch: true,
        library: session.library,
        source: _allSources ? null : selected.id,
        allSources: _allSources,
        revision: session.revision,
        header: header,
        searchRequest: widget.searchRequest,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
      );
    },
  );
}
