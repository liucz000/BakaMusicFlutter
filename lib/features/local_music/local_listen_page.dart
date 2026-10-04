import 'local_track_artwork.dart';
import 'local_playback_intent.dart';
import '../../widgets/music_track_row.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/baka_card.dart';
import '../../widgets/track_artwork.dart';
import '../../ui/shell/workspace_page_scaffold.dart';
import '../../services/local_library_service.dart';

class LocalListenPage extends StatefulWidget {
  const LocalListenPage({
    super.key,
    required this.session,
    required this.onOpenLibrary,
    required this.onSearchLibrary,
    required this.onAddDirectory,
    required this.onPlay,
    this.upgradeNotice,
  });

  final Widget? upgradeNotice;
  final Future<LocalMusicSession> session;
  final VoidCallback onOpenLibrary, onSearchLibrary;
  final Future<void> Function() onAddDirectory;
  final Future<void> Function(LocalMusicSession session, Track track) onPlay;

  @override
  State<LocalListenPage> createState() => _LocalListenPageState();
}

class _LocalListenPageState extends State<LocalListenPage> {
  LocalMusicSession? _session;
  String? _checkedSource;
  int? _checkedRevision;
  int _libraryReadRequest = 0;
  bool? _hasLocalTracks;
  List<LocalMetadataEntry> _preview = const [];
  bool _addingDirectory = false;
  bool _addFailed = false;
  bool _playingPreview = false;
  bool _continuing = false;
  bool _playFailed = false;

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
      _preview = const [];
      _playFailed = false;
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
      setState(() {
        _hasLocalTracks = false;
        _preview = const [];
      });
      return;
    }
    setState(() {
      _hasLocalTracks = null;
      _preview = const [];
    });
    unawaited(
      session.library
          .metadataPage(source.id, limit: 4)
          .then((rows) {
            if (!mounted ||
                request != _libraryReadRequest ||
                !identical(session, _session) ||
                session.revision != revision ||
                session.selected?.id != source.id) {
              return;
            }
            setState(() {
              _hasLocalTracks = rows.isNotEmpty;
              _preview = rows;
            });
          })
          .catchError((Object _) {
            if (mounted &&
                request == _libraryReadRequest &&
                identical(session, _session)) {
              setState(() {
                _hasLocalTracks = null;
                _preview = const [];
              });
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

  Future<void> _toggleContinue(Track track) async {
    if (_continuing || _playingPreview) return;
    final player = PlayerService.instance;
    final intentCurrent = LocalPlaybackIntent.capture(context);
    bool current() {
      final selected = player.currentTrack.value;
      return mounted &&
          intentCurrent() &&
          selected?.platform == track.platform &&
          selected?.id == track.id &&
          selected?.raw['assetId'] == track.raw['assetId'];
    }

    setState(() {
      _continuing = true;
      _playFailed = false;
    });
    try {
      await player.togglePlayPause();
      // The player retains a failed selection and reports resolver/load failures
      // through its notifier. A successful Future alone does not mean playback.
      if (current() && player.playbackError.value != null) {
        setState(() => _playFailed = true);
      }
    } catch (_) {
      if (current()) setState(() => _playFailed = true);
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }

  Future<void> _playPreview(LocalMetadataEntry entry) async {
    if (_playingPreview || _continuing || !entry.asset.available) return;
    final session = _session;
    if (session == null) return;
    final request = _libraryReadRequest;
    final intentCurrent = LocalPlaybackIntent.capture(context);
    final onPlay = widget.onPlay;
    bool current() =>
        mounted &&
        intentCurrent() &&
        request == _libraryReadRequest &&
        identical(session, _session);
    setState(() {
      _playingPreview = true;
      _playFailed = false;
    });
    try {
      final source = await session.library.source(entry.asset.sourceId);
      if (!current()) return;
      if (source.availability != LocalSourceAvailability.available) {
        throw StateError('local_source_unavailable');
      }
      final metadata = entry.metadata;
      await onPlay(
        session,
        Track(
          platform: Track.localPlatform,
          id: entry.asset.trackId,
          title: metadata?.title ?? tr('未读取标题'),
          artists: metadata?.artists ?? const [],
          album: metadata?.album,
          durationMs: metadata?.durationMs,
          raw: {'assetId': entry.asset.id},
        ),
      );
    } catch (_) {
      if (current()) setState(() => _playFailed = true);
    } finally {
      if (mounted) setState(() => _playingPreview = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return WorkspacePageScaffold(
      title: tr('听听'),
      subtitle: tr('留一点时间给喜欢的声音'),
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
                    padding: insets + const EdgeInsets.fromLTRB(22, 8, 22, 28),
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            tooltip: tr('搜索本地曲库'),
                            icon: const Icon(Icons.search_rounded),
                            onPressed: widget.onSearchLibrary,
                          ),
                          IconButton(
                            tooltip: tr('添加音乐目录'),
                            onPressed: _addingDirectory ? null : _addDirectory,
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                      if (widget.upgradeNotice != null) widget.upgradeNotice!,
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
                      if (_playFailed) ...[
                        const SizedBox(height: 12),
                        Text(
                          tr('本地播放失败，请检查来源或重新扫描。'),
                          style: TextStyle(
                            color: MiuixTheme.of(context).colors.error,
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _browseLibraryButton(context),
                        ),
                      ],
                      if (_preview.isNotEmpty) ...[
                        const SizedBox(height: 28),
                        Text(
                          tr('曲库一览'),
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: MiuixTheme.of(context).colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 12),
                        for (final entry in _preview)
                          MusicTrackRow(
                            title: entry.metadata?.title ?? tr('未读取标题'),
                            leading: LocalTrackArtwork(
                              library: _session!.library,
                              entry: entry,
                            ),
                            subtitle: Text(
                              (entry.metadata?.artists.isNotEmpty ?? false)
                                  ? entry.metadata!.artists.join(' / ')
                                  : tr('暂无艺术家标签'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              tooltip: tr('播放'),
                              icon: const Icon(Icons.play_arrow_rounded),
                              onPressed:
                                  !_playingPreview &&
                                      !_continuing &&
                                      entry.asset.available
                                  ? () => _playPreview(entry)
                                  : null,
                            ),
                            onTap:
                                !_playingPreview &&
                                    !_continuing &&
                                    entry.asset.available
                                ? () => _playPreview(entry)
                                : null,
                          ),
                      ],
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
    final icon = TrackArtwork(
      placeholderLabel: tr('本地音乐'),
      size: 64,
      placeholderIcon: Icons.album_rounded,
    );
    final copy = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(empty ? '让音乐住进来' : '随时，听点喜欢的。'),
          textAlign: TextAlign.start,
          style: theme.textStyles.title3.copyWith(
            fontSize: hasTracks ? 20 : 28,
            color: theme.colors.onSurface,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Text(
            tr(hasTracks ? '从一首熟悉的歌开始。' : '选一个音乐文件夹，开始收藏你的声音。'),
            textAlign: TextAlign.start,
            style: TextStyle(
              height: 1.5,
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
        ),
        SizedBox(height: hasTracks ? 12 : 20),
        Wrap(
          alignment: WrapAlignment.start,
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
        padding: EdgeInsets.all(hasTracks ? 20 : (wide ? 32 : 24)),
        child: wide
            ? Row(
                children: [
                  if (!hasTracks) ...[icon, const SizedBox(width: 28)],
                  Expanded(child: copy),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!hasTracks) ...[icon, const SizedBox(height: 24)],
                  copy,
                ],
              ),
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
            if (Uri.tryParse(current.artwork ?? '')?.scheme == 'file')
              TrackArtwork(url: current.artwork, size: 72, radius: 22)
            else
              TrackArtwork(
                placeholderLabel: current.album ?? current.title,
                size: 72,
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
                    maxLines: 2,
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
                onPressed: _continuing || _playingPreview
                    ? null
                    : () => _toggleContinue(current),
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
}
