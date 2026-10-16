import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

class BackgroundPlayback {
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _channel = MethodChannel('cc.baka.music/background');
  static bool _notificationRequested = false;

  static Future<void> requestNotificationPermission() async {
    if (!supported ||
        _notificationRequested ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _notificationRequested = true;
    try {
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Media playback remains available when notification permission is denied.
    }
  }

  static Future<bool> openNotificationSettings() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('openNotificationSettings') ??
        false;
  }

  static Future<bool> openBatterySettings() async {
    if (!supported) return false;
    return await _channel.invokeMethod<bool>('openBatterySettings') ?? false;
  }

  static Future<void> finishForSleep() async {
    if (!supported) return;
    await _channel.invokeMethod<void>('finishForSleep');
  }
}
