// BakaMusic - 应用入口。
//
// 启动顺序有依赖，全部在 runApp 之前完成：
//   1. 创建空插件引擎
//   2. 恢复用户导入的普通插件与 LX 音源
//   3. audio_service 初始化（通知栏媒体会话）
// 任何一步失败都直接显示错误页——绝不能带着坏状态进 UI（废案 A 的教训）。

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/material.dart';

import 'rust/bridge.dart';
import 'download/download_service.dart';
import 'services/library_service.dart';
import 'services/player_service.dart';
import 'services/quality_resolver.dart';
import 'ui/app.dart';
import 'ui/appearance.dart';
import 'ui/system_bars.dart';
import 'core/frame_diagnostics.dart';
import 'desktop_lyrics/desktop_lyric_service.dart';
import 'desktop_lyrics/desktop_lyric_overlay.dart';

@pragma('vm:entry-point')
void desktopLyricsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DesktopLyricOverlay());
}

Future<void> main() async {
  // Flutter 绑定先就位，assets/通道才可用。
  WidgetsFlutterBinding.ensureInitialized();
  await enableBakaEdgeToEdge();
  startFrameDiagnostics();

  runApp(const BootstrapApp());

  try {
    await AppearanceSettings.instance.restore();
    final sources = await loadScriptSources();
    await RustBridge.ensure(sources);

    final handler = await AudioService.init(
      builder: BakaAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'cc.baka.music.playback',
        androidNotificationChannelName: 'BakaMusic 播放',
        // Keep the service foreground through transient audio-focus pauses.
        // An explicit stop still releases the service and its notification.
        androidStopForegroundOnPause: false,
        androidNotificationIcon: 'drawable/ic_stat_music',
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    await LibraryService.open();
    final resolver = QualityResolver(RustBridge.instance);
    PlayerService.init(handler, RustBridge.instance, resolver: resolver);
    // 恢复上次播放状态（队列/模式/进度），不自动出声。
    await PlayerService.instance.restoreFromPrefs();
    await DesktopLyricService.instance.initialize();
    await DownloadService.open(resolver, RustBridge.instance);

    runApp(const BakaApp());
  } catch (error) {
    runApp(BootstrapErrorApp(error: error));
  }
}

/// 引擎加载期间的启动屏。
class BootstrapApp extends StatelessWidget {
  const BootstrapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(scaffoldBackgroundColor: Colors.white),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF121212),
      ),
      home: Builder(
        builder: (context) => BakaSystemBars(
          brightness: Theme.of(context).brightness,
          child: Scaffold(
            body: Center(
              child: Image.asset(
                'assets/branding/logo.png',
                width: 192,
                height: 192,
                fit: BoxFit.contain,
                semanticLabel: 'BakaMusic',
              ),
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
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: SingleChildScrollView(
              child: SelectableText(
                'BakaMusic 启动失败\n\n$error',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
