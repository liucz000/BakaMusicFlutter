import '../home/home_intro_section.dart';
import 'local_collection_artwork.dart';
import 'local_record_shelf.dart';
import 'local_browse_page.dart';
import '../../widgets/baka_card.dart';
import '../../widgets/reserved_line_text.dart';
import '../../player/player_navigation.dart';
import 'local_collection_navigation.dart';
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
import '../../ui/wallpaper/theme_wallpaper.dart';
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
    this.secondary = false,
  });

  final Future<void> Function(List<Track>, {int startIndex})? onPlayQueue;
  final Widget? upgradeNotice;
  final Future<LocalMusicSession> session;
  final VoidCallback onOpenLibrary, onSearchLibrary;
  final Future<void> Function() onAddDirectory;
  final bool deviceScan;
  final bool secondary;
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
  bool _openingCollection = false;
  bool _playFailed = false;
  int _historyRequest = 0;
  List<Track> _recent = const [];
  List<LocalCollectionSummary> _albums = const [];
  List<LocalCollectionSummary> _artists = const [];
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
    LibraryService.historyRevision.addListener(_historyChanged);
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
      _artists = const [];
      _playFailed = false;
      unawaited(_attachSession(widget.session));
    }
  }

  void _historyChanged() {
    unawaited(_readRecent());
  }

  @override
  void dispose() {
    LibraryService.historyRevision.removeListener(_historyChanged);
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
        _artists = const [];
      });
      return;
    }
    setState(() {
      _libraryFailed = false;
      if (sourceChanged) {
        _hasLocalTracks = null;
        _preview = const [];
        _albums = const [];
        _artists = const [];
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
            for (final kind in ['albums', 'artists']) {
              unawaited(() async {
                try {
                  final items = await session.library.collectionIndex(
                    kind,
                    limit: kind == 'albums' ? 24 : 12,
                  );
                  if (mounted &&
                      request == _libraryReadRequest &&
                      identical(session, _session) &&
                      session.revision == revision) {
                    setState(() {
                      if (kind == 'albums') {
                        _albums = items
                            .where((item) => item.album != null)
                            .toList();
                      } else {
                        _artists = items;
                      }
                    });
                  }
                } catch (_) {
                  // A missing category never blocks the other music entries.
                }
              }());
            }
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
                _artists = const [];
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

  Future<void> _playPreview(LocalMetadataEntry entry) async {
    if (_playingPreview || !entry.asset.available) return;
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
          providerId: Track.localProviderId,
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
    if (_playingPreview || _session == null) return;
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
      secondary: widget.secondary,
      topBar: widget.secondary
          ? WallpaperSmallTopAppBar(
              title: tr('首页'),
              navigationIcon: MiuixIconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: const Icon(Icons.arrow_back),
              ),
            )
          : null,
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
                                size: 112,
                                radius: 12,
                              ),
                              onTap: _playingPreview
                                  ? null
                                  : () => _playRecent(track),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (_artists.isNotEmpty && _session != null) ...[
                    _catalogTitle(context, LocalBrowseKind.artists),
                    _artistRail(),
                  ],
                  if (_albums.isNotEmpty && _session != null) ...[
                    _catalogTitle(context, LocalBrowseKind.albums),
                    _albumGrid(),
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
    padding: const EdgeInsets.only(top: 20, bottom: 12),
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
      padding: const EdgeInsetsDirectional.only(end: 14),
      child: SizedBox(
        width: 112,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              artwork,
              const SizedBox(height: 10),
              ReservedLineText(
                label,
                style: theme.textStyles.body2.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle?.isNotEmpty == true) ...[
                const SizedBox(height: 4),
                ReservedLineText(
                  subtitle!,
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

  Widget _catalogTitle(BuildContext context, LocalBrowseKind kind) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            tr(kind.label),
            style: MiuixTheme.of(context).textStyles.title3
                .copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        TextButton(
          onPressed: () {
            final session = _session;
            if (session == null) return;
            Navigator.of(context).push(
              AdaptivePageRoute<void>(
                builder: (_) => LocalBrowsePage(
                  library: session.library,
                  kind: kind,
                  revision: session.revision,
                  onPlay: (track) => widget.onPlay(session, track),
                  onPlayQueue: widget.onPlayQueue,
                ),
              ),
            );
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('全部')),
              const Icon(Icons.chevron_right_rounded, size: 18),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _collectionArtwork(LocalCollectionSummary item, double size) {
    final session = _session!;
    return LocalCollectionArtwork(
      library: session.library,
      identity: (item.sourceId, item.key, _checkedRevision),
      loadFirst: () => session.library.metadataByIds([item.firstAssetId]),
      label: item.title,
      size: size,
    );
  }

  Widget _artistRail() {
    final theme = MiuixTheme.of(context);
    return SingleChildScrollView(
      key: const ValueKey('local-home-artists'),
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final artist in _artists)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 16),
              child: SizedBox(
                width: 96,
                child: InkWell(
                  key: ValueKey((
                    'local-home-artist',
                    artist.sourceId,
                    artist.key,
                  )),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openCollection(_session!, artist, artist: true),
                  child: Column(
                    children: [
                      ClipOval(child: _collectionArtwork(artist, 80)),
                      const SizedBox(height: 10),
                      ReservedLineText(
                        artist.title,
                        textAlign: TextAlign.center,
                        alignment: Alignment.topCenter,
                        style: theme.textStyles.body2.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        tr('{0} 首', [artist.trackCount]),
                        style: theme.textStyles.footnote1.copyWith(
                          color: theme.colors.onSurfaceVariantSummary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _albumGrid() {
    final theme = MiuixTheme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final largeType = MediaQuery.textScalerOf(context).scale(14) > 20;
        final columns = largeType || bounds.maxWidth < 340
            ? 1
            : bounds.maxWidth >= 680
            ? 3
            : 2;
        final width = (bounds.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(
          key: const ValueKey('local-home-albums'),
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final album in _albums.take(6))
              SizedBox(
                width: width,
                child: BakaCard(
                  key: ValueKey((
                    'local-home-album',
                    album.sourceId,
                    album.key,
                  )),
                  insideMargin: const EdgeInsets.all(10),
                  cornerRadius: 16,
                  onPressed: () => _openCollection(_session!, album),
                  child: Row(
                    children: [
                      _collectionArtwork(album, 56),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ReservedLineText(
                              album.album?.displayAlbum ?? album.title,
                              style: theme.textStyles.body2.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              tr('{0} 首', [album.trackCount]),
                              style: theme.textStyles.footnote1.copyWith(
                                color: theme.colors.onSurfaceVariantSummary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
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

  Future<void> _openCollection(
    LocalMusicSession session,
    LocalCollectionSummary album, {
    bool artist = false,
  }) async {
    if (_openingCollection) return;
    _openingCollection = true;
    final request = _libraryReadRequest;
    final revision = session.revision;
    try {
      await openLocalTrackCollection(
        context,
        library: session.library,
        source: album.sourceId,
        album: artist ? null : album.album,
        artist: artist ? album.key : null,
        revision: session.revision,
        onPlayQueue: widget.onPlayQueue,
        detailCount: album.trackCount,
        onPlay: (track) => widget.onPlay(session, track),
        isCurrent: () =>
            mounted &&
            identical(_session, session) &&
            request == _libraryReadRequest &&
            revision == session.revision,
      );
    } finally {
      _openingCollection = false;
    }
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
            onOpen: () => _openCollection(session, album),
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
            if (!_playingPreview && entry.asset.available) {
              _playPreview(entry);
            }
          },
        ),
      ];
    }
    if (current != null) {
      return [
        LocalRecord(
          identity: (current.providerId, current.id, current.raw['assetId']),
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
