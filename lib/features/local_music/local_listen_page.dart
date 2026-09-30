import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import 'local_workspace_surface.dart';

class LocalListenPage extends StatefulWidget {
  const LocalListenPage({
    super.key,
    required this.session,
    required this.onOpenLibrary,
    required this.onAddDirectory,
  });

  final Future<LocalMusicSession> session;
  final VoidCallback onOpenLibrary;
  final Future<void> Function() onAddDirectory;

  @override
  State<LocalListenPage> createState() => _LocalListenPageState();
}

class _LocalListenPageState extends State<LocalListenPage> {
  LocalMusicSession? _session;
  String? _checkedSource;
  int? _checkedRevision;
  int _libraryReadRequest = 0;
  bool? _hasLocalTracks;
  bool _addingDirectory = false;
  bool _addFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_attachSession(widget.session));
  }

  @override
  void didUpdateWidget(LocalListenPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _session?.removeListener(_sessionChanged);
      _session = null;
      _checkedSource = null;
      _checkedRevision = null;
      _hasLocalTracks = null;
      unawaited(_attachSession(widget.session));
    }
  }

  @override
  void dispose() {
    _libraryReadRequest++;
    _session?.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _attachSession(Future<LocalMusicSession> future) async {
    try {
      final session = await future;
      if (!mounted || future != widget.session) return;
      _session = session;
      session.addListener(_sessionChanged);
      _sessionChanged();
    } catch (_) {
      // Keep the neutral library entry points available if opening the library
      // failed; the library tab owns its own retry surface.
    }
  }

  void _sessionChanged() {
    final session = _session;
    final source = session?.selected;
    final revision = session?.revision;
    if (source?.id == _checkedSource && revision == _checkedRevision) return;
    _checkedSource = source?.id;
    _checkedRevision = revision;
    final request = ++_libraryReadRequest;
    if (session == null || source == null) {
      setState(() => _hasLocalTracks = false);
      return;
    }
    setState(() => _hasLocalTracks = null);
    unawaited(
      session.library
          .metadataPage(source.id, limit: 1)
          .then((rows) {
            if (!mounted ||
                request != _libraryReadRequest ||
                !identical(session, _session) ||
                session.revision != revision ||
                session.selected?.id != source.id) {
              return;
            }
            setState(() => _hasLocalTracks = rows.isNotEmpty);
          })
          .catchError((Object _) {
            if (mounted &&
                request == _libraryReadRequest &&
                identical(session, _session)) {
              setState(() => _hasLocalTracks = null);
            }
          }),
    );
  }

  Future<void> _addDirectory() async {
    if (_addingDirectory) return;
    setState(() {
      _addingDirectory = true;
      _addFailed = false;
    });
    try {
      await widget.onAddDirectory();
    } catch (_) {
      if (mounted) setState(() => _addFailed = true);
    } finally {
      if (mounted) setState(() => _addingDirectory = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return MiuixScaffold(
      containerColor: localWorkspaceSurface(context),
      topBar: MiuixSmallTopAppBar(title: tr('听听')),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 960,
        builder: (context, insets) => LayoutBuilder(
          builder: (context, bounds) =>
              ValueListenableBuilder<PlayerQueueSnapshot>(
                valueListenable: PlayerService.instance.queueNotifier,
                builder: (context, queue, _) {
                  final current = queue.current?.isLocal == true
                      ? queue.current
                      : null;
                  return ListView(
                    padding: insets + const EdgeInsets.fromLTRB(20, 12, 20, 28),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tr('留一点时间给喜欢的声音'),
                              style: MiuixTheme.of(context).textStyles.title2,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              tr('你的音乐，随时在这里。添加音乐目录，或先浏览已有曲库。'),
                              style: TextStyle(
                                color: MiuixTheme.of(context)
                                    .colors
                                    .onSurfaceVariantSummary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (current != null)
                        _continueListening(context, queue, current)
                      else
                        _welcomeCard(
                          context,
                          hasTracks: _hasLocalTracks == true,
                          empty: _hasLocalTracks == false,
                          wide: bounds.maxWidth >= 700,
                        ),
                      if (_addFailed) ...[
                        const SizedBox(height: 12),
                        Text(
                          tr('目录未能添加，请重试或从曲库检查来源状态。'),
                          style: TextStyle(
                            color: MiuixTheme.of(context)
                                .colors
                                .onSurfaceVariantSummary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _localPrinciples(context),
                    ],
                  );
                },
              ),
        ),
      ),
    );
  }

  Widget _welcomeCard(
    BuildContext context, {
    required bool hasTracks,
    required bool empty,
    required bool wide,
  }) {
    final theme = MiuixTheme.of(context);
    final icon = Container(
      width: wide ? 96 : 84,
      height: wide ? 96 : 84,
      decoration: BoxDecoration(
        color: theme.colors.primary.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(wide ? 30 : 26),
      ),
      child: Icon(
        Icons.album_rounded,
        size: wide ? 52 : 46,
        color: theme.colors.primary,
      ),
    );
    final copy = Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          tr(empty ? '让音乐住进来' : '从曲库开始'),
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: theme.textStyles.title3.copyWith(
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Text(
            tr('选择设备上的音乐目录。曲库只读取所选目录，原始音频不会被移动或修改。'),
            textAlign: wide ? TextAlign.start : TextAlign.center,
            style: TextStyle(
              height: 1.5,
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ),
        const SizedBox(height: 20),
        Wrap(
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (hasTracks)
              _browseLibraryButton(context, primary: true)
            else
              _addDirectoryButton(context, primary: true),
            if (hasTracks)
              _addDirectoryButton(context)
            else
              _browseLibraryButton(context),
          ],
        ),
      ],
    );
    return BakaCard(
      child: Padding(
        padding: EdgeInsets.all(wide ? 32 : 24),
        child: wide
            ? Row(
                children: [
                  icon,
                  const SizedBox(width: 28),
                  Expanded(child: copy),
                ],
              )
            : Column(children: [icon, const SizedBox(height: 20), copy]),
      ),
    );
  }

  Widget _addDirectoryButton(BuildContext context, {bool primary = false}) =>
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: primary
            ? MiuixButton(
                onPressed: _addingDirectory ? null : _addDirectory,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_addingDirectory) ...[
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                    ] else ...[
                      const Icon(Icons.create_new_folder_outlined, size: 18),
                      const SizedBox(width: 8),
                    ],
                    Text(tr(_addingDirectory ? '正在打开…' : '添加音乐目录')),
                  ],
                ),
              )
            : MiuixTextButton(
                tr('添加音乐目录'),
                minHeight: 48,
                onPressed: _addingDirectory ? null : _addDirectory,
              ),
      );

  Widget _browseLibraryButton(BuildContext context, {bool primary = false}) =>
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: primary
            ? MiuixButton(
                onPressed: widget.onOpenLibrary,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.library_music_rounded, size: 18),
                    const SizedBox(width: 8),
                    Text(tr('浏览曲库')),
                  ],
                ),
              )
            : MiuixTextButton(
                tr('浏览曲库'),
                minHeight: 48,
                onPressed: widget.onOpenLibrary,
              ),
      );

  Widget _continueListening(
    BuildContext context,
    PlayerQueueSnapshot queue,
    Track current,
  ) {
    final theme = MiuixTheme.of(context);
    final player = PlayerService.instance;
    return BakaCard(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: theme.colors.primary.withValues(alpha: .13),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(
                Icons.graphic_eq_rounded,
                color: theme.colors.primary,
                size: 38,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('继续听'), style: theme.textStyles.title3),
                  const SizedBox(height: 5),
                  Text(
                    current.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    current.artists.isEmpty
                        ? tr('本地音乐')
                        : current.artists.join(' / '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.colors.onSurfaceVariantSummary,
                    ),
                  ),
                  if (queue.tracks.length > 1) ...[
                    const SizedBox(height: 3),
                    Text(
                      tr('队列共 {0} 首', [queue.tracks.length]),
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colors.onSurfaceVariantSummary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            StreamBuilder<bool>(
              stream: player.playingStream,
              initialData: player.isPlaying,
              builder: (context, snapshot) => IconButton.filled(
                tooltip: tr(snapshot.data == true ? '暂停' : '播放'),
                onPressed: player.togglePlayPause,
                icon: Icon(
                  snapshot.data == true
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _localPrinciples(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final entries = [
      (Icons.folder_open_rounded, '扫描所选目录'),
      (Icons.shield_outlined, '原文件不动'),
      (Icons.headphones_rounded, '离线播放'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            constraints.maxWidth < 300 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.3;
        final content = stack
            ? Column(
                children: [
                  for (var index = 0; index < entries.length; index++) ...[
                    if (index > 0)
                      Divider(height: 20, color: theme.colors.dividerLine),
                    Row(
                      children: [
                        Icon(
                          entries[index].$1,
                          size: 21,
                          color: theme.colors.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Text(tr(entries[index].$2))),
                      ],
                    ),
                  ],
                ],
              )
            : Row(
                children: [
                  for (var index = 0; index < entries.length; index++) ...[
                    if (index > 0)
                      SizedBox(
                        height: 42,
                        child: VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: theme.colors.dividerLine,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          Icon(
                            entries[index].$1,
                            size: 21,
                            color: theme.colors.primary,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tr(entries[index].$2),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colors.onSurfaceVariantSummary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
        return BakaCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
            child: content,
          ),
        );
      },
    );
  }
}
