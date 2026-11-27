import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
import '../plugins/plugin_contract.dart' show normalizeEntityId;
import '../rust/collection_order.dart';
import 'plugin_discovery.dart' show SearchKind;

/// Current collection keys retain the original numeric/string ID type.
String collectionSortKey({
  required bool local,
  required String ownerId,
  required SearchKind kind,
  required Object id,
}) =>
    'collection.sort.v2.${jsonEncode([local ? 'local' : 'remote', ownerId, kind.key, normalizeEntityId(id)])}';

Future<void> migrateCollectionSortPreference(
  SharedPreferences preferences, {
  required bool local,
  required String ownerId,
  required SearchKind kind,
  required Object id,
}) async {
  final key = collectionSortKey(
    local: local,
    ownerId: ownerId,
    kind: kind,
    id: id,
  );
  if (preferences.containsKey(key)) return;
  final legacyKey =
      'collection.sort.v1.${jsonEncode([local ? 'local' : 'remote', ownerId, kind.key, id.toString()])}';
  final value = preferences.get(legacyKey);
  if (value is! String) return;
  // The old collection ID was stringified. Copy only when the live collection
  // supplies its typed identity, and preserve the original for recovery.
  final oldOrder = preferences.get('$legacyKey.custom');
  if (oldOrder is List<String>) {
    final migrated = <String>[];
    for (final member in oldOrder) {
      try {
        final parts = jsonDecode(member) as List;
        if (parts.length == 2 && parts[0] is String && parts[0].isNotEmpty) {
          migrated.add(
            jsonEncode([parts[0], 'music', normalizeEntityId(parts[1])]),
          );
        }
      } on FormatException {
        // Preserve malformed old values in the legacy key only.
      } on TypeError {
        // Preserve malformed old values in the legacy key only.
      }
    }
    if (!await preferences.setStringList('$key.custom', migrated)) {
      await preferences.reload();
      throw StateError('collection_preference_migration_failed');
    }
  }
  if (!await preferences.setString(key, value)) {
    await preferences.reload();
    throw StateError('collection_preference_migration_failed');
  }
}

List<Track> backupCustomOrder(
  SharedPreferences preferences,
  List<Track> tracks, {
  required String ownerId,
  required String id,
}) {
  final key = collectionSortKey(
    local: true,
    ownerId: ownerId,
    kind: SearchKind.sheet,
    id: id,
  );
  if (preferences.get(key) != 'custom') {
    if (preferences.containsKey(key)) return tracks;
    final legacyKey =
        'collection.sort.v1.${jsonEncode(['local', ownerId, 'sheet', id])}';
    if (preferences.get(legacyKey) != 'custom') return tracks;
    final order = <String>[];
    final legacyOrder = preferences.get('$legacyKey.custom');
    for (final value
        in legacyOrder is List<String> ? legacyOrder : <String>[]) {
      try {
        final parts = jsonDecode(value) as List;
        if (parts.length == 2 && parts[0] is String && parts[0].isNotEmpty) {
          order.add(
            jsonEncode([parts[0], 'music', normalizeEntityId(parts[1])]),
          );
        }
      } on FormatException {
        // Original input remains saved for recovery.
      } on TypeError {
        // Original input remains saved for recovery.
      }
    }
    return NativeCollectionOrder.resolve(order, tracks).tracks;
  }
  return NativeCollectionOrder.resolve(
    preferences.getStringList('$key.custom') ?? [],
    tracks,
  ).tracks;
}
