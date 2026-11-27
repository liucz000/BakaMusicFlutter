// Version 5 writes canonical entity identity. Rust owns legacy V1-V4 readers,
// validation and projection. App flows use workers; synchronous codec entry
// points remain available for direct consumers and small fixtures.
import 'dart:convert';
import 'dart:ffi';

import 'package:flutter/foundation.dart';

import 'package:ffi/ffi.dart';

import '../../rust/native_library.dart';

const backupSchema = 'bakamusic.music-sheet-backup';
const backupVersion = 5;
const maxBackupBytes = 128 * 1024 * 1024;
const maxBackupSheets = 2000;
const maxBackupTracks = 200000;
const maxBackupPlugins = 1000;

class BackupPlugin {
  BackupPlugin({required this.srcUrl, required this.version});
  final String srcUrl;
  final String version;

  Map<String, dynamic> toJson() => {'srcUrl': srcUrl, 'version': version};
}

class ParsedBackup {
  ParsedBackup({required this.musicSheets, required this.plugins});
  final List<Map<String, dynamic>> musicSheets;
  final List<BackupPlugin> plugins;
}

class BackupFormatException implements Exception {
  BackupFormatException(this.message);
  final String message;

  @override
  String toString() => 'BackupFormatException: $message';
}

class _BackupCodec {
  static final _codec = bakaNativeLibrary
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('baka_backup_codec');
  static final _free = bakaNativeLibrary
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('baka_string_free');
  static final _error = bakaNativeLibrary
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'baka_last_error',
      );

  static String invoke(Map<String, dynamic> request) {
    final input = jsonEncode(request).toNativeUtf8();
    Pointer<Utf8> output = nullptr;
    try {
      output = _codec(input);
      if (output == nullptr) {
        final error = _error();
        if (error == nullptr) throw BackupFormatException('Invalid backup');
        try {
          throw BackupFormatException(error.toDartString());
        } finally {
          _free(error);
        }
      }
      return output.toDartString();
    } finally {
      malloc.free(input);
      if (output != nullptr) _free(output);
    }
  }
}

String createBackupPayload(
  List<Map<String, dynamic>> musicSheets, {
  List<BackupPlugin> plugins = const [],
  int? createdAt,
}) => _BackupCodec.invoke({
  'op': 'create',
  'musicSheets': musicSheets,
  'plugins': plugins.map((plugin) => plugin.toJson()).toList(),
  if (createdAt != null) 'createdAt': createdAt,
});

Future<String> createBackupPayloadAsync(
  List<Map<String, dynamic>> musicSheets, {
  List<BackupPlugin> plugins = const [],
  int? createdAt,
}) => compute(_createBackupPayloadInWorker, {
  'musicSheets': musicSheets,
  'plugins': plugins
      .map((plugin) => {'srcUrl': plugin.srcUrl, 'version': plugin.version})
      .toList(),
  'createdAt': createdAt,
});

String _createBackupPayloadInWorker(Map<String, dynamic> request) =>
    createBackupPayload(
      (request['musicSheets'] as List).cast<Map<String, dynamic>>(),
      plugins: [
        for (final plugin in (request['plugins'] as List).cast<Map>())
          BackupPlugin(
            srcUrl: plugin['srcUrl'] as String,
            version: plugin['version'] as String,
          ),
      ],
      createdAt: request['createdAt'] as int?,
    );

ParsedBackup parseBackupPayload(Object source) {
  final result = jsonDecode(
    _BackupCodec.invoke({'op': 'parse', 'payload': source}),
  ) as Map;
  return ParsedBackup(
    musicSheets: (result['musicSheets'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList(),
    plugins: [
      for (final plugin in result['plugins'] as List)
        BackupPlugin(
          srcUrl: plugin['srcUrl'] as String,
          version: plugin['version'] as String,
        ),
    ],
  );
}

Future<ParsedBackup> parseBackupPayloadAsync(Object source) =>
    compute(_parseBackupPayloadInWorker, source);

ParsedBackup _parseBackupPayloadInWorker(Object source) =>
    parseBackupPayload(source);

String createBackupFileName([int? createdAtMs]) {
  final created =
      DateTime.fromMillisecondsSinceEpoch(
            createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
          )
          .toUtc()
          .toIso8601String()
          .replaceFirst(RegExp(r'\.\d{3}Z$'), 'Z')
          .replaceAll(':', '-');
  return 'BakaMusicBackup-$created.json';
}
