// BakaMusic - 应用入口。
//
// Independent services initialize concurrently; playback waits for its engine,
// audio session and library. Optional desktop lyrics report their own errors.

import 'package:baka_music/l10n/app_locale.dart';

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';

import 'player/player_appearance_settings.dart';

import 'rust/bridge.dart';
import 'download/download_service.dart';
import 'services/library_service.dart';
import 'services/player_service.dart';
import 'services/hpx_settings.dart';
import 'services/workspace_service.dart';
import 'services/workspace_application.dart';
import 'ui/shell/workspace_home.dart';
import 'services/local_music_runtime.dart';
import 'services/android_original_music.dart';
import 'services/quality_resolver.dart';
import 'ui/app.dart';
import 'ui/appearance.dart';
import 'ui/appearance_photo_picker.dart';
import 'ui/branding/app_icon_settings.dart';
import 'ui/branding/app_startup_logo.dart';
import 'ui/system_bars.dart';
import 'ui/wallpaper/wallpaper_settings.dart';
import 'core/frame_diagnostics.dart';
import 'core/startup_trace.dart';
import 'core/app_log.dart';
import 'core/startup_tasks.dart';
import 'desktop_lyrics/desktop_lyric_service.dart';
import 'services/bluetooth_lyric_service.dart';
import 'services/audio_mixing_settings.dart';
import 'services/external_document_inbox.dart';
import 'desktop_lyrics/desktop_lyric_overlay.dart';

// Android installs start locally unless a developer explicitly overrides entry.
// Desktop retains its existing entry until native local startup is supported.
final _localStartup = const bool.hasEnvironment('BAKA_LOCAL_STARTUP')
    ? const bool.fromEnvironment('BAKA_LOCAL_STARTUP')
    : Platform.isAndroid;

@pragma('vm:entry-point')
void desktopLyricsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DesktopLyricOverlay());
}

Future<void> main() async {
  StartupTrace.begin();
  // Flutter 绑定先就位，assets/通道才可用。
  WidgetsFlutterBinding.ensureInitialized();
  installAppLogHooks();
  try {
    await StartupTrace.stage('appLog', AppLog.instance.initialize);
    await StartupTrace.stage(
      'externalDocumentInbox',
      ExternalDocumentInbox.instance.initialize,
    );
    await StartupTrace.stage(
      'originalMusicInbox',
      AndroidOriginalMusicInbox.instance.initialize,
    );
    // Restore branding before the first Flutter frame, avoiding a flash of the
    // bundled logo followed by the custom image. No plugin engine is needed.
    await Future.wait([
      StartupTrace.stage('localeRestore', AppLocale.instance.restore),
      StartupTrace.stage(
        'startupLogoRestore',
        AppIconSettings.instance.restore,
      ),
    ]);
    // Configure system bars before attaching the bootstrap UI.
    await StartupTrace.stage('edgeToEdge', enableBakaEdgeToEdge);
    startFrameDiagnostics();

    runApp(const BootstrapApp());
    StartupTrace.mark('bootstrapRunApp');

    await _startup();
    runApp(
      BakaApp(
        home: _localStartup
            ? WorkspaceHome(
                runtime: WorkspaceApplication.current!.runtime,
                player: PlayerService.instance,
              )
            : null,
      ),
    );
    StartupTrace.mark('appRunApp');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      StartupTrace.mark('appFrameBuilt');
    });
    if (StartupTrace.enabled) {
      // Diagnostics must not extend the measured bootstrap path or fail the UI.
      try {
        final profile = await RustBridge.instance.startupProfile();
        final states = (profile['runtimeStates'] as Map?)?.values ?? const [];
        StartupTrace.mark(
          'rustStartupProfile',
          // IDs can encode subscription URLs/tokens; keep device logs compact
          // and avoid Android logcat truncating the lazy-runtime evidence.
          extra: {
            for (final key in [
              'engineNewMs',
              'pluginLoadMs',
              'pluginSumMs',
              'reloadMs',
              'workers',
            ])
              key: profile[key],
            'runtimeCounts': {
              for (final state in ['pending', 'ready', 'failed'])
                state: states.where((value) => value['state'] == state).length,
            },
          },
        );
      } catch (error) {
        StartupTrace.mark('profileError', extra: {'error': '$error'});
      }
    }
  } catch (error, stack) {
    AppLog.instance.record(
      '启动失败',
      level: 'ERROR',
      tag: 'Startup',
      error: error,
      stack: stack,
    );
    runApp(BootstrapErrorApp(error: error));
    StartupTrace.mark('bootstrapError', extra: {'error': '$error'});
  }
  StartupTrace.summary();
}

/// runApp(BakaApp()) 之前的全部启动工作。
Future<void> _startup() => WorkspaceApplication.bootstrap(_startupBody);

