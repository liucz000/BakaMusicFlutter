import 'bridge.dart';
import '../l10n/strings.dart';

/// WebDAV shares the application engine's native workspace transport.
class NativeWebDav {
  static Object failureMessage(Object error) {
    final message = switch (error) {
      RustBridgeException() => error.message,
      StateError() => error.message.toString(),
      _ => '',
    };
    return message.startsWith('workspace_') ? tr('云备份操作已停止。切换到在线后重试。') : error;
  }

  static Future<String?> transfer({
    required String url,
    required String username,
    required String password,
    required Map<String, dynamic>? workspacePermit,
    String? payload,
  }) => RustBridge.instance.transferWebDav({
    'url': url,
    'username': username,
    'password': password,
    'operation': payload == null ? 'restore' : 'backup',
    'payload': payload,
  }, workspacePermit: workspacePermit);
}
