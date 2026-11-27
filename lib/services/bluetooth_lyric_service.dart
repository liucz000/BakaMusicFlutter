import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/lyric/lyric_line.dart';
import '../lyric/native_lyric_timeline.dart';
import '../rust/bridge.dart';
import 'player_service.dart';

/// Publishes whole original lines only. Parsing, offsets and line selection use
/// the existing Rust pipeline, independently of either lyric UI's word mode.
class BluetoothLyricPublisher {
  BluetoothLyricPublisher(this.publish);
  final void Function(String?) publish;
  final _timeline = NativeLyricTimeline();
  List<LyricLine> _lines = const [];
  int _generation = 0;
  String? _last;

  void reset() {
    _generation++;
    _lines = const [];
    _timeline.dispose();
    _emit(null);
  }

  Future<void> load(Future<List<LyricLine>> Function() loader) async {
    reset();
    final generation = _generation;
    try {
      final lines = await loader();
      if (generation != _generation) return;
      _lines = lines;
      _timeline.setLines(lines);
    } catch (_) {
      // Missing/failed lyrics leave the real song title in the media session.
    }
  }

  void update(Duration position, int offsetMs, {required bool ready}) {
    if (!ready || _lines.isEmpty) {
      _emit(null);
      return;
    }
    final time = Duration(
      microseconds: NativeLyricMath.offsetPosition(
        position.inMicroseconds,
        offsetMs,
        false,
      ),
    );
    // The Rust anchor survives gaps/outro; active flags only describe singing.
    // Re-evaluate it on every snapshot so seeks/offsets do not retain stale text.
    final index = _timeline.at(time).anchor;
    _emit(index >= 0 ? _lines[index].text.trim() : null);
  }

  void _emit(String? line) {
    final next = line == null || line.isEmpty ? null : line;
    if (_last == next) return;
    _last = next;
    publish(next);
  }

  void clearPublishedLine() => _emit(null);

  void dispose() => reset();
}

class BluetoothLyricService {
  BluetoothLyricService._();
  static final instance = BluetoothLyricService._();
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  static const preferenceKey = 'bluetoothLyrics.enabled';
  final enabled = ValueNotifier(true);
  SharedPreferences? _prefs;
  Future<void>? _initialization;
  Future<void> _writes = Future.value();
  Timer? _timer;
  int _loadGeneration = 0;
  late BluetoothLyricPublisher _publisher;
  PlayerService get _player => PlayerService.instance;

  Future<void> initialize() {
    if (!supported) return Future.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    _prefs = await SharedPreferences.getInstance();
    _publisher = BluetoothLyricPublisher(_player.handler.setBluetoothLyric);
    _player.currentTrack.addListener(_load);
    _player.handler.metadataTrack.addListener(_load);
    _player.lyricSourceRevision.addListener(_load);
    _player.lyricOffsetMs.addListener(_snapshot);
    _player.handler.player.playbackEventStream.listen((_) => _snapshot());
    // A malformed device preference must not prevent offline startup.
    enabled.value = _prefs!.get(preferenceKey) != false;
    _apply();
    if (defaultTargetPlatform == TargetPlatform.android) _load();
  }

  Future<void> setEnabled(bool value) {
    final operation = _writes.then((_) async {
      await initialize();
      final prefs = _prefs;
      if (prefs == null) return;
      if (!await prefs.setBool(preferenceKey, value)) {
        throw StateError('Bluetooth lyric preference was not saved');
      }
      enabled.value = value;
      _apply();
    });
    _writes = operation.catchError((Object _) {});
    return operation;
  }

  void _apply() {
    _timer?.cancel();
    _publisher.clearPublishedLine();
    // Preserve the existing on-demand loader on platforms without OEM lyrics.
    if (defaultTargetPlatform != TargetPlatform.android) _load();
    if (!enabled.value) return;
    // Preference changes only affect title publication. Do not invalidate the
    // whole lyric load or clear the OEM's independently displayed second line.
    _snapshot();
    // audio_service owns background playback. No overlay/Bluetooth scan or
    // second media session; publish only when the line actually changes.
    _timer = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _snapshot(),
    );
  }

  bool get _matchingSource {
    final current = _player.currentTrack.value;
    final installed = _player.handler.metadataTrack.value;
    return current != null &&
        installed != null &&
        current.id == installed.id &&
        current.providerId == installed.providerId;
  }

  void _load() async {
    final generation = ++_loadGeneration;
    _publisher.reset();
    _player.handler.setBluetoothLyric(null);
    if (defaultTargetPlatform == TargetPlatform.android) {
      _player.handler.setOriginLyric(null);
    }
    if (!_matchingSource ||
        (!enabled.value && defaultTargetPlatform != TargetPlatform.android)) {
      return;
    }
    final track = _player.currentTrack.value!;
    await _publisher.load(() async {
      final lyric = await RustBridge.instance.getLyric(
        track,
        playbackToken: _player.lyricPlaybackToken,
      );
      if (generation != _loadGeneration || !_matchingSource) return const [];
      if (defaultTargetPlatform == TargetPlatform.android) {
        _player.handler.setOriginLyric(lyric.systemLrc);
      }
      return lyric.parsedLines ?? const [];
    });
    _snapshot();
  }

  void _snapshot() {
    if (!enabled.value) return;
    final player = _player.handler.player;
    _publisher.update(
      player.position,
      _player.lyricOffsetMs.value,
      ready: _matchingSource && player.processingState == ProcessingState.ready,
    );
  }
}
