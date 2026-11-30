import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import '../data/model/models.dart';
import '../features/collections/collection_page.dart';
import '../features/local_music/android_local_music_page.dart';
import '../features/local_music/local_settings_page.dart';
import '../features/local_music/local_track_list.dart';
import '../features/search/search_page.dart';
import '../features/settings/settings_page.dart';
import '../l10n/strings.dart';
import '../services/app_link.dart';
import '../services/library_service.dart';
import '../services/local_music_runtime.dart';
import '../services/player_service.dart';
import '../services/plugin_discovery.dart' show MusicEntity, SearchKind;
import '../services/workspace_application.dart';
import '../services/workspace_runtime.dart';
import '../services/workspace_service.dart';
import '../ui/adaptive/adaptive_page_route.dart';
import '../ui/wallpaper/theme_wallpaper.dart';
import 'workspace_controls_scope.dart';

/// A snapshot injection keeps platform delivery tests independent of native audio.
class AppLinkWorkspaceState {
  const AppLinkWorkspaceState({
    required this.mode,
    this.operational = true,
    this.busy = false,
  });
  final WorkspaceMode mode;
  final bool operational, busy;
}

/// Owns Android navigation intents without modifying startup policy or playback.
class AndroidAppLinkHost extends StatefulWidget {
  const AndroidAppLinkHost({
    super.key,
    required this.child,
    this.channel = const MethodChannel('cc.baka.music/search_links'),
    this.supported,
    this.workspace,
    this.onDeliver,
    this.pageBuilder,
  });
  final Widget child;
  final MethodChannel channel;
  final bool? supported;
  final ValueListenable<AppLinkWorkspaceState>? workspace;
  final Future<void> Function(AppLink link, WorkspaceMode mode)? onDeliver;
  final Widget Function(BuildContext, AppLink, WorkspaceMode)? pageBuilder;

  @override
  State<AndroidAppLinkHost> createState() => _AndroidAppLinkHostState();
}

