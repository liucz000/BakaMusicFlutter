import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../rust/bridge.dart';

/// The native store owns validation, persistence and the DSP configuration.
class HpxSettings {
  HpxSettings({required this.command});

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static final instance = HpxSettings(
    command: (request) async => Map<String, dynamic>.from(
      await RustBridge.instance.callEntry('', '__hpxSettings', [request])
          as Map,
    ),
  );
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) command;
  final preferences = ValueNotifier<Map<String, dynamic>>({
    'enabled': false,
    'mode': 'default',
    'headphones': 'earbuds',
  });
  final available = ValueNotifier(false);
  Future<void> _pending = Future.value();
  Future<void> Function()? onApplied;

  Future<void> initialize() async {
    if (!supported) return;
    try {
      await open('${(await getApplicationSupportDirectory()).path}/hpx');
    } catch (_) {
      available.value = false;
      debugPrint('Headphone preferences unavailable; using default playback.');
    }
  }

  Future<void> open(String directory) async {
    final result = await command({'op': 'open', 'directory': directory});
    preferences.value = Map<String, dynamic>.unmodifiable(
      result['preferences'] as Map,
    );
    available.value = true;
  }

  Future<void> change(String key, Object value) {
    final next = _pending.then((_) async {
      if (!available.value) throw StateError('Headphone settings unavailable');
      final result = await command({
        'op': 'set',
        'preferences': {...preferences.value, key: value},
      });
      preferences.value = Map<String, dynamic>.unmodifiable(
        result['preferences'] as Map,
      );
      await onApplied?.call();
    });
    _pending = next.catchError((Object _) {});
    return next;
  }
}
