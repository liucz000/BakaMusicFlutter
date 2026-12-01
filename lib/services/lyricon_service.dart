import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../data/model/models.dart';
import '../lyric/native_lyric_timeline.dart';
import '../rust/bridge.dart';
import 'player_service.dart';

/// One sample from the shared player, independent of the visible workspace.
class LyriconSnapshot {
  const LyriconSnapshot({
    required this.track,
    required this.installedTrack,
    required this.playbackToken,
    required this.sourceRevision,
    required this.position,
    required this.ready,
    required this.playing,
    this.duration,
    this.speed = 1,
    this.offsetMs = 0,
  });

  final Track? track, installedTrack;
  final int playbackToken, sourceRevision, offsetMs;
  final Duration position;
  final Duration? duration;
  final bool ready, playing;
  final double speed;

  bool get matching =>
      track != null &&
      installedTrack != null &&
      track!.providerId == installedTrack!.providerId &&
      track!.id == installedTrack!.id;
}

/// Orders platform writes and rejects lyrics belonging to a retired playback.
/// All lyric format, vocal-role and clock calculations remain in Rust.
class LyriconPublisher {
  LyriconPublisher({
    required this.send,
    required this.load,
    this.onError,
    this.retryDelay = const Duration(seconds: 2),
  });

  final Future<void> Function(String, Object?) send;
  final Future<LyricText> Function(Track, int) load;
  final void Function(Object)? onError;
  final Duration retryDelay;
  Timer? _retry;
  Future<void> _writes = Future.value();
  LyriconSnapshot? _latest;
  String? _requestKey, _songKey, _stateKey;
  List<Map<String, dynamic>> _lyrics = const [];
  int _generation = 0, _lyricRevision = 0;
  bool _disposed = false, _replay = false;

  Future<void> get idle => _writes;

  void update(LyriconSnapshot sample, {bool discontinuity = false}) {
    if (_disposed) return;
    _latest = sample;
    if (_replay) {
      _replay = false;
      _songKey = _stateKey = null;
    }
    final track = sample.track;
    final key = sample.matching
        ? jsonEncode([
            track!.providerId,
            track.id,
            sample.playbackToken,
            sample.sourceRevision,
          ])
        : null;
    if (_requestKey != key) {
      _retry?.cancel();
      _retry = null;
      _requestKey = key;
      _generation++;
      _lyrics = const [];
      _lyricRevision++;
      _songKey = null;
      discontinuity = true;
      if (key != null) {
        unawaited(_load(track!, sample.playbackToken, _generation));
      }
    }
    _publishSong(sample);
    final state = <String, Object>{
      'position': sample.matching
          ? NativeLyricMath.offsetPosition(
                  sample.position.inMicroseconds,
                  sample.offsetMs,
                  false,
                ) ~/
                1000
          : 0,
      'playing': sample.matching && sample.ready && sample.playing,
      'speed': sample.speed,
      'discontinuity': discontinuity,
    };
    final stateKey = jsonEncode(state);
    if (discontinuity || _stateKey != stateKey) {
      _stateKey = stateKey;
      _enqueue('setState', state);
    }
  }

  void _publishSong(LyriconSnapshot sample) {
    final track = sample.matching ? sample.track : null;
    // Comparing presentation fields must not encode the entire word timeline
    // on every progress tick. A successful load advances its own revision.
    final songKey = jsonEncode([
      track?.providerId,
      track?.id,
      track?.title,
      track?.artists,
      sample.duration?.inMilliseconds ?? track?.durationMs,
      _lyricRevision,
    ]);
    if (_songKey == songKey) return;
    final song = track == null
        ? null
        : <String, Object?>{
            'id': jsonEncode(['baka', track.providerId, track.id]),
            'name': track.title,
            'artist': track.artists.join(' / '),
            'duration':
                sample.duration?.inMilliseconds ?? track.durationMs ?? 0,
            'lyrics': _lyrics,
          };
    _songKey = songKey;
    _enqueue('setSong', song);
  }

