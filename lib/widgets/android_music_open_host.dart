import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../l10n/strings.dart';
import '../services/android_local_music_runtime.dart';
import '../services/android_original_music.dart';
import '../services/local_media_resolver.dart';
import '../services/player_service.dart';
import '../services/workspace_application.dart';
import '../services/workspace_service.dart';
import 'baka_menu.dart';

/// Presents incoming original files in the existing app, after startup. Arrival
/// and dismissal never mutate a playback queue; both actions require a user tap.
class AndroidMusicOpenHost extends StatefulWidget {
  const AndroidMusicOpenHost({
    super.key,
    required this.child,
    this.inbox,
    this.describe,
    this.accept,
  });
  final Widget child;
  final AndroidOriginalMusicInbox? inbox;
  final Future<String> Function(String uri)? describe;
  final Future<void> Function(String uri, bool play)? accept;
  @override
  State<AndroidMusicOpenHost> createState() => _AndroidMusicOpenHostState();
}

class _AndroidMusicOpenHostState extends State<AndroidMusicOpenHost>
    with WidgetsBindingObserver {
  late final AndroidOriginalMusicInbox _inbox;
  bool _handling = false;
  final _snackbar = MiuixSnackbarHostState();
  AppLifecycleState? _lifecycle;
  @override
  void initState() {
    super.initState();
    _inbox = widget.inbox ?? AndroidOriginalMusicInbox.instance;
    _inbox.addListener(_changed);
    WorkspaceApplication.current?.runtime.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.resumed) _changed();
  }

  void _changed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_drain());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _canHandle =>
      mounted &&
      (_lifecycle == null || _lifecycle == AppLifecycleState.resumed) &&
      (WorkspaceApplication.current?.runtime.busy != true);

  Future<void> _drain() async {
    if (_handling || !_canHandle || !_inbox.supported) return;
    _handling = true;
    try {
      while (_canHandle) {
        final uri = _inbox.take();
        if (uri == null) break;
        try {
          final describe =
              widget.describe ??
              (uri) async {
                final session = await AndroidLocalMusicRuntime.open();
                return AndroidOriginalMusicAccess(session.library).name(uri);
              };
          final name = await describe(uri);
          if (!mounted || !_canHandle) {
            _inbox.putBack(uri);
            break;
          }
          final action = await showBakaChoices<bool>(
            context,
            title: name,
            items: [
              BakaMenuItem(
                false,
                tr('加入曲库'),
                icon: Icons.library_music_outlined,
                summary: tr('保留当前播放队列'),
              ),
              BakaMenuItem(
                true,
                tr('立即播放'),
                icon: Icons.play_arrow_rounded,
                summary: tr('播放这首歌并替换本地队列'),
              ),
            ],
          );
          if (action == null || !mounted) continue;
          if (!_canHandle) {
            _inbox.putBack(uri);
            break;
          }
          await (widget.accept ?? _accept)(uri, action);
          if (mounted) _message(tr(action ? '已开始播放' : '已加入曲库'));
        } catch (_) {
          if (mounted) _message(tr('无法打开这首音乐。请从原文件位置重新打开并允许访问。'));
        } finally {
          _inbox.done(uri);
        }
      }
    } finally {
      _handling = false;
    }
  }

  Future<void> _accept(String uri, bool play) async {
    final session = await AndroidLocalMusicRuntime.open();
    if (!mounted) return;
    final asset = await AndroidOriginalMusicAccess(session.library)
        .import(session, uri);
    if (!play || !mounted) return;
    final runtime = WorkspaceApplication.current?.runtime;
    if (runtime != null) await runtime.switchMode(WorkspaceMode.local);
    final epoch = runtime?.policy.snapshot?.epoch;
    final track = LocalMediaResolver.track(asset, title: tr('音乐'));
    // Validate before replacing the old queue; an unreadable original cannot
    // erase the user's current listening context just by being opened externally.
    final media = await session.resolver.resolveDetailed(track);
    if (!mounted ||
        (runtime != null &&
            (runtime.mode != WorkspaceMode.local ||
                runtime.policy.snapshot?.epoch != epoch))) {
      throw StateError('local_open_cancelled');
    }
    final player = PlayerService.instance;
    await player.playQueue([media.track]);
    if (player.playbackError.value != null) {
      throw StateError('local_playback_failed');
    }
  }

  void _message(String text) {
    unawaited(_snackbar.showSnackbar(text));
  }

  @override
  void dispose() {
    _inbox.removeListener(_changed);
    WorkspaceApplication.current?.runtime.removeListener(_changed);
    WidgetsBinding.instance.removeObserver(this);
    _snackbar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      Positioned(
        left: 16,
        right: 16,
        bottom: MediaQuery.viewPaddingOf(context).bottom + 88,
        child: MiuixSnackbarHost(state: _snackbar),
      ),
    ],
  );
}
