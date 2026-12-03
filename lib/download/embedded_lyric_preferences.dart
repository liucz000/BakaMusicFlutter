import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'embedded_lyric_options.dart';

/// Shared with download settings, including local-only sessions where the
/// download service has not been opened.
abstract final class EmbeddedLyricPreferences {
  static const key = 'download.embeddedLyrics.v1';
  static Future<void> _writes = Future.value();
  static EmbeddedLyricOptions? _beforeSave;

  /// SharedPreferences updates its cache before the backing store accepts a
  /// write. Local edits must observe the last committed choice during a save.
  static Future<void> save(Future<void> Function() write) {
    final operation = _writes.then((_) async {
      _beforeSave = await load();
      try {
        await write();
      } finally {
        _beforeSave = null;
      }
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  static Future<EmbeddedLyricOptions> load() async {
    final prefs = await SharedPreferences.getInstance();
    final committed = _beforeSave;
    if (committed != null) return committed;
    final saved = prefs.get(key);
    if (saved is String) {
      try {
        return EmbeddedLyricOptions.fromJson(jsonDecode(saved)) ??
            EmbeddedLyricOptions.legacy;
      } on FormatException {
        // Match download restore's fallback for old or corrupt preferences.
      }
    }
    return EmbeddedLyricOptions.legacy;
  }
}
