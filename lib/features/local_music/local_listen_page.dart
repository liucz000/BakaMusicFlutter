import '../home/home_intro_section.dart';
import 'local_collection_artwork.dart';
import 'local_record_shelf.dart';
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
    final sourceChanged = source?.id != _checkedSource;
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
      _libraryFailed = false;
      if (sourceChanged) {
        _hasLocalTracks = null;
        _preview = const [];
        _albums = const [];
      }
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
                  limit: 24,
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
                  if (_albums.isNotEmpty ||
                      _preview.isNotEmpty ||
                      current != null)
                    LocalRecordShelf(records: _records(current))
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
                    ),
                  if (current != null) _continueListening(context, current),
                  if (_libraryFailed)
                    HomeIntroSection(
                      title: tr('曲库暂时未能打开'),
                      summary: tr('原始文件不会受影响，可前往音乐页重试。'),
                      action: MiuixTextButton(
                        tr('重试'),
                        onPressed: _retryLibrary,
                      ),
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

  void _retryLibrary() {
    if (_session == null) {
      unawaited(_attachSession(widget.session));
    } else {
      _checkedRevision = null;
      _sessionChanged();
    }
  }

  void _openAlbum(LocalMusicSession session, LocalCollectionSummary album) {
    Navigator.of(context).push(
      AdaptivePageRoute<void>(
        builder: (_) => LocalTrackList(
          library: session.library,
          source: album.sourceId,
          album: album.album,
          revision: session.revision,
          onPlayQueue: widget.onPlayQueue,
          collectionDetail: true,
          detailCount: album.trackCount,
          onPlay: (track) => widget.onPlay(session, track),
        ),
      ),
    );
  }

  List<LocalRecord> _records(Track? current) {
    final session = _session;
    final albums = _albums.where((album) => album.album != null).toList();
    if (albums.isNotEmpty && session != null) {
      return [
        for (final album in albums)
          LocalRecord(
            identity: (album.sourceId, album.key),
            title: album.album?.displayAlbum ?? album.title,
            subtitle: [
              ...?album.album?.displayAlbumArtists,
              tr('{0} 首', [album.trackCount]),
            ].join(' · '),
            artwork: (size) => LocalCollectionArtwork(
              library: session.library,
              identity: (album.sourceId, album.key, _checkedRevision),
              loadFirst: () =>
                  session.library.metadataByIds([album.firstAssetId]),
              label: album.album?.displayAlbum ?? album.title,
              size: size,
            ),
            onOpen: () => _openAlbum(session, album),
          ),
      ];
    }
    if (_preview.isNotEmpty && session != null) {
      final entry = _preview.first;
      return [
        LocalRecord(
          identity: entry.asset.id,
          title: entry.metadata?.title ?? tr('未读取标题'),
          subtitle: entry.metadata?.artists.isNotEmpty == true
              ? entry.metadata!.artists.join(' / ')
              : tr('暂无艺术家标签'),
          artwork: (size) => LocalTrackArtwork(
            library: session.library,
            entry: entry,
            size: size,
          ),
          onOpen: () {
            if (!_playingPreview && !_continuing && entry.asset.available) {
              _playPreview(entry);
            }
          },
        ),
      ];
    }
    if (current != null) {
      return [
        LocalRecord(
          identity: (current.platform, current.id, current.raw['assetId']),
          title: current.album ?? current.title,
          subtitle: current.artists.join(' / '),
          artwork: (size) =>
              SavedTrackArtwork(track: current, size: size, radius: 20),
          onOpen: () => openPlayerPage(context, localWorkspace: true),
        ),
      ];
    }
    return const [];
  }

  Widget _continueListening(BuildContext context, Track track) {
    final theme = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('继续听'),
                  style: theme.textStyles.footnote1.copyWith(
                    color: theme.colors.onSurfaceVariantSummary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textStyles.body1,
                ),
              ],
            ),
          ),
          StreamBuilder<bool>(
            stream: PlayerService.instance.playingStream,
            initialData: PlayerService.instance.isPlaying,
            builder: (context, state) => IconButton(
              key: const ValueKey('local-home-playback-control'),
              tooltip: tr(state.data == true ? '暂停' : '播放'),
              onPressed: _continuing || _playingPreview
                  ? null
                  : () => _toggleContinue(track),
              icon: Icon(
                state.data == true
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
              ),
            ),
          ),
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
}
