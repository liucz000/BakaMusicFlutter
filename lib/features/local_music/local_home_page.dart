import 'package:flutter/material.dart';

import '../../services/local_music_runtime.dart';
import '../../services/local_music_session.dart';
import '../../services/player_service.dart';
import '../../widgets/workspace_upgrade_notice.dart';
import 'local_listen_page.dart';

/// The same local home content and playback actions in the shell and URL routes.
class LocalHomePage extends StatelessWidget {
  const LocalHomePage({
    super.key,
    required this.session,
    required this.onOpenLibrary,
    required this.onSearchLibrary,
    required this.onAddDirectory,
    this.secondary = false,
  });

  final Future<LocalMusicSession> session;
  final VoidCallback onOpenLibrary, onSearchLibrary;
  final Future<void> Function() onAddDirectory;
  final bool secondary;

  @override
  Widget build(BuildContext context) => LocalListenPage(
    session: session,
    secondary: secondary,
    deviceScan: LocalMusicRuntime.supportsDeviceScan,
    upgradeNotice: const WorkspaceUpgradeNotice(),
    onOpenLibrary: onOpenLibrary,
    onSearchLibrary: onSearchLibrary,
    onAddDirectory: onAddDirectory,
    onPlay: (session, track) async {
      if (!context.mounted) return;
      final player = PlayerService.instance;
      player.setLocalMediaResolver(session.resolver);
      await player.playQueue([track]);
      if (player.currentTrack.value?.id == track.id &&
          player.playbackError.value != null) {
        throw StateError('local_playback_failed');
      }
    },
    onPlayQueue: (tracks, {int startIndex = 0}) async {
      final owner = await session;
      if (!context.mounted) return;
      final player = PlayerService.instance;
      player.setLocalMediaResolver(owner.resolver);
      await player.playQueue(tracks, startIndex: startIndex);
      if (player.playbackError.value != null) {
        throw StateError('local_playback_failed');
      }
    },
  );
}
