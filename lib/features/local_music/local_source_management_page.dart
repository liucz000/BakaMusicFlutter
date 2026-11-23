import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/strings.dart';
import '../../services/local_library_service.dart';
import '../../services/local_music_session.dart';
import '../../services/local_music_runtime.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';
import '../../widgets/baka_card.dart';
import 'local_source_browser.dart';
import 'local_workspace_surface.dart';

class LocalSourceManagementPage extends StatefulWidget {
  const LocalSourceManagementPage({
    super.key,
    required this.session,
    required this.onChooseDirectory,
    required this.onSelect,
    this.onScanDevice,
  });

  final LocalMusicSession session;
  final Future<void> Function() onChooseDirectory;
  final Future<void> Function(String) onSelect;
  final Future<void> Function()? onScanDevice;

  @override
  State<LocalSourceManagementPage> createState() =>
      _LocalSourceManagementPageState();
}

class _LocalSourceManagementPageState extends State<LocalSourceManagementPage> {
  bool _busy = false;
  bool _confirming = false;
  String? _feedback;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || widget.session.busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _feedback = tr('操作未完成，请重试。原文件未被删除。'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manage(LocalSource source, {required bool remove}) =>
      _run(() async {
        final count = remove
            ? null
            : await widget.session.library.missingCount(source.id);
        if (!mounted) return;
        if (count == 0) {
          setState(() => _feedback = tr('没有需要清理的缺失歌曲。若文件已移动，请先重新扫描目录。'));
          return;
        }
        setState(() => _confirming = true);
        final confirmed =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(tr(remove ? '移除目录？' : '清理缺失歌曲？')),
                content: Text(
                  remove
                      ? tr(
                          '将从曲库移除“{0}”及其中的歌曲记录。相关收藏和歌单条目也会移除，歌单本身保留。不会删除原文件；以后可重新添加目录。',
                          [source.label],
                        )
                      : tr(
                          '将清理“{0}”中 {1} 首已确认缺失的歌曲，以及对应的收藏和歌单条目。不会删除原文件；权限不足或离线的目录不会被清理。',
                          [source.label, count],
                        ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(tr('取消')),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(tr(remove ? '移除目录' : '确认清理')),
                  ),
                ],
              ),
            ).whenComplete(() {
              if (mounted) setState(() => _confirming = false);
            });
        if (!mounted || confirmed != true) return;
        final removed = await widget.session.manageSource(
          source.id,
          remove: remove,
        );
        if (!mounted) return;
        setState(
          () => _feedback = remove
              ? tr('已移除目录，原文件未被删除。')
              : tr('已清理 {0} 首缺失歌曲，原文件未被删除。', [removed]),
        );
      });

  @override
  Widget build(BuildContext context) =>
      ThemeWallpaper(child: Builder(builder: _buildPage));

  Widget _buildPage(BuildContext context) => AnimatedBuilder(
    animation: widget.session,
    builder: (context, _) {
      final disabled = _busy || widget.session.busy;
      final theme = MiuixTheme.of(context);
      return Material(
        type: MaterialType.transparency,
        child: MiuixScaffold(
          containerColor: localWorkspaceSurface(context),
          topBar: WallpaperSmallTopAppBar(
            title: tr('管理音乐目录'),
            navigationIcon: IconButton(
              tooltip: tr('返回'),
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back),
            ),
          ),
          content: (padding) => AdaptivePageBody(
            padding: padding,
            builder: (context, insets) => ListView(
              padding: insets + const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                BakaCard(
                  insideMargin: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.library_music_outlined,
                        size: 32,
                        color: theme.colors.primary,
                      ),
                      const SizedBox(height: 20),
                      Text(
                        tr('音乐所在的地方'),
                        style: theme.textStyles.title2.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr(
                          widget.onScanDevice != null
                              ? '查找设备上的音频，直接播放原文件'
                              : '选择设备上的文件夹，直接播放原文件',
                        ),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                      const SizedBox(height: 24),
                      MiuixButton(
                        minHeight: 48,
                        colors: MiuixButtonDefaults.buttonColorsPrimary(
                          context,
                        ),
                        onPressed: disabled
                            ? null
                            : () => _run(
                                widget.onScanDevice ?? widget.onChooseDirectory,
                              ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.create_new_folder_outlined,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                tr(
                                  widget.onScanDevice != null
                                      ? '扫描设备音乐'
                                      : '添加音乐目录',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onScanDevice != null) ...[
                  const SizedBox(height: 12),
                  BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: Column(
                      children: [
                        MiuixArrowPreference(
                          title: tr('添加音乐目录'),
                          summary: tr('选择其他文件夹中的音乐'),
                          onClick: disabled
                              ? null
                              : () => _run(widget.onChooseDirectory),
                        ),
                        MiuixArrowPreference(
                          title: tr('扫描未收录的文件'),
                          summary: tr('允许所有文件访问后，扫描内部存储中的音乐'),
                          onClick: disabled
                              ? null
                              : () => _run(
                                  () => LocalMusicRuntime.scanStorage(
                                    widget.session,
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (LocalMusicRuntime.supportsCopyImport) ...[
                  const SizedBox(height: 12),
                  BakaCard(
                    insideMargin: EdgeInsets.zero,
                    child: MiuixArrowPreference(
                      title: tr('复制导入音乐'),
                      summary: tr('选择音乐文件并复制到应用内，占用额外空间；原文件保持不变'),
                      onClick: disabled
                          ? null
                          : () => _run(
                              () => LocalMusicRuntime.importCopies(
                                widget.session,
                              ),
                            ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if ((_busy && !_confirming) || _feedback != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: BakaCard(
                      insideMargin: const EdgeInsets.all(16),
                      child: Semantics(
                        liveRegion: true,
                        child: Row(
                          children: [
                            if (_busy)
                              SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: theme.colors.primary,
                                ),
                              )
                            else
                              Icon(
                                Icons.info_outline_rounded,
                                size: 20,
                                color: theme.colors.primary,
                              ),
                            const SizedBox(width: 12),
                            Expanded(child: Text(_feedback ?? tr('正在处理…'))),
                          ],
                        ),
                      ),
                    ),
                  ),
                LocalSourceBrowser(
                  initiallyExpanded: true,
                  library: widget.session.library,
                  selectedId: widget.session.selected?.id,
                  revision: widget.session.revision,
                  disabled: disabled,
                  onSelect: (id) => _run(() => widget.onSelect(id)),
                  onRemove: (source) => _manage(source, remove: true),
                  onCleanMissing: (source) => _manage(source, remove: false),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
