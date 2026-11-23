import '../home/home_intro_section.dart';
import 'local_collection_artwork.dart';
import 'local_home_lyric_stage.dart';
import '../../rust/bridge.dart';
import '../../player/player_navigation.dart';
import 'local_track_list.dart';
import '../../ui/adaptive/adaptive_page_route.dart';
import '../../services/library_service.dart';
import 'local_track_artwork.dart';
import 'local_playback_intent.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../data/model/models.dart';
import '../../l10n/app_locale.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../widgets/saved_track_artwork.dart';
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
    this.onPlayQueue,
    this.deviceScan = false,
  });

  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  final Widget? upgradeNotice;
  final Future<LocalMusicSession> session;
  final VoidCallback onOpenLibrary, onSearchLibrary;
  final Future<void> Function() onAddDirectory;
  final bool deviceScan;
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
  bool _libraryFailed = false;
  List<LocalMetadataEntry> _preview = const [];
  bool _addingDirectory = false;
  bool _addFailed = false;
  bool _playingPreview = false;
  bool _continuing = false;
  bool _playFailed = false;
  int _historyRequest = 0;
  List<Track> _recent = const [];
  List<LocalCollectionSummary> _albums = const [];
  Future<void> _readRecent() async {
    final request = ++_historyRequest;
    try {
      final library = await LibraryService.open();
      final tracks = await library.history(localOnly: true, limit: 4);
      if (mounted && request == _historyRequest) {
        setState(() => _recent = tracks);
      }
    } catch (_) {
      /* No history must never block the music entry. */
    }
  }

  @override
  void initState() {
    super.initState();
    LibraryService.listeningRevision.addListener(_historyChanged);
    unawaited(_readRecent());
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
      _libraryFailed = false;
      _preview = const [];
      _albums = const [];
      _playFailed = false;
      unawaited(_attachSession(widget.session));
    }
  }

  void _historyChanged() {
    unawaited(_readRecent());
  }

  @override
  void dispose() {
    LibraryService.listeningRevision.removeListener(_historyChanged);
    _libraryReadRequest++;
    _historyRequest++;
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
      if (mounted && future == widget.session) {
        setState(() => _libraryFailed = true);
      }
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
    if (session == null) {
      setState(() {
        _hasLocalTracks = false;
        _preview = const [];
        _albums = const [];
      });
      return;
    }
    setState(() {
      _hasLocalTracks = null;
      _libraryFailed = false;
      _preview = const [];
      _albums = const [];
    });
    unawaited(
      session.library
          .allMetadataPage(limit: 1)
          .then((rows) {
            if (!mounted ||
                request != _libraryReadRequest ||
                !identical(session, _session) ||
                session.revision != revision ||
                session.selected?.id != source?.id) {
              return;
            }
            setState(() {
              _hasLocalTracks = rows.isNotEmpty;
              _preview = rows;
            });
            unawaited(() async {
              try {
                final albums = await session.library.collectionIndex(
                  'albums',
                  limit: 4,
                );
                if (mounted &&
                    request == _libraryReadRequest &&
                    identical(session, _session)) {
                  setState(() => _albums = albums);
                }
              } catch (_) {
                /* Songs remain usable if album information is missing. */
              }
            }());
          })
          .catchError((Object _) {
            if (mounted &&
                request == _libraryReadRequest &&
                identical(session, _session)) {
              setState(() {
                _hasLocalTracks = null;
                _libraryFailed = true;
                _preview = const [];
                _albums = const [];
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

  Future<void> _playRecent(Track track) async {
    if (_playingPreview || _continuing || _session == null) return;
    final session = _session!;
    final current = LocalPlaybackIntent.capture(context);
    setState(() {
      _playingPreview = true;
      _playFailed = false;
    });
    try {
      if (current()) {
        final queue = widget.onPlayQueue;
        if (queue != null) {
          await queue(_recent, startIndex: _recent.indexOf(track));
        } else {
          await widget.onPlay(session, track);
        }
      }
    } catch (_) {
      if (mounted && current()) setState(() => _playFailed = true);
    } finally {
      if (mounted) setState(() => _playingPreview = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    final theme = MiuixTheme.of(context);
    return WorkspacePageScaffold(
      title: tr('首页'),
      subtitle: tr('今天，也有好音乐'),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 960,
        builder: (context, insets) => Material(
          type: MaterialType.transparency,
          child: ValueListenableBuilder<PlayerQueueSnapshot>(
            valueListenable: PlayerService.instance.queueNotifier,
            builder: (context, queue, _) {
              final current = queue.current?.isLocal == true
                  ? queue.current
                  : null;
              return ListView(
                key: const PageStorageKey('local-listen-home'),
                padding: insets + const EdgeInsets.only(top: 8, bottom: 28),
                children: [
                  if (widget.upgradeNotice != null) widget.upgradeNotice!,
                  if (current != null)
                    LocalHomeLyricStage(
                      track: current,
                      load: (track) async =>
                          (await RustBridge.instance.getLyric(track))
                              .parsedLines ??
                          const [],
                      positionStream: PlayerService.instance.positionStream,
                      position: PlayerService.instance.position,
                      offsetMs: PlayerService.instance.lyricOffsetMs,
                      sourceRevision:
                          PlayerService.instance.lyricSourceRevision,
                      artwork: SavedTrackArtwork(
                        track: current,
                        size: 132,
                        radius: 20,
                      ),
                      onOpen: () =>
                          openPlayerPage(context, localWorkspace: true),
                      playbackControl: StreamBuilder<bool>(
                        stream: PlayerService.instance.playingStream,
                        initialData: PlayerService.instance.isPlaying,
                        builder: (context, state) => IconButton(
                          key: const ValueKey('local-home-playback-control'),
                          tooltip: tr(state.data == true ? '暂停' : '播放'),
                          onPressed: _continuing || _playingPreview
                              ? null
                              : () => _toggleContinue(current),
                          icon: Icon(
                            state.data == true
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                        ),
                      ),
                    )
                  else if (_hasLocalTracks == false)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: HomeIntroSection(
                        icon: Icons.library_music_outlined,
                        title: tr('让音乐住进来'),
                        summary: tr(
                          widget.deviceScan
                              ? '扫描设备上的音乐，开始收藏和离线播放。'
                              : '选一个音乐文件夹，开始收藏和离线播放。',
                        ),
                        action: _addDirectoryButton(context, primary: true),
                      ),
                    )
                  else if (_preview.isNotEmpty && _recent.isEmpty)
                    _libraryOpening(context, _preview.first),
                  if (_libraryFailed)
                    HomeIntroSection(
                      title: tr('曲库暂时未能打开'),
                      summary: tr('原始文件不会受影响，可前往音乐页重试。'),
                      action: _browseLibraryButton(context, primary: true),
                    )
                  else if (_hasLocalTracks == null && current == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        tr('正在打开本地曲库…'),
                        style: theme.textStyles.body2,
                      ),
                    ),
                  if (_addFailed)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        tr('目录未能添加，可重试或回到音乐页查看来源状态。'),
                        style: theme.textStyles.body2.copyWith(
                          color: theme.colors.error,
                        ),
                      ),
                    ),
                  if (_playFailed)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tr('本地播放失败，请检查来源或重新扫描。'),
                            style: theme.textStyles.body2.copyWith(
                              color: theme.colors.error,
                            ),
                          ),
                          _browseLibraryButton(context),
                        ],
                      ),
                    ),
                  if (_recent.isNotEmpty && _session != null) ...[
                    _sectionTitle(context, tr('最近播放')),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final track in _recent)
                            _coverTile(
                              label: track.title,
                              subtitle: track.artists.join(' / '),
                              artwork: SavedTrackArtwork(
                                track: track,
                                size: 140,
                                radius: 18,
                              ),
                              onTap: _playingPreview || _continuing
                                  ? null
                                  : () => _playRecent(track),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (_albums.isNotEmpty && _session != null) ...[
                    _sectionTitle(context, tr('专辑')),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final album in _albums)
                            _coverTile(
                              label: album.album?.displayAlbum ?? tr('未知专辑'),
                              artwork: LocalCollectionArtwork(
                                library: _session!.library,
                                identity: (
                                  album.sourceId,
                                  album.key,
                                  _checkedRevision,
                                ),
                                loadFirst: () => _session!.library
                                    .metadataByIds([album.firstAssetId]),
                                label: album.album?.displayAlbum ?? tr('未知专辑'),
                                size: 140,
                              ),
                              onTap: () => Navigator.of(context).push(
                                AdaptivePageRoute<void>(
                                  builder: (_) => LocalTrackList(
                                    library: _session!.library,
                                    source: album.sourceId,
                                    album: album.album,
                                    onPlayQueue: widget.onPlayQueue,
                                    collectionDetail: true,
                                    detailCount: album.trackCount,
                                    onPlay: (track) =>
                                        widget.onPlay(_session!, track),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (_hasLocalTracks == true &&
                      !_playFailed &&
                      !_libraryFailed &&
                      (_recent.isNotEmpty || current != null))
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: _browseLibraryButton(context),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 14),
    child: Text(
      label,
      style: MiuixTheme.of(context).textStyles.title3
          .copyWith(fontWeight: FontWeight.w700),
    ),
  );

  Widget _coverTile({
    required String label,
    String? subtitle,
    required Widget artwork,
    required VoidCallback? onTap,
  }) {
    final theme = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 16),
      child: SizedBox(
        width: 140,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              artwork,
              const SizedBox(height: 10),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textStyles.body1.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle?.isNotEmpty == true) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textStyles.footnote1.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _libraryOpening(BuildContext context, LocalMetadataEntry entry) {
    final theme = MiuixTheme.of(context);
    return Padding(
      key: const ValueKey('local-home-library-opening'),
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr('从曲库开始'),
            style: theme.textStyles.subtitle.copyWith(
              color: theme.colors.onSurfaceVariantSummary,
            ),
          ),
          const SizedBox(height: 20),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: _playingPreview || _continuing || !entry.asset.available
                ? null
                : () => _playPreview(entry),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final cover = LocalTrackArtwork(
                  library: _session!.library,
                  entry: entry,
                  size: 148,
                );
                final title = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.metadata?.title ?? tr('未读取标题'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textStyles.title2.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      entry.metadata?.artists.isNotEmpty == true
                          ? entry.metadata!.artists.join(' / ')
                          : tr('暂无艺术家标签'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textStyles.body2.copyWith(
                        color: theme.colors.onSurfaceVariantSummary,
                      ),
                    ),
                  ],
                );
                return bounds.maxWidth < 330
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [cover, const SizedBox(height: 20), title],
                      )
                    : Row(
                        children: [
                          cover,
                          const SizedBox(width: 24),
                          Expanded(child: title),
                        ],
                      );
              },
            ),
          ),
          const SizedBox(height: 18),
          _browseLibraryButton(context),
        ],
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
                    Text(
                      tr(
                        _addingDirectory
                            ? '正在打开…'
                            : widget.deviceScan
                            ? '扫描设备音乐'
                            : '添加音乐目录',
                      ),
                    ),
                  ],
                ),
              )
            : MiuixTextButton(
                tr(widget.deviceScan ? '扫描设备音乐' : '添加音乐目录'),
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
}
