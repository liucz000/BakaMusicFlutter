// 备份文件的系统文档选择器。
//
// Android 主平台使用 Storage Access Framework，由系统 UI 选择导入/导出位置；
// 这样既不申请整盘存储权限，也能直接读取 MusicFree 放在下载目录的备份。
// 其他桌面平台暂存应用文档目录，保持调试链路可用。

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Save results describe the destination for user feedback. On Android they
/// contain a local path or provider display name, never a reusable content URI.
class BackupFileService {
  BackupFileService._();

  static const _channel = MethodChannel('cc.baka.music/documents');

  /// Saves original binary data; cancellation returns null, as with [save].
  static Future<String?> saveBytes(
    String fileName,
    Uint8List bytes, {
    required String mimeType,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      return _channel.invokeMethod<String>('saveBytes', {
        'fileName': fileName,
        'bytes': bytes,
        'mimeType': mimeType,
      });
    }
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// 返回保存位置；用户关闭系统选择器时返回 null。
  static Future<String?> save(
    String fileName,
    String payload, {
    String mimeType = 'application/json',
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      return _channel.invokeMethod<String>('saveBackup', {
        'fileName': fileName,
        'payload': payload,
        'mimeType': mimeType,
      });
    }
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$fileName');
    await file.writeAsString(payload, flush: true);
    return file.path;
  }

  /// Exports an existing sandbox file without loading its bytes into Dart.
  /// iOS uses the Files picker; other platforms retain a local copy fallback.
  static Future<String?> saveFile(
    String path, {
    String? fileName,
    String mimeType = 'application/octet-stream',
  }) async {
    final name = fileName ?? path.split(Platform.pathSeparator).last;
    if (Platform.isIOS || Platform.isAndroid) {
      return _channel.invokeMethod<String>('saveFile', {
        'path': path,
        'fileName': name,
        'mimeType': mimeType,
      });
    }
    final directory = await getApplicationDocumentsDirectory();
    final destination = File('${directory.path}${Platform.pathSeparator}$name');
    if (File(path).absolute.path == destination.absolute.path) return path;
    await File(path).copy(destination.path);
    return destination.path;
  }

  /// 返回 (显示名称, JSON 内容)；用户关闭系统选择器时返回 null。
  static Future<({String name, String payload})?> pick() async {
    if (Platform.isAndroid || Platform.isIOS) {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'pickBackup',
      );
      if (result == null) return null;
      return (
        name: result['name']?.toString() ?? 'backup.json',
        payload: result['payload']?.toString() ?? '',
      );
    }

    final directory = await getApplicationDocumentsDirectory();
    final files = await directory
        .list()
        .where(
          (entity) =>
              entity is File &&
              entity.path.toLowerCase().endsWith('.json') &&
              (entity.uri.pathSegments.last.startsWith('BakaMusicBackup-') ||
                  entity.uri.pathSegments.last.startsWith('MusicFreeBackup-')),
        )
        .cast<File>()
        .toList();
    files.sort(
      (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
    );
    if (files.isEmpty) return null;
    return (
      name: files.first.uri.pathSegments.last,
      payload: await files.first.readAsString(),
    );
  }
}
