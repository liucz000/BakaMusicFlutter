import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../rust/bridge.dart';

/// Rust validates, persists and applies every configuration before publication.
class AudioEffectsSettings {
  AudioEffectsSettings({required this.command});

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static bool _licenseRegistered = false;
  static Future<bool> openSystemEqualizer(int? audioSessionId) async =>
      await const MethodChannel('cc.baka.music/audio-effects')
          .invokeMethod<bool>('openSystemEqualizer', {
            'audioSessionId': audioSessionId,
          }) ??
      false;
  static final instance = AudioEffectsSettings(
    command: (request) async => Map<String, dynamic>.from(
      await RustBridge.instance.callEntry('', '__audioEffects', [request])
          as Map,
    ),
  );
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) command;
  final preferences = ValueNotifier<Map<String, dynamic>>({});
  final available = ValueNotifier(false);
  final restoreError = ValueNotifier(false);
  Future<void> _pending = Future.value();
  bool _activationPending = false;
  Future<void> Function()? onApplied;

  Future<void> initialize() async {
    if (!_licenseRegistered) {
      _licenseRegistered = true;
      LicenseRegistry.addLicense(() async* {
        final license = await rootBundle.loadString(
          'third_party/licenses/AutoEq-MIT.txt',
        );
        yield LicenseEntryWithLineBreaks(['AutoEq'], license);
      });
    }
    if (!supported) return;
    try {
      await open(
        '${(await getApplicationSupportDirectory()).path}/audio-effects',
      );
    } catch (_) {
      available.value = false;
      debugPrint('Audio effects preferences unavailable.');
    }
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<void> open(String directory) => _serialize(() async {
    final result = await command({'op': 'open', 'directory': directory});
    _publish(result);
    available.value = true;
  });

  bool get hasEnabledEffects => _enabled(preferences.value);

  bool _enabled(Map<String, dynamic> prefs) => const [
    'equalizerEnabled',
    'hallEnabled',
    'reverbEnabled',
    'compressorEnabled',
    'loudnessEnabled',
  ].any((key) => prefs[key] == true);

  void _publish(Map<String, dynamic> result) {
    restoreError.value = result['restoreError'] == true;
    // Detach nested lists/maps so a slider draft cannot mutate committed state.
    preferences.value = _freeze(result['preferences']) as Map<String, dynamic>;
  }

  Object? _freeze(Object? value) {
    if (value is Map) {
      return Map<String, dynamic>.unmodifiable(
        value.map((key, v) => MapEntry(key as String, _freeze(v))),
      );
    }
    if (value is List) return List<Object?>.unmodifiable(value.map(_freeze));
    return value;
  }

  Future<void> _apply(Map<String, dynamic> request) async {
    if (!available.value) throw StateError('Audio effects unavailable');
    final wasEnabled = _enabled(preferences.value);
    final result = await command(request);
    _publish(result);
    if (!_enabled(preferences.value)) {
      _activationPending = false;
    } else if (!wasEnabled) {
      _activationPending = true;
    }
    if (_activationPending && onApplied != null) {
      await onApplied!();
      _activationPending = false;
    }
  }

  Future<void> change(String key, Object value) => update({key: value});
  Future<void> update(Map<String, dynamic> delta) {
    final frozen = jsonDecode(jsonEncode(delta)) as Map<String, dynamic>;
    return _serialize(
      () => _apply({
        'op': 'set',
        'preferences': {...preferences.value, ...frozen},
      }),
    );
  }

  Future<List<Map<String, dynamic>>> presets() => _serialize(() async {
    final result = await command({'op': 'presets'});
    return (result['presets'] as List)
        .map((p) => Map<String, dynamic>.from(p as Map))
        .toList();
  });
  Future<void> selectPreset(String id) =>
      _serialize(() => _apply({'op': 'selectPreset', 'id': id}));
  Future<void> importPreset(String name, String text) {
    if (utf8.encode(text).length > 65536) {
      return Future.error(FormatException('Preset exceeds 64 KiB'));
    }
    return _serialize(
      () => _apply({'op': 'import', 'name': name, 'text': text}),
    );
  }

  Future<String> exportPreset(String format) => _serialize(() async {
    final result = await command({'op': 'export', 'format': format});
    return result['text'] as String;
  });
  Future<List<List<double>>> response({int? sampleRate}) =>
      _serialize(() async {
        final result = await command({
          'op': 'response',
          if (sampleRate != null) 'sampleRate': sampleRate,
        });
        return (result['points'] as List)
            .map((p) => (p as List).map((v) => (v as num).toDouble()).toList())
            .toList();
      });
}
