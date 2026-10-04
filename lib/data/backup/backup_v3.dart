// 备份格式 v4：保留来源/归属；兼容桌面 v4、旧 v3/v2 和 MusicFree v1。
//
// 信封：{schema, version:4, createdAt, data:{musicSheets, plugins}}
// 核心不变量：曲目 id 保留 JSON 标量类型（网易云 number / QQ string）——
// 这正是备份 v3 存在的原因（PLAN §M5），也是 Dart 侧用 dynamic 承载 id 的原因。
// 兼容：v2（字符串化数字 id 恢复为 number）、MusicFree v1（根级 musicSheets、
// 平台缺省补「本地」）。

import 'dart:convert';

const backupSchema = 'bakamusic.music-sheet-backup';
const backupVersion = 4;
const _stringifiedTrackIdVersion = 2;
const maxBackupBytes = 128 * 1024 * 1024;
const maxBackupSheets = 2000;
const maxBackupTracks = 200000;
const maxBackupPlugins = 1000;
const _musicfreeV1LocalSheetPlatform = '本地';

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

bool _isRecord(Object? value) => value != null && value is Map<String, dynamic>;

int _utf8Size(String s) => utf8.encode(s).length;

void _assertBoundedString(
  Object? value,
  String name, {
  int maxLength = 8192,
  bool allowEmpty = false,
}) {
  if (value is! String ||
      (!allowEmpty && value.isEmpty) ||
      value.length > maxLength) {
    throw BackupFormatException('Invalid $name');
  }
}

String? _coerceIdentityString(Object? value, [int maxLength = 512]) {
  String? text;
  if (value is String) {
    text = value;
  } else if (value is num && value.isFinite) {
    text = value.toString();
  }
  if (text == null || text.isEmpty || text.length > maxLength) return null;
  return text;
}

String _requireIdentityString(
  Object? value,
  String name, [
  int maxLength = 512,
]) {
  final text = _coerceIdentityString(value, maxLength);
  if (text == null) throw BackupFormatException('Invalid $name');
  return text;
}

String _normalizeOptionalTitle(Object? value, String name) {
  if (value == null) return '';
  _assertBoundedString(value, name, maxLength: 8192, allowEmpty: true);
  return value as String;
}

/// 保留插件提供的 JSON 标量类型。
/// [restoreStringifiedNumber]（v2 备份）：纯数字字符串恢复为 number。
Object? _normalizeMusicItemId(Object? value, bool restoreStringifiedNumber) {
  if (value is num) {
    return value.isFinite ? value : null;
  }
  final text = _coerceIdentityString(value);
  if (text == null || !restoreStringifiedNumber) return text;
  final numeric = num.tryParse(text);
  if (numeric is int && numeric.toString() == text) return numeric;
  return text;
}

Map<String, dynamic>? _normalizeMusicItem(
  Object? musicItem,
  bool restoreStringifiedNumber,
) {
  if (musicItem is! Map<String, dynamic>) return null;
  final id = _normalizeMusicItemId(musicItem['id'], restoreStringifiedNumber);
  final platform = _coerceIdentityString(musicItem['platform']);
  if (id == null || platform == null) return null;
  if (identical(id, musicItem['id']) && platform == musicItem['platform']) {
    return musicItem;
  }
  return {...musicItem, 'id': id, 'platform': platform};
}

List<Map<String, dynamic>> _validateMusicSheetList(
  Object? value, {
  bool restoreStringifiedTrackIds = false,
  String? missingSheetPlatform,
}) {
  if (value is! List || value.length > maxBackupSheets) {
    throw BackupFormatException('Invalid backup music sheet list');
  }

  var totalTracks = 0;
  final result = <Map<String, dynamic>>[];
  for (var index = 0; index < value.length; index++) {
    final sheet = value[index];
    if (sheet is! Map<String, dynamic>) {
      throw BackupFormatException('Invalid music sheet at index $index');
    }
    final id = _requireIdentityString(sheet['id'], 'musicSheets[$index].id');
    final platform = _requireIdentityString(
      sheet['platform'] ?? missingSheetPlatform,
      'musicSheets[$index].platform',
    );
    final title = _normalizeOptionalTitle(
      sheet['title'],
      'musicSheets[$index].title',
    );
    final rawMusicList = sheet['musicList'] ?? [];
    if (rawMusicList is! List) {
      throw BackupFormatException('Invalid music list at sheet $index');
    }
    final musicList = rawMusicList
        .map((item) => _normalizeMusicItem(item, restoreStringifiedTrackIds))
        .whereType<Map<String, dynamic>>()
        .toList();
    totalTracks += musicList.length;
    if (totalTracks > maxBackupTracks) {
      throw BackupFormatException('Backup contains too many tracks');
    }
    result.add(<String, dynamic>{
      ...sheet,
      'id': id,
      'platform': platform,
      'title': title,
      'musicList': musicList,
    });
  }
  return result;
}

