import '../../ui/shell/workspace_page_scaffold.dart';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/local_music_runtime.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import '../../ui/adaptive/adaptive_layout.dart';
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
  @override
  void initState() {
    super.initState();
    _session = LocalMusicRuntime.open();
  }

  Future<void> _play(LocalMusicSession session, List<Track> tracks) async {
    final player = PlayerService.instance;
    player.setLocalMediaResolver(session.resolver);
    await player.playQueue(tracks);
    if (player.playbackError.value != null) {
      throw StateError('local_playback_failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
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
              onPlayQueue: (tracks) => _play(session, tracks),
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
      compactHeader: widget.root
          ? AdaptiveLayout.of(context).searchCompactHeader
          : null,
      secondary: !widget.root,
      topBar: widget.root
          ? null
          : MiuixSmallTopAppBar(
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
                onPlayQueue: (tracks) async {
                  final player = PlayerService.instance;
                  player.setLocalMediaResolver(session.resolver);
                  await player.playQueue(tracks);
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
