import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../l10n/app_locale.dart';
import '../../services/android_local_audio_import.dart';
import '../../services/android_local_music_runtime.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../ui/adaptive/adaptive_page_body.dart';
import 'local_music_view.dart';

class AndroidLocalMusicPage extends StatefulWidget {
  const AndroidLocalMusicPage({super.key});
  @override
  State<AndroidLocalMusicPage> createState() => _AndroidLocalMusicPageState();
}

class _AndroidLocalMusicPageState extends State<AndroidLocalMusicPage> {
  late Future<LocalMusicSession> _session;
  @override
  void initState() {
    super.initState();
    _session = AndroidLocalMusicRuntime.open();
  }

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);
    return MiuixScaffold(
      topBar: MiuixSmallTopAppBar(
        title: tr('本地音频'),
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Icon(Icons.arrow_back),
        ),
      ),
      content: (padding) => AdaptivePageBody(
        padding: padding,
        maxWidth: 960,
        builder: (context, insets) => Padding(
          padding: insets,
          child: FutureBuilder<LocalMusicSession>(
            future: _session,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: MiuixTextButton(
                    tr('重试'),
                    onPressed: () {
                      setState(
                        () => _session = AndroidLocalMusicRuntime.open(),
                      );
                    },
                  ),
                );
              }
              final session = snapshot.data;
              if (session == null) return Center(child: Text(tr('正在打开本地曲库…')));
              return LocalMusicView(
                session: session,
                importLabel: '导入音频文件',
                sourceLabel: '重新扫描副本',
                description: '所选文件会复制到应用，原文件不变；卸载应用会删除副本。',
                onChooseDirectory: () async {
                  await AndroidLocalAudioImport.chooseAndImport(session);
                },
                onChooseSource: () => AndroidLocalMusicRuntime.rescan(session),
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
