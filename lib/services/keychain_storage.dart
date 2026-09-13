import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small secret values that need platform-protected storage.
///
/// iOS is backed by the native Keychain bridge. Other platforms return null
/// from reads and report unsupported writes so existing storage policies can
/// remain explicit at the call site.
class KeychainStorage {
  KeychainStorage({
    TargetPlatform? platform,
    MethodChannel? channel,
  }) : _platform = platform ?? defaultTargetPlatform,
       _channel = channel ?? const MethodChannel('cc.baka.music/keychain');

  static final instance = KeychainStorage();

  final TargetPlatform _platform;
  final MethodChannel _channel;

  bool get isSupported => _platform == TargetPlatform.iOS;

  Future<String?> read(String key) async {
    if (!isSupported) return null;
    return _channel.invokeMethod<String>('read', {'key': key});
  }

  Future<bool> write(String key, String value) async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('write', {
          'key': key,
          'value': value,
        }) ??
        false;
  }

  Future<bool> delete(String key) async {
    if (!isSupported) return false;
    return await _channel.invokeMethod<bool>('delete', {'key': key}) ?? false;
  }
}
