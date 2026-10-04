import 'package:shared_preferences/shared_preferences.dart';

import '../data/db/library_db.dart';
import '../rust/bridge.dart';
import 'playback_state_persistence.dart';

/// UI acknowledgement only. Legacy presence is checked read-only by Rust;
/// neither this store nor the notice restores an online producer or queue.
class WorkspaceUpgradeNoticeStore {
  WorkspaceUpgradeNoticeStore({
    required this.isAcknowledged,
    required this.probe,
    required this.acknowledge,
  });

  static const preferenceKey = 'workspace.upgrade.notice.v1';
  final Future<bool> Function() isAcknowledged;
  final Future<bool> Function() probe;
  final Future<void> Function() acknowledge;

  factory WorkspaceUpgradeNoticeStore.device() => WorkspaceUpgradeNoticeStore(
    isAcknowledged: () async =>
        (await SharedPreferences.getInstance()).get(preferenceKey) == true,
    probe: () async {
      final prefs = await SharedPreferences.getInstance();
      final database = await LibraryDb.open();
      final result = await RustBridge.instance.callEntry(
        '',
        '__workspaceUpgradeNotice',
        [
          {
            'version': 1,
            'database': database.database.path,
            'legacyQueue': prefs.get(PlaybackStatePersistence.prefsKey),
            'plugins': prefs.get('plugins.sources.v1'),
          },
        ],
      ) as Map;
      return result['hasPreservedData'] as bool;
    },
    acknowledge: () async {
      if (!await (await SharedPreferences.getInstance()).setBool(
        preferenceKey,
        true,
      )) {
        throw StateError('upgrade_notice_not_saved');
      }
    },
  );

  Future<bool> shouldShow() async {
    if (await isAcknowledged()) return false;
    if (await probe()) return true;
    // A verified fresh install is settled now, so future online additions
    // cannot accidentally trigger an upgrade notice.
    await acknowledge();
    return false;
  }
}
