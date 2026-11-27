import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/strings.dart';
import '../rust/native_library.dart';
import 'download_directory.dart';

class IosDownloadStorageException implements Exception {
  const IosDownloadStorageException(this.code);
  final String code;

  @override
  String toString() => switch (code) {
    'download_directory_scope' => tr(
      '下载目录须位于应用的 Application Support 或 Documents 内',
    ),
    'download_path_unavailable' => tr('旧下载路径未识别，原文件已保留；请重新下载'),
    'download_storage_write' => tr('下载记录保存失败，请检查可用空间后重试'),
    _ => tr('下载记录读取失败，原始数据已保留'),
  };
}

/// The native layer owns path/reference policy. Dart supplies OS roots and
/// serializes preference commits. Legacy keys remain an untouched recovery copy.
class IosDownloadStorage {
  IosDownloadStorage._(
    this._support,
    this._documents,
    Map<String, dynamic> restored,
    this._writePreference,
    this._prepareDirectory,
  ) : _snapshot = restored['snapshot'] as String,
      _directory = restored['directory'] as String,
      _directoryReset = restored['directoryReset'] as bool,
      restoredTasks = [
        for (final task in restored['tasks'] as List)
          Map<String, dynamic>.from(task as Map),
      ];

  static const preferenceKey = 'download.storage.ios.v1';
  final String _support;
  final String _documents;
  final Future<bool> Function(String) _writePreference;
  final Future<String> Function(String) _prepareDirectory;
  final List<Map<String, dynamic>> restoredTasks;
  String _snapshot;
  String _directory;
  bool _directoryReset;
  Future<void> _pending = Future.value();

  String get directory => _directory;
  String get coordinatorDirectory => _support;
  bool get directoryReset => _directoryReset;

  /// Read/resolve only. The service parses all tasks before committing the
  /// migrated snapshot, so malformed records do not erase the previous index.
  static Future<IosDownloadStorage> load({
    Future<Directory> Function()? supportDirectory,
    Future<Directory> Function()? documentsDirectory,
    Future<bool> Function(String)? writePreference,
    Future<String> Function(String)? prepareDirectory,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final support =
        await (supportDirectory ?? getApplicationSupportDirectory)();
    final documents =
        await (documentsDirectory ?? getApplicationDocumentsDirectory)();
    final restored = await _invokeIosDownloadPaths({
      'operation': 'restore',
      'support': support.path,
      'documents': documents.path,
      'snapshot': prefs.getString(preferenceKey),
      'legacy_directory': prefs.getString('download.directory'),
      'legacy_tasks': prefs.getString('download.tasks.v1'),
    });
    return IosDownloadStorage._(
      support.path,
      documents.path,
      restored,
      writePreference ?? _write,
      prepareDirectory ?? DownloadDirectory.prepare,
    );
  }

  static Future<bool> _write(String snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final saved = await prefs.setString(preferenceKey, snapshot);
      if (!saved) await prefs.reload();
      return saved;
    } catch (_) {
      // SharedPreferences updates its cache optimistically. Re-read the backend
      // after a failed write, rather than treating that cache as a saved index.
      try {
        await prefs.reload();
      } catch (_) {}
      rethrow;
    }
  }

  Future<T> _serialized<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}).catchError((Object _) {});
    return result;
  }

  Future<Map<String, dynamic>> _run(Map<String, Object?> command) =>
      _invokeIosDownloadPaths({
        ...command,
        'support': _support,
        'documents': _documents,
        'snapshot': _snapshot,
      });

  Future<void> _commit(Map<String, dynamic> result) async {
    final snapshot = result['snapshot'] as String;
    if (!await _writePreference(snapshot)) {
      throw const IosDownloadStorageException('download_storage_write');
    }
    _snapshot = snapshot;
    _directory = result['directory'] as String;
    _directoryReset = result['directoryReset'] as bool;
  }

  Future<void> saveTasks(List<Map<String, dynamic>> tasks) =>
      _serialized(() async {
        // Take the directory from the last committed native snapshot, never a
        // stale UI directory captured before a concurrent settings save.
        await _commit(await _run({'operation': 'write_tasks', 'tasks': tasks}));
      });

  Future<String> setDirectory(String path) => _serialized(() async {
    final result = await _run({
      'operation': 'set_directory',
      'path': path.trim(),
    });
    final directory = result['directory'] as String;
    await _prepareDirectory(directory);
    await _commit(result);
    return directory;
  });

  Future<void> flush() => _pending;
}

Future<Map<String, dynamic>> _invokeIosDownloadPaths(
  Map<String, Object?> command,
) => Isolate.run(() {
  final library = bakaNativeLibrary;
  final invoke = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_ios_download_paths');
  final free = library
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  final lastError = library
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );
  final input = jsonEncode(command).toNativeUtf8();
  try {
    final output = invoke(input);
    if (output == nullptr) {
      final error = lastError();
      try {
        throw IosDownloadStorageException(
          error == nullptr ? 'download_storage_invalid' : error.toDartString(),
        );
      } finally {
        if (error != nullptr) free(error);
      }
    }
    try {
      return jsonDecode(output.toDartString()) as Map<String, dynamic>;
    } finally {
      free(output);
    }
  } finally {
    malloc.free(input);
  }
});