  Future<void> _load(
    Track track,
    int token,
    int generation, [
    int attempt = 0,
  ]) async {
    try {
      final result = await load(track, token);
      if (_disposed || generation != _generation) return;
      _lyrics = result.lyriconLines ?? const [];
      _lyricRevision++;
      _songKey = null;
      _publishSong(_latest!);
    } catch (error) {
      if (_disposed || generation != _generation) return;
      onError?.call(error);
      // A transient network failure must not strand the provider blank for
      // this entire playback. Bound retries and retire them with the source.
      if (attempt < 3) {
        _retry = Timer(retryDelay * (1 << attempt), () {
          if (!_disposed && generation == _generation) {
            unawaited(_load(track, token, generation, attempt + 1));
          }
        });
      }
    }
  }

  void _enqueue(String method, Object? arguments) {
    final generation = _generation;
    _writes = _writes.then((_) async {
      if (_disposed || generation != _generation) return;
      try {
        await send(method, arguments);
      } catch (error) {
        _replay = true;
        onError?.call(error);
      }
    });
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _retry?.cancel();
    _generation++;
    await _writes;
    await send('dispose', null);
  }
}

/// Native provider stays attached to the audio engine while the app is hidden.
class LyriconService {
  LyriconService._();
  static final instance = LyriconService._();
  static bool _licenseRegistered = false;
  static const channel = MethodChannel('cc.baka.music/lyricon');
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void>? _initialization;
  Timer? _timer;
  LyriconPublisher? _publisher;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final error = ValueNotifier<String?>(null);
  PlayerService get _player => PlayerService.instance;

  Future<void> initialize() {
    if (!supported) return Future.value();
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    if (!_licenseRegistered) {
      _licenseRegistered = true;
      LicenseRegistry.addLicense(() async* {
        final license = await rootBundle.loadString(
          'third_party/licenses/Lyricon-API-Apache-2.0.txt',
        );
        yield LicenseEntryWithLineBreaks(['Lyricon Provider SDK'], license);
      });
    }
    await channel.invokeMethod<void>('initialize');
    await channel.invokeMethod<void>('setDisplay', {
      'translation': true,
      'roma': true,
    });
    _publisher = LyriconPublisher(
      send: (method, args) => channel.invokeMethod<void>(method, args),
      load: (track, token) =>
          RustBridge.instance.getLyric(track, playbackToken: token),
      onError: (value) => error.value = value.toString(),
    );
    _player.currentTrack.addListener(_snapshot);
    _player.handler.metadataTrack.addListener(_snapshot);
    _player.lyricSourceRevision.addListener(_snapshot);
    _player.lyricOffsetMs.addListener(_seek);
    final player = _player.handler.player;
    _subscriptions.addAll([
      player.playbackEventStream.listen((_) => _snapshot()),
      player.playerStateStream.listen((_) => _snapshot()),
      player.speedStream.listen((_) => _seek()),
      player.positionDiscontinuityStream.listen((_) => _seek()),
    ]);
    _snapshot();
    _timer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _snapshot(),
    );
  }

  void _seek() => _snapshot(discontinuity: true);

  void _snapshot({bool discontinuity = false}) {
    final player = _player.handler.player;
    _publisher?.update(
      LyriconSnapshot(
        track: _player.currentTrack.value,
        installedTrack: _player.handler.metadataTrack.value,
        playbackToken: _player.lyricPlaybackToken,
        sourceRevision: _player.lyricSourceRevision.value,
        position: player.position,
        duration: player.duration,
        ready: player.processingState == ProcessingState.ready,
        playing: player.playing,
        speed: player.speed,
        offsetMs: _player.lyricOffsetMs.value,
      ),
      discontinuity: discontinuity,
    );
  }

  Future<void> dispose() async {
    _timer?.cancel();
    if (_publisher == null) return;
    _player.currentTrack.removeListener(_snapshot);
    _player.handler.metadataTrack.removeListener(_snapshot);
    _player.lyricSourceRevision.removeListener(_snapshot);
    _player.lyricOffsetMs.removeListener(_seek);
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await _publisher!.dispose();
    _publisher = null;
    _initialization = null;
  }
}
