import 'package:baka_music/l10n/strings.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../rust/bridge.dart';
import '../services/player_service.dart';
import 'desktop_lyric_settings.dart';

class DesktopLyricService with WidgetsBindingObserver {
  DesktopLyricService._() : _supported = supported;

  @visibleForTesting
  DesktopLyricService.forTesting() : _supported = true;

  final bool _supported;
  Future<void>? _initialization;
  static final instance = DesktopLyricService._();
  static bool get supported => !kIsWeb && Platform.isAndroid;
  static const channel = MethodChannel('cc.baka.music/desktop_lyrics');
  final settings = ValueNotifier(const DesktopLyricSettings());
  final error = ValueNotifier<String?>(null);
  PlayerService get _player => PlayerService.instance;
  SharedPreferences? _prefs;
  Timer? _timer;
  int _request = 0;
  bool _pendingPermission = false;
  bool _screenOn = true;
  Future<void> _writes = Future.value();
  Map<String, dynamic> _document = {'lines': <dynamic>[], 'title': 'BakaMusic'};

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> hideForSleep() async {
    if (!_supported) return;
    ++_request;
    _timer?.cancel();
    await channel.invokeMethod<void>('hide');
  }

  Future<void> _initialize() async {
    if (!_supported) return;
    _prefs = await SharedPreferences.getInstance();
    try {
      settings.value = DesktopLyricSettings.fromMap(
        jsonDecode(_prefs!.getString('desktopLyrics.v1') ?? '{}') as Map,
      );
    } catch (_) {
      settings.value = const DesktopLyricSettings();
    }
    // Restore the saved lock state too; users can unlock from settings.
    settings.addListener(_syncNotificationState);
    _syncNotificationState();
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'ready':
          await _send('document', _document);
          await _send('settings', settings.value.toMap());
          _snapshot();
        case 'patch':
          await update(Map<dynamic, dynamic>.from(call.arguments as Map));
        case 'playPause':
          if (_player.isPlaying) {
            await _player.handler.pause();
          } else {
            unawaited(_player.handler.play());
          }
        case 'previous':
          await _player.previous();
        case 'next':
          await _player.next();
        case 'error':
          error.value = call.arguments.toString();
        case 'screen':
          _screenOn = call.arguments == true;
          if (_screenOn) _snapshot();
      }
    });
    _player.currentTrack.addListener(_load);
    _player.lyricSourceRevision.addListener(_load);
    _player.handler.onToggleDesktopLyrics = () async {
      try {
        await _updateFrom((current) => current.notificationTapChanges);
      } catch (e) {
        error.value = tr("桌面歌词切换失败：{0}", [e]);
      }
    };
    _player.lyricOffsetMs.addListener(_snapshot);
    _player.handler.player.playerStateStream.listen((_) => _snapshot());
    _player.handler.player.playbackEventStream.listen((_) => _snapshot());
    if (settings.value.enabled) {
      try {
        await _apply();
      } catch (e) {
        settings.value = settings.value.patch({'enabled': false});
        error.value = '$e';
      }
    }
  }

  Future<void> update(Map<dynamic, dynamic> changes) =>
      _updateFrom((_) => changes);

  Future<void> _updateFrom(
    Map<dynamic, dynamic> Function(DesktopLyricSettings) changesFor,
  ) {
    final operation = _writes.then((_) async {
      await initialize();
      if (!_supported) return;
      // Resolve against the latest state inside the queue, not at tap time.
      final changes = changesFor(settings.value);
      var next = settings.value.patch(changes);
      if (changes['enabled'] == false) _pendingPermission = false;
      if (next.enabled &&
          !(await channel.invokeMethod<bool>('permission') ?? false)) {
        _pendingPermission = true;
        await channel.invokeMethod<void>('requestPermission');
        error.value = tr("请在系统设置允许显示在其他应用上层，返回后自动开启");
        return;
      }
      final wasEnabled = settings.value.enabled;
      settings.value = next;
      try {
        await _apply(reload: !wasEnabled && next.enabled);
        if (!await _prefs!.setString(
          'desktopLyrics.v1',
          jsonEncode(next.toMap()),
        )) {
          throw StateError(tr('设置未保存，请重试'));
        }
        error.value = null;
      } catch (e) {
        next = next.patch({'enabled': false});
        settings.value = next;
        _timer?.cancel();
        await _prefs!.setString('desktopLyrics.v1', jsonEncode(next.toMap()));
        error.value = tr("桌面歌词启动失败：{0}", [e]);
        rethrow;
      }
    });
    _writes = operation.catchError((Object e) {
      error.value = tr("桌面歌词操作失败：{0}", [e]);
    });
    return operation;
  }

  void _syncNotificationState() {
    _player.handler.setDesktopLyricsState(
      enabled: settings.value.enabled,
      locked: settings.value.locked,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_resume());
  }

  Future<void> _resume() async {
    try {
      final allowed = await channel.invokeMethod<bool>('permission') ?? false;
      if (_pendingPermission) {
        _pendingPermission = false;
        if (allowed) await update({'enabled': true});
      } else if (!allowed && settings.value.enabled) {
        await update({'enabled': false});
        error.value = tr("悬浮窗权限已关闭");
      }
    } catch (e) {
      error.value = '$e';
    }
  }

  Future<void> _apply({bool reload = true}) async {
    _timer?.cancel();
    if (!settings.value.enabled) {
      ++_request;
      await channel.invokeMethod<void>('hide');
      return;
    }
    await channel.invokeMethod<void>('show', settings.value.toMap());
    await _send('settings', settings.value.toMap());
    if (reload) _load();
    _snapshot();
    // Playback stays alive through the existing audio_service, not a second
    // media player. This timer keeps snapshots flowing while the app is hidden.
    _timer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _snapshot(),
    );
  }

  void _load() async {
    final request = ++_request;
    if (!settings.value.enabled) return;
    final track = _player.currentTrack.value;
    final playbackToken = _player.lyricPlaybackToken;
    _document = {
      'lines': <dynamic>[],
      'title': track?.title ?? 'BakaMusic',
      'status': track == null ? '等待播放' : '正在加载歌词…',
    };
    await _send('document', _document);
    if (track == null) return;
    try {
      final lyric = await RustBridge.instance.getLyric(
        track,
        playbackToken: playbackToken,
      );
      if (request != _request || !settings.value.enabled) return;
      // Rust owns decryption, format detection, repair and vocal metadata.
      final lines = lyric.parsedLines ?? const [];
      _document = {
        'title': track.title,
        'lines': lines.map(desktopLyricLine).toList(),
        'status': lines.isEmpty ? '暂无歌词' : '',
      };
    } catch (_) {
      if (request != _request) return;
      _document = {
        'title': track.title,
        'lines': <dynamic>[],
        'status': '歌词加载失败',
      };
    }
    await _send('document', _document);
  }

  void _snapshot() {
    if (!settings.value.enabled || !_screenOn) return;
    final p = _player.handler.player;
    unawaited(
      _send('snapshot', {
        'language': activeLanguage,
        'lyricOffsetMs': _player.lyricOffsetMs.value,
        'position': p.position.inMicroseconds / 1000,
        'duration': (p.duration ?? Duration.zero).inMicroseconds / 1000,
        'speed': p.playing && p.processingState == ProcessingState.ready
            ? p.speed
            : 0.0,
        'playing': p.playing,
      }),
    );
  }

  Future<void> _send(String method, Object data) async {
    try {
      await channel.invokeMethod<void>(method, data);
    } catch (e) {
      error.value = tr("桌面歌词同步失败：{0}", [e]);
    }
  }
}