List<BackupPlugin> _validatePluginList(Object? value) {
  if (value == null) return const [];
  if (value is! List || value.length > maxBackupPlugins) {
    throw BackupFormatException('Invalid backup plugin list');
  }
  final result = <BackupPlugin>[];
  for (final plugin in value) {
    if (!_isRecord(plugin)) continue;
    final srcUrl = _coerceIdentityString(plugin['srcUrl'], 8192);
    if (srcUrl == null) continue;
    final uri = Uri.tryParse(srcUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      continue;
    }
    final version = plugin['version'] == null
        ? '0.0.0'
        : _coerceIdentityString(plugin['version'], 128);
    if (version == null) continue;
    result.add(BackupPlugin(srcUrl: srcUrl, version: version));
  }
  return result;
}

/// 导出：歌单 + 插件 → v3 JSON 字符串。
String createBackupPayload(
  List<Map<String, dynamic>> musicSheets, {
  List<BackupPlugin> plugins = const [],
  int? createdAt,
}) {
  final envelope = {
    'schema': backupSchema,
    'version': backupVersion,
    'createdAt': createdAt ?? DateTime.now().millisecondsSinceEpoch,
    'data': {
      'musicSheets': _validateMusicSheetList(musicSheets),
      'plugins': _validatePluginList(plugins.map((p) => p.toJson()).toList())
          .map((p) => p.toJson())
          .toList(),
    },
  };
  final serialized = jsonEncode(envelope);
  if (_utf8Size(serialized) > maxBackupBytes) {
    throw BackupFormatException('Backup exceeds the size limit');
  }
  return serialized;
}

/// 导入：v3 / v2 / MusicFree v1 → 歌单 + 插件。
ParsedBackup parseBackupPayload(Object source) {
  final String serialized;
  final Object parsedDirect;
  if (source is String) {
    serialized = source;
    if (_utf8Size(serialized) > maxBackupBytes) {
      throw BackupFormatException('Backup exceeds the size limit');
    }
    parsedDirect = jsonDecode(serialized);
  } else {
    serialized = jsonEncode(source);
    if (_utf8Size(serialized) > maxBackupBytes) {
      throw BackupFormatException('Backup exceeds the size limit');
    }
    parsedDirect = source;
  }
  if (parsedDirect is! Map<String, dynamic>) {
    throw BackupFormatException('Invalid backup payload');
  }
  final parsed = parsedDirect;

  // MusicFree v1 / BakaMusic v1：根级 musicSheets、平台缺省「本地」。
  if (parsed['musicSheets'] is List && parsed['schema'] == null) {
    return ParsedBackup(
      musicSheets: _validateMusicSheetList(
        parsed['musicSheets'],
        missingSheetPlatform: _musicfreeV1LocalSheetPlatform,
      ),
      plugins: _validatePluginList(parsed['plugins']),
    );
  }

  if (parsed['schema'] != backupSchema || !_isRecord(parsed['data'])) {
    throw BackupFormatException('Unsupported backup schema or version');
  }
  final data = parsed['data'];
  if (parsed['version'] == backupVersion || parsed['version'] == 3) {
    return ParsedBackup(
      musicSheets: _validateMusicSheetList(data['musicSheets']),
      plugins: _validatePluginList(data['plugins'] ?? parsed['plugins']),
    );
  }
  if (parsed['version'] == _stringifiedTrackIdVersion) {
    return ParsedBackup(
      musicSheets: _validateMusicSheetList(
        data['musicSheets'],
        restoreStringifiedTrackIds: true,
      ),
      plugins: _validatePluginList(data['plugins'] ?? parsed['plugins']),
    );
  }
  throw BackupFormatException('Unsupported backup schema or version');
}

/// BakaMusic 备份文件名；旧备份的导入兼容性由内容格式决定。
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
