import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum DesktopIconResult {
  requested,
  updated,
  saved,
  cancelled,
  unavailable,
  rateLimited,
  permissionDenied,
}

/// Android owns pinned shortcuts; iOS exports a PNG to Files for the user's
/// Shortcuts > Open App > Add to Home Screen flow. Neither replaces bundle
/// resources, requests broad storage access, or reports a request as installed.
class AppIconDesktop {
  AppIconDesktop({TargetPlatform? platform, MethodChannel? channel})
    : platform = platform ?? defaultTargetPlatform,
      _channel = channel ?? const MethodChannel('cc.baka.music/app_icon');

  final TargetPlatform platform;
  final MethodChannel _channel;
  bool get isAndroid => platform == TargetPlatform.android;
  bool get isIOS => platform == TargetPlatform.iOS;

  Future<DesktopIconResult> apply(Uint8List png) async {
    if (!isAndroid && !isIOS) return DesktopIconResult.unavailable;
    try {
      final result = await _channel.invokeMethod<String>(
        isAndroid ? 'pinShortcut' : 'exportIcon',
        {'png': png},
      );
      return switch (result) {
        'requested' => DesktopIconResult.requested,
        'updated' => DesktopIconResult.updated,
        'saved' => DesktopIconResult.saved,
        'cancelled' => DesktopIconResult.cancelled,
        'unavailable' => DesktopIconResult.unavailable,
        'rate_limited' => DesktopIconResult.rateLimited,
        'permission_denied' => DesktopIconResult.permissionDenied,
        _ => throw PlatformException(code: 'app_icon_result'),
      };
    } on MissingPluginException {
      return DesktopIconResult.unavailable;
    }
  }
}
