import '../l10n/strings.dart';

import 'package:flutter/services.dart';

import '../data/model/models.dart';
import '../rust/bridge.dart';

enum TrackShareResult { opened, copied, failed }

class TrackShareService {
  static const channel = MethodChannel('cc.baka.music/share');

  static Future<TrackShareResult> share(Track track) async {
    try {
      final payload = await RustBridge.instance.callEntry(
        track.platform,
        '__musicShare',
        [
          {
            ...(track.raw.isEmpty ? track.toPluginJson() : track.raw),
            'platform': track.platform,
          },
        ],
      );
      return await present(payload as Map, title: track.title);
    } catch (_) {
      return TrackShareResult.failed;
    }
  }

  /// Platform glue only: all URL resolution and text formatting live in Rust.
  static Future<TrackShareResult> present(
    Map payload, {
    required String title,
  }) async {
    final message = payload['message'] as String? ?? '';
    if (message.isEmpty) return TrackShareResult.failed;
    try {
      if (await channel.invokeMethod<bool>('shareText', {
            'title': title,
            'message': message,
            'chooserTitle': tr('分享歌曲'),
          }) ==
          true) {
        return TrackShareResult.opened;
      }
    } catch (_) {
      // Missing or failed system share falls through to desktop-style copying.
    }
    try {
      await Clipboard.setData(ClipboardData(text: message));
      return TrackShareResult.copied;
    } catch (_) {
      return TrackShareResult.failed;
    }
  }
}
