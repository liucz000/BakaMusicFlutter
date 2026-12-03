import '../../widgets/baka_menu.dart';
import 'local_browse_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../services/local_music_session.dart';
import '../../services/local_music_runtime.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../ui/shell/workspace_content_body.dart';
import 'local_import_panel.dart';
import 'local_track_list.dart';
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
    this.onRefresh,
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
  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  final Future<void> Function()? onScanDevice;
  final Future<void> Function()? onRefresh;
  @override
  State<LocalMusicView> createState() => _LocalMusicViewState();
}

class _LocalMusicViewState extends State<LocalMusicView>
    with SingleTickerProviderStateMixin {
  bool _busy = false, _failed = false;
  int _operation = 0;
  LocalBrowseKind? _browseKind;
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 4,
      vsync: this,
      animationDuration: const Duration(milliseconds: 280),
    );
    _tabs.addListener(() {
      final kind = _tabs.index == 0
          ? null
          : LocalBrowseKind.values[_tabs.index - 1];
      if (_browseKind != kind) setState(() => _browseKind = kind);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _selectBrowse(LocalBrowseKind? kind) {
    final index = kind == null ? 0 : kind.index + 1;
    if (_tabs.index != index) _tabs.animateTo(index);
    if (_browseKind != kind) setState(() => _browseKind = kind);
  }

  @override
  void didUpdateWidget(LocalMusicView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchRequest != widget.searchRequest) _selectBrowse(null);
    if (oldWidget.session != widget.session) {
      _operation++;
      _browseKind = null;
      _tabs.index = 0;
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
            await navigator.push(
              AdaptivePageRoute<void>(
                builder: (_) => LocalBrowsePage(
                  library: session.library,
                  kind: LocalBrowseKind.folders,
                  source: id,
                  onPlay: widget.onPlay,
                  onPlayQueue: widget.onPlayQueue,
                ),
              ),
            );
          }
        },
      ),
    );
    navigator.push(route);
  }

  Widget _browseNavigation(BuildContext context, Widget more) {
    final theme = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colors.surfaceContainer.withValues(alpha: .65),
                borderRadius: BorderRadius.circular(16),
              ),
              child: TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                dividerColor: Colors.transparent,
                overlayColor: const WidgetStatePropertyAll(Colors.transparent),
                labelColor: theme.colors.primary,
                unselectedLabelColor: theme.colors.onSurfaceVariantSummary,
                labelStyle: theme.textStyles.main.copyWith(
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: theme.textStyles.main.copyWith(
                  fontWeight: FontWeight.w400,
                ),
                labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                indicatorSize: TabBarIndicatorSize.tab,
                indicatorPadding: const EdgeInsets.all(4),
                indicator: BoxDecoration(
                  color: theme.colors.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                onTap: (index) {
                  FocusManager.instance.primaryFocus?.unfocus();
                  _selectBrowse(
                    index == 0 ? null : LocalBrowseKind.values[index - 1],
                  );
                },
                tabs: [
                  for (final kind in <LocalBrowseKind?>[
                    null,
                    ...LocalBrowseKind.values,
                  ])
                    Tab(
                      key: ValueKey('local-browse-${kind?.value ?? 'songs'}'),
                      text: tr(kind?.label ?? '歌曲'),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          more,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) {
      final session = widget.session;
      final disabled = _busy || session.busy;
      final selected = session.selected;
      final more = BakaMenu<String>(
        tooltip: tr('更多操作'),
        enabled: !disabled,
        items: [
          BakaMenuItem(
            'add',
            tr(widget.onScanDevice != null ? '扫描设备音乐' : widget.importLabel),
            icon: Icons.add_rounded,
          ),
          if (widget.onScanDevice != null)
            BakaMenuItem(
              'folder',
              tr('添加音乐目录'),
              icon: Icons.create_new_folder_outlined,
            ),
          if (LocalMusicRuntime.supportsCopyImport)
            BakaMenuItem('copy', tr('复制导入音乐'), icon: Icons.file_copy_outlined),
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
          child: Icon(Icons.more_vert_rounded),
        ),
      );
      final header = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            Align(alignment: Alignment.centerRight, child: more),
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
        collapsibleSearch: true,
        onRefresh: widget.onRefresh,
        onSearch: () {
          _selectBrowse(null);
        },
        searchFooter: _browseNavigation(context, more),
        browseIndex: _browseKind == null ? 0 : _browseKind!.index + 1,
        browseController: _tabs,
        browsePages: [
          for (final kind in LocalBrowseKind.values)
            LocalBrowsePage(
              key: ValueKey((kind, session)),
              embedded: true,
              header: header,
              revision: session.revision,
              onRefresh: widget.onRefresh,
              library: session.library,
              kind: kind,
              source: null,
              onPlay: widget.onPlay,
              onPlayQueue: widget.onPlayQueue,
            ),
        ],
        library: session.library,
        source: null,
        allSources: true,
        revision: session.revision,
        header: header,
        searchRequest: widget.searchRequest,
        onPlay: widget.onPlay,
        onPlayQueue: widget.onPlayQueue,
      );
    },
  );
}