class _AndroidAppLinkHostState extends State<AndroidAppLinkHost>
    with WidgetsBindingObserver {
  WorkspaceRuntime? _runtime;
  WorkspaceControlsScope? _controls;
  final _pending = <AppLink>[];
  final _snackbar = MiuixSnackbarHostState();
  Route<void>? _route;
  WorkspaceMode? _routeMode;
  AppLifecycleState? _lifecycle;
  bool _draining = false, _scheduled = false, _again = false;
  bool get _supported => widget.supported ?? Platform.isAndroid;
  AppLinkWorkspaceState get _workspace =>
      widget.workspace?.value ??
      AppLinkWorkspaceState(
        mode: _runtime?.mode ?? WorkspaceMode.local,
        operational: _runtime?.operational ?? false,
        busy: _runtime?.busy ?? true,
      );
  bool get _ready =>
      mounted &&
      _workspace.operational &&
      !_workspace.busy &&
      (_lifecycle == null || _lifecycle == AppLifecycleState.resumed);

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _runtime = WorkspaceApplication.current?.runtime;
    _runtime?.addListener(_changed);
    widget.workspace?.addListener(_changed);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    WidgetsBinding.instance.addObserver(this);
    // Register before taking the cold-start intent to close the delivery race.
    widget.channel.setMethodCallHandler((call) async {
      if (call.method == 'linksChanged') _changed();
    });
    _changed();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controls = WorkspaceControlsScope.maybeOf(context);
    final runtime = _controls?.runtime;
    if (_supported &&
        widget.workspace == null &&
        runtime != null &&
        !identical(runtime, _runtime)) {
      _runtime?.removeListener(_changed);
      _runtime = runtime;
      _runtime!.addListener(_changed);
      _changed();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state == AppLifecycleState.resumed) _changed();
  }

  void _changed() {
    if (!mounted || !_supported) return;
    _again = true;
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_drain());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _drain() async {
    final old = _route;
    if (old != null &&
        (!_workspace.operational || _routeMode != _workspace.mode)) {
      old.navigator?.removeRoute(old);
      _route = null;
    }
    if (_draining || !_ready) return;
    _draining = true;
    try {
      do {
        _again = false;
        while (_ready) {
          final raw = await widget.channel.invokeMethod<String>('takePending');
          if (!mounted) return;
          if (raw == null) break;
          try {
            final link = AppLink.parse(raw);
            if (link != null) _pending.add(link);
          } on FormatException {
            _message(tr('链接无效，请检查搜索参数后重试。'));
          }
        }
        if (!_ready) return;
        while (_pending.isNotEmpty && _ready) {
          final link = _pending.removeAt(0);
          final mode = _workspace.mode;
          try {
            if (widget.onDeliver case final deliver?) {
              await deliver(link, mode);
            } else {
              _open(link, mode);
            }
          } catch (_) {
            if (mounted) _message(tr('暂时无法打开，请稍后重试。'));
          }
        }
      } while (_again && _ready);
    } on PlatformException {
      // Resume will retry the native inbox; an unavailable channel is not a link.
    } on MissingPluginException {
      // Non-Android application/widget hosts do not own this channel.
    } finally {
      _draining = false;
      if (_again && _ready) _changed();
    }
  }

  void _open(AppLink link, WorkspaceMode mode) {
    final navigator = Navigator.of(context);
    final previous = _route;
    final route = AdaptivePageRoute<void>(
      settings: RouteSettings(name: 'app-link/${link.target.name}'),
      builder: (context) {
        final page =
            widget.pageBuilder?.call(context, link, mode) ??
            _AppLinkPage(link: link, mode: mode);
        final controls = _controls;
        return controls == null
            ? page
            : WorkspaceControlsScope(
                runtime: controls.runtime,
                player: controls.player,
                activeDownloads: controls.activeDownloads,
                child: page,
              );
      },
    );
    _route = route;
    _routeMode = mode;
    if (previous?.isCurrent == true) {
      unawaited(navigator.pushReplacement<void, void>(route));
    } else {
      if (previous?.navigator == navigator) navigator.removeRoute(previous!);
      unawaited(navigator.push<void>(route));
    }
    route.popped.then((_) {
      if (identical(_route, route)) _route = null;
    });
  }

  void _message(String value) => unawaited(_snackbar.showSnackbar(value));

  @override
  void dispose() {
    if (_supported) {
      widget.channel.setMethodCallHandler(null);
      WidgetsBinding.instance.removeObserver(this);
    }
    _runtime?.removeListener(_changed);
    widget.workspace?.removeListener(_changed);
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

class _AppLinkPage extends StatefulWidget {
  const _AppLinkPage({required this.link, required this.mode});
  final AppLink link;
  final WorkspaceMode mode;
  @override
  State<_AppLinkPage> createState() => _AppLinkPageState();
}

class _AppLinkPageState extends State<_AppLinkPage> {
  final _snackbar = MiuixSnackbarHostState();
  late final Future<Widget> _page = _createPage();

  Future<Widget> _createPage() async {
    final local = widget.mode == WorkspaceMode.local;
    final link = widget.link;
    if (link.target == AppLinkTarget.search) {
      if (local) return const AndroidLocalMusicPage(searchRequest: 1);
      return _frame(
        tr('搜索'),
        (padding) => SearchPage(padding: padding, snackbarHost: _snackbar),
      );
    }
    if (link.target == AppLinkTarget.settings) {
      if (local) return const LocalSettingsPage(secondary: true);
      return _frame(
        tr('设置'),
        (padding) => SettingsPage(padding: padding, snackbarHost: _snackbar),
      );
    }
    final favorite = link.target == AppLinkTarget.favorites;
    if (favorite && local) {
      final session = await LocalMusicRuntime.open();
      Future<void> play(List<Track> tracks, {int startIndex = 0}) async {
        final player = PlayerService.instance;
        player.setLocalMediaResolver(session.resolver);
        await player.playQueue(tracks, startIndex: startIndex);
        if (player.playbackError.value != null) {
          throw StateError('local_playback_failed');
        }
      }

      return LocalTrackList(
        library: session.library,
        source: null,
        onPlay: (track) => play([track]),
        onPlayQueue: play,
        collectionDetail: true,
      );
    }
    final library = await LibraryService.open();
    return CollectionPage(
      entity: MusicEntity.local(
        ownerId: local ? Track.localProviderId : 'baka',
        kind: SearchKind.sheet,
        raw: {
          'id': local ? 'local-history' : (favorite ? 'favorite' : 'history'),
          'title': tr(favorite ? '我喜欢' : '最近播放'),
        },
      ),
      localLoader: favorite
          ? library.favorites
          : () => library.history(localOnly: local, limit: 500),
      removeTrack: favorite
          ? library.removeFavorite
          : library.removeFromHistory,
    );
  }

  Widget _frame(String title, Widget Function(EdgeInsets) content) =>
      MiuixScaffold(
        containerColor: Colors.transparent,
        topBar: WallpaperSmallTopAppBar(
          title: title,
          navigationIcon: MiuixIconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Icon(Icons.arrow_back),
          ),
        ),
        content: content,
      );

  @override
  void dispose() {
    _snackbar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemeWallpaper(
    child: Stack(
      children: [
        FutureBuilder<Widget>(
          future: _page,
          builder: (context, snapshot) =>
              snapshot.data ??
              _frame(
                tr('音乐'),
                (_) => Center(
                  child: snapshot.hasError
                      ? Text(tr('暂时无法打开，请返回后重试。'))
                      : const CircularProgressIndicator(),
                ),
              ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.viewPaddingOf(context).bottom + 88,
          child: MiuixSnackbarHost(state: _snackbar),
        ),
      ],
    ),
  );
}
