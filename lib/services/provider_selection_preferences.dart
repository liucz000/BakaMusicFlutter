import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const homeProviderPreferenceKey = 'home.provider.v2';
const searchProviderPreferenceKey = 'search.selection.v2';
const lyricSearchProviderPreferenceKey = 'search.lyricSelection.v2';
const importProviderPreferenceKey = 'musicInput.importProvider.v2';
const playProviderPreferenceKey = 'musicInput.playProvider.v2';

/// Versioned adapters copy known ownership fields only. Retaining the old key
/// allows recovery if an older, lossy selection cannot be resolved later.
Future<String?> readProviderPreference(
  SharedPreferences preferences,
  String key,
  String legacyKey,
) async {
  final current = preferences.get(key);
  if (preferences.containsKey(key)) return current is String ? current : null;
  final legacy = preferences.get(legacyKey);
  if (legacy is! String) return null;
  if (!await preferences.setString(key, legacy)) {
    await preferences.reload();
    throw StateError('provider_preference_migration_failed');
  }
  return legacy;
}

Future<Map<String, dynamic>> readSearchProviderPreference(
  SharedPreferences preferences, {
  required bool lyrics,
}) async {
  final key = lyrics
      ? lyricSearchProviderPreferenceKey
      : searchProviderPreferenceKey;
  final current = preferences.get(key);
  if (preferences.containsKey(key)) {
    if (current is! String) return {};
    final saved = Map<String, dynamic>.from(jsonDecode(current) as Map);
    if (saved.containsKey('pluginId')) {
      throw const FormatException('Legacy alias in current provider selection');
    }
    return saved;
  }
  final legacyKey = lyrics ? 'search.lyricSelection.v1' : 'search.selection.v1';
  final legacy = preferences.get(legacyKey);
  if (legacy is! String) return {};
  final saved = Map<String, dynamic>.from(jsonDecode(legacy) as Map);
  if (saved.containsKey('providerId') &&
      saved.containsKey('pluginId') &&
      saved['providerId'] != saved['pluginId']) {
    throw const FormatException('Conflicting saved provider selection');
  }
  final migrated = {
    for (final entry in saved.entries)
      if (entry.key != 'pluginId') entry.key: entry.value,
    if (saved['pluginId'] != null) 'providerId': saved['pluginId'],
  };
  if (!await preferences.setString(key, jsonEncode(migrated))) {
    await preferences.reload();
    throw StateError('provider_preference_migration_failed');
  }
  return migrated;
}
