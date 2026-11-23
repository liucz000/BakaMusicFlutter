import '../../ui/shell/workspace_page_scaffold.dart';
import '../../ui/wallpaper/theme_wallpaper.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/local_music_runtime.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import 'local_music_view.dart';
import 'local_playlists_page.dart';
import '../../data/model/models.dart';

class AndroidLocalMusicPage extends StatefulWidget {
  const AndroidLocalMusicPage({
    super.key,
    this.root = false,
    this.playlists = false,
    this.searchRequest = 0,
  });
  final bool root;
  final bool playlists;
  final int searchRequest;
  @override
  State<AndroidLocalMusicPage> createState() => _AndroidLocalMusicPageState();
}

class _AndroidLocalMusicPageState extends State<AndroidLocalMusicPage> {
  late Future<LocalMusicSession> _session;
  StreamSubscription<void>? _changes;
  Timer? _changeTimer;
  late final AppLifecycleListener _lifecycle;
  bool _active = false;
  bool _autoSyncing = false, _syncAgain = false;
  @override
  void initState() {
    super.initState();
    _session = LocalMusicRuntime.open();
    _lifecycle = AppLifecycleListener(
      onResume: _updateWatching,
      onInactive: _stopWatching,
      onPause: _stopWatching,
      onHide: _stopWatching,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = TickerMode.valuesOf(context).enabled;
    _updateWatching();
  }

  void _stopWatching() {
    _changes?.cancel();
    _changes = null;
    _changeTimer?.cancel();
  }

  void _updateWatching() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (!_active ||
        widget.playlists ||
        !LocalMusicRuntime.supportsDeviceScan ||
        (lifecycle != null && lifecycle != AppLifecycleState.resumed)) {
      _stopWatching();
      return;
    }
    if (_changes != null) return;
    _changes = LocalMusicRuntime.musicChanges.listen(
      (_) => _scheduleSync(),
      onError: (Object _) {},
    );
    _scheduleSync();
  }

  void _scheduleSync() {
    if (_autoSyncing) {
      _syncAgain = true;
      return;
    }
    _changeTimer?.cancel();
    _changeTimer = Timer(const Duration(milliseconds: 700), () async {
      _autoSyncing = true;
      try {
        final session = await _session;
        if (!mounted || _changes == null) return;
        await LocalMusicRuntime.synchronize(session, prompt: false);
      } catch (_) {
        // The existing progress/recovery panel owns actionable scan errors.
      } finally {
        _autoSyncing = false;
        if (_syncAgain && mounted && _changes != null) {
          _syncAgain = false;
          _scheduleSync();
        }
      }
    });
  }

  @override
  void dispose() {
    _stopWatching();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _play(
    LocalMusicSession session,
    List<Track> tracks, {
    int startIndex = 0,
  }) async {
    final player = PlayerService.instance;
    player.setLocalMediaResolver(session.resolver);
    await player.playQueue(tracks, startIndex: startIndex);
    if (player.playbackError.value != null) {
      throw StateError('local_playback_failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return widget.root
        ? _buildPage(context)
        : ThemeWallpaper(child: Builder(builder: _buildPage));
  }

  Widget _buildPage(BuildContext context) {
    if (widget.playlists) {
      return FutureBuilder<LocalMusicSession>(
        future: _session,
        builder: (context, snapshot) {
          final session = snapshot.data;
          if (session != null) {
            return LocalPlaylistsPage(
              root: widget.root,
              library: session.library,
              onPlay: (track) => _play(session, [track]),
              onPlayQueue: (tracks, {int startIndex = 0}) =>
                  _play(session, tracks, startIndex: startIndex),
            );
          }
          return Center(
            child: snapshot.hasError
                ? MiuixTextButton(
                    tr('重试'),
                    onPressed: () =>
                        setState(() => _session = LocalMusicRuntime.open()),
                  )
                : Text(tr('正在打开本地曲库…')),
          );
        },
      );
    }
    return WorkspacePageScaffold(
      title: tr('音乐'),
      subtitle: tr('找到此刻想听的音乐'),
      compactHeader: widget.root ? true : null,
      secondary: !widget.root,
      topBar: widget.root
          ? null
          : WallpaperSmallTopAppBar(
              title: tr(widget.root ? '曲库' : '本地音频'),
              navigationIcon: widget.root
                  ? null
                  : MiuixIconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Icon(Icons.arrow_back),
                    ),
            ),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 960,
        builder: (context, insets) => Padding(
          padding: insets.copyWith(bottom: 0),
          child: FutureBuilder<LocalMusicSession>(
            future: _session,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: MiuixTextButton(
                    tr('重试'),
                    onPressed: () {
                      setState(() => _session = LocalMusicRuntime.open());
                    },
                  ),
                );
              }
              final session = snapshot.data;
              if (session == null) return Center(child: Text(tr('正在打开本地曲库…')));
              return LocalMusicView(
                session: session,
                searchRequest: widget.searchRequest,
                importLabel: '添加音乐目录',
                sourceLabel: '重新扫描当前目录',
                description: '选择设备上的文件夹，直接播放原文件',
                onChooseDirectory: () async {
                  await LocalMusicRuntime.chooseDirectory(session);
                },
                onScanDevice: LocalMusicRuntime.supportsDeviceScan
                    ? () async {
                        await LocalMusicRuntime.scanDevice(session);
                      }
                    : null,
                onChooseSource: () => LocalMusicRuntime.rescan(session),
                onRefresh: () => LocalMusicRuntime.synchronize(session),
                onPlayQueue: (tracks, {int startIndex = 0}) async {
                  final player = PlayerService.instance;
                  player.setLocalMediaResolver(session.resolver);
                  await player.playQueue(tracks, startIndex: startIndex);
                  if (player.playbackError.value != null) {
                    throw StateError('local_playback_failed');
                  }
                },
                onPlay: (track) async {
                  final player = PlayerService.instance;
                  player.setLocalMediaResolver(session.resolver);
                  await player.playQueue([track]);
                  if (player.currentTrack.value?.id == track.id &&
                      player.playbackError.value != null) {
                    throw StateError('local_playback_failed');
                  }
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
