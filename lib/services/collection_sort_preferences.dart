import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/model/models.dart';
import '../rust/collection_order.dart';
import 'plugin_discovery.dart' show SearchKind;

/// Shared identity for the collection UI and backup export. Keep v1 keys so
/// existing drag orders remain readable after upgrading.
String collectionSortKey({
  required bool local,
  required String platform,
  required SearchKind kind,
  required Object id,
}) =>
    'collection.sort.v1.${jsonEncode([local ? 'local' : 'remote', platform, kind.key, id.toString()])}';

List<Track> backupCustomOrder(
  SharedPreferences preferences,
  List<Track> tracks, {
  required String platform,
  required String id,
}) {
  final key = collectionSortKey(
    local: true,
    platform: platform,
    kind: SearchKind.sheet,
    id: id,
  );
  if (preferences.getString(key) != 'custom') return tracks;
  return NativeCollectionOrder.resolve(
    preferences.getStringList('$key.custom') ?? [],
    tracks,
  ).tracks;
}
