import 'package:flutter/services.dart';

import '../../l10n/strings.dart';
import '../../rust/bridge.dart';

class LocalPluginImportException implements Exception {
  LocalPluginImportException(
    this.imported,
    this.failures,
    this.kindDetectionFailed,
  );

  final int imported;
  final List<String> failures;
  final bool kindDetectionFailed;

  @override
  String toString() =>
      '${tr("已导入 {0} 个插件，失败 {1} 个", [imported, failures.length])}\n${failures.join('\n')}';
}

/// The platform only reads documents; parsing and validation stay in Rust.
/// Import sequentially because each import updates the shared plugin registry.
Future<void> importLocalPlugins({
  required Future<void> Function(String name, String source) importPlugin,
  MethodChannel channel = const MethodChannel('cc.baka.music/documents'),
}) async {
  final result = await channel.invokeListMethod<dynamic>('pickPlugin');
  if (result == null) return;
  var imported = 0;
  var kindDetectionFailed = false;
  final failures = <String>[];
  for (final entry in result) {
    final file = Map<String, dynamic>.from(entry as Map);
    final name = file['name'] as String;
    try {
      if (file['error'] != null) throw StateError(file['error'] as String);
      await importPlugin(name, file['payload'] as String);
      imported++;
    } catch (error) {
      failures.add('$name: $error');
      kindDetectionFailed |= error is PluginKindDetectionException;
    }
  }
  if (failures.isNotEmpty) {
    throw LocalPluginImportException(imported, failures, kindDetectionFailed);
  }
}