Future<void> _startupBody(void Function(WorkspaceApplication) publish) async {
  if (_localStartup && !Platform.isAndroid && !Platform.isIOS) {
    throw UnsupportedError('local_startup_mobile_only');
  }
  final failures = StartupTasks();
  WorkspaceService? playbackWorkspace;
  WorkspaceApplication? application;

  // 四组互不依赖的工作立刻起飞。
  final appearance = failures.guard('appearanceRestore', () async {
    await Future.wait([
      AppearanceSettings.instance.restore(),
      PlayerAppearanceSettings.instance.initialize(),
      WallpaperSettings.instance.restore(),
      AppIconSettings.desktopInstance.restore(),
    ]);
  });
  final engine = failures.guard('engineAndPlugins', () async {
    if (_localStartup) {
      final policy = await WorkspaceService.open(localBootstrap: true);
      playbackWorkspace = policy;
      application = WorkspaceApplication.attach(
        policy: policy,
        bridge: RustBridge.instance,
      );
      publish(application!);
      return RustBridge.instance;
    }
    final sources = await loadScriptSources();
    final bridge = await RustBridge.ensure(sources);
    return bridge;
  });
  final audio = failures.guard('audioServiceInit', _openAudioService);
  final library = failures.guard('libraryOpen', LibraryService.open);

  // 按依赖顺序收取：PlayerService 需要引擎与音频会话，曲库与外观只需
  // 在进 UI 前就位。
  final bridge = await engine;
  final handler = await audio;
  await library;
  await appearance;
  // Route the one Android lost-photo mailbox by its persisted purpose; an icon
  // choice must never become a wallpaper. Avoid logging selected photo paths.
  try {
    await AppearancePhotoPicker.recover(
      importWallpaper: WallpaperSettings.instance.importImage,
      importStartupLogo: AppIconSettings.instance.importImage,
      importDesktopIcon: AppIconSettings.desktopInstance.importImage,
    );
  } catch (_) {
    debugPrint('Appearance photo recovery failed; previous settings retained.');
  }
  failures.throwFirst();

  final readyBridge = bridge!;
  await HpxSettings.instance.initialize();
  final resolver = application?.resolver ?? QualityResolver(readyBridge);
  PlayerService.init(
    handler!,
    readyBridge,
    resolver: resolver,
    localOnlyRestore: _localStartup,
    workspaceQueues: _localStartup,
    workspace: playbackWorkspace,
    persistenceKey: _localStartup ? 'player.local.state.v1' : 'player.state.v1',
    prepareLocalPlayback: (Platform.isAndroid || Platform.isIOS)
        ? () async {
            await LocalMusicRuntime.open();
          }
        : null,
  );
  HpxSettings.instance.onApplied = PlayerService.instance.reloadAudioEffects;
  if (!_localStartup) readyBridge.startLxUpdates();

  // Restore required state concurrently; desktop lyrics start afterwards so
  // their first snapshot sees the restored queue, without delaying the app.
  await failures.restorePlaybackServices(
    restorePlayback: PlayerService.instance.restoreFromPrefs,
    initializeBluetoothLyrics: BluetoothLyricService.instance.initialize,
    openDownloads: _localStartup
        ? null
        : () => DownloadService.open(resolver, readyBridge),
  );
  // Global playback controls and persisted overlay settings must be ready
  // before either workspace becomes interactive.
  await StartupTrace.stage(
    'desktopLyrics',
    DesktopLyricService.instance.initialize,
  ).catchError((Object error) {
    DesktopLyricService.instance.error.value = error.toString();
  });
  if (_localStartup) {
    await application!.activateStartup();
    PlayerService.instance.autoplayAfterWorkspaceStartup();
  }
}

/// Android 前台媒体服务 + 音频会话。与 Rust 引擎无关，可并行启动。
Future<BakaAudioHandler> _openAudioService() async {
  final handler = await AudioService.init(
    builder: BakaAudioHandler.new,
    config: AudioServiceConfig(
      androidNotificationChannelId: 'cc.baka.music.playback',
      androidNotificationChannelName: tr("BakaMusic 播放"),
      // Keep the service foreground through transient audio-focus pauses.
      // An explicit stop still releases the service and its notification.
      androidStopForegroundOnPause: false,
      androidNotificationIcon: 'drawable/ic_stat_music',
      artDownscaleWidth: 512,
      artDownscaleHeight: 512,
    ),
  );
  AudioMixingSettings.instance.isMusicPlaying = () => handler.player.playing;
  await AudioMixingSettings.instance.restore();
  return handler;
}

/// 引擎加载期间的启动屏。
class BootstrapApp extends StatelessWidget {
  const BootstrapApp({super.key});

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    return ListenableBuilder(
      listenable: AppLocale.instance,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: AppLocale.instance.locale,
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        localeListResolutionCallback: AppLocale.resolve,
        theme: ThemeData(scaffoldBackgroundColor: Colors.white),
        darkTheme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF121212),
        ),
        home: Builder(
          builder: (context) => BakaSystemBars(
            brightness: Theme.of(context).brightness,
            child: Scaffold(
              body: Center(child: const AppStartupLogo(holdFirstFrame: true)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 启动失败页。错误全量展示——这里是给用户看的，也是给开发看的。
class BootstrapErrorApp extends StatelessWidget {
  const BootstrapErrorApp({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    AppLocale.watch(context);

    return ListenableBuilder(
      listenable: AppLocale.instance,
      builder: (context, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: AppLocale.instance.locale,
        supportedLocales: AppLocale.supportedLocales,
        localizationsDelegates: AppLocale.delegates,
        localeListResolutionCallback: AppLocale.resolve,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: SingleChildScrollView(
                child: SelectableText(
                  tr("BakaMusic 启动失败\n\n{0}", [error]),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
