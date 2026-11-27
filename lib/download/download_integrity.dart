// 下载完整性校验 —— 1:1 移植自 Electron 端 `webworkers/download-integrity.ts`
// （PLAN §M6：这套逻辑可直译）。全部纯函数，可单测。

import 'dart:typed_data';

import 'package:path/path.dart' as p;

class DownloadIntegrityError implements Exception {
  DownloadIntegrityError(this.message);
  final String message;

  @override
  String toString() => 'DownloadIntegrityError: $message';
}

class ContentRange {
  const ContentRange({
    required this.start,
    required this.end,
    required this.total,
  });
  final int start;
  final int end;
  final int total;
}

class DownloadResponsePlan {
  const DownloadResponsePlan({
    required this.append,
    required this.startSize,
    this.expectedBodySize,
    this.totalSize,
  });

  /// true = 续传（206 且已有 .part 数据），false = 全新下载。
  final bool append;
  final int startSize;
  final int? expectedBodySize;
  final int? totalSize;
}

int? _parseContentLength(String? value) {
  if (value == null) return null;
  final parsed = int.tryParse(value.trim());
  if (parsed == null || parsed < 0) {
    throw DownloadIntegrityError('Invalid Content-Length header');
  }
  return parsed;
}

ContentRange? parseContentRange(String? value) {
  if (value == null || value.isEmpty) return null;
  final match = RegExp(
    r'^bytes\s+(\d+)-(\d+)/(\d+)$',
    caseSensitive: false,
  ).firstMatch(value.trim());
  if (match == null) return null;
  final start = int.parse(match.group(1)!);
  final end = int.parse(match.group(2)!);
  final total = int.parse(match.group(3)!);
  if (start < 0 || end < start || total <= end) return null;
  return ContentRange(start: start, end: end, total: total);
}

const _allowedApplicationTypes = {
  'application/download',
  'application/force-download',
  'application/mp4',
  'application/octet-stream',
  'application/ogg',
  'application/vnd.ms-asf',
  'application/x-binary',
  'application/x-flac',
};

void validateMediaContentType(String? contentType) {
  if (contentType == null || contentType.isEmpty) return;
  final normalized = contentType.split(';').first.trim().toLowerCase();
  if (normalized.startsWith('audio/') ||
      normalized == 'video/mp4' ||
      normalized == 'video/ogg' ||
      normalized == 'video/mp2t' ||
      normalized == 'video/webm' ||
      _allowedApplicationTypes.contains(normalized)) {
    return;
  }
  throw DownloadIntegrityError(
    'Unexpected media type: ${normalized.isEmpty ? "empty" : normalized}',
  );
}

/// .part 临时文件名：`.原名.<taskId哈希>.part`（taskId 直接入名，哈希由调用
/// 方简化——这里用 taskId 本身的 codeUnit 摘要，足够防碰撞）。
String createDownloadPartPath(String filePath, String taskId) {
  if (RegExp(r'^dl2_[0-9a-f]{32}$').hasMatch(taskId)) {
    final context = filePath.contains('\\') ? p.windows : p.posix;
    return context.join(
      context.dirname(filePath),
      '.${context.basename(filePath)}.$taskId.part',
    );
  }
  var hash = 0;
  for (final code in taskId.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  final taskHash = hash.toRadixString(16).padLeft(16, '0').substring(0, 16);
  final context = filePath.contains('\\') ? p.windows : p.posix;
  final dir = context.dirname(filePath);
  final base = context.basename(filePath);
  return context.join(dir, '.$base.$taskHash.part');
}

/// 依据响应状态与头构造下载计划。
/// [headers] 是小写键名→值的映射（reqwest/HttpClient 已规范化）。
DownloadResponsePlan createDownloadResponsePlan({
  required int status,
  required Map<String, String> headers,
  required int existingSize,
}) {
  if (existingSize < 0) {
    throw DownloadIntegrityError('Invalid partial file length');
  }

  validateMediaContentType(headers['content-type']);
  final contentLength = _parseContentLength(headers['content-length']);

  if (status == 200) {
    return DownloadResponsePlan(
      append: false,
      startSize: 0,
      expectedBodySize: contentLength,
      totalSize: contentLength,
    );
  }

  if (status != 206) {
    throw DownloadIntegrityError(
      'Unexpected download response status: $status',
    );
  }

  final contentRange = parseContentRange(headers['content-range']);
  if (contentRange == null) {
    throw DownloadIntegrityError('Missing or invalid Content-Range header');
  }
  if (contentRange.start != existingSize) {
    throw DownloadIntegrityError(
      'Content-Range starts at ${contentRange.start}, expected $existingSize',
    );
  }

  final rangeSize = contentRange.end - contentRange.start + 1;
  if (contentLength != null && contentLength != rangeSize) {
    throw DownloadIntegrityError(
      'Content-Length $contentLength does not match Content-Range $rangeSize',
    );
  }

  return DownloadResponsePlan(
    append: existingSize > 0,
    startSize: existingSize,
    expectedBodySize: rangeSize,
    totalSize: contentRange.total,
  );
}

bool _startsWith(Uint8List bytes, List<int> signature, [int offset = 0]) {
  if (bytes.length < offset + signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[offset + i] != signature[i]) return false;
  }
  return true;
}

bool _isMpegAudioFrame(Uint8List bytes) =>
    bytes.length >= 2 &&
    bytes[0] == 0xff &&
    (bytes[1] & 0xe0) == 0xe0 &&
    (bytes[1] & 0x18) != 0x08 &&
    (bytes[1] & 0x06) != 0;

bool _isAdtsFrame(Uint8List bytes) =>
    bytes.length >= 2 && bytes[0] == 0xff && (bytes[1] & 0xf6) == 0xf0;

bool _hasIsoBox(Uint8List bytes, String type) {
  final signature = type.codeUnits;
  return _startsWith(bytes, signature, 4);
}

bool _hasFlacSignature(Uint8List bytes) {
  const flac = [0x66, 0x4c, 0x61, 0x43];
  if (_startsWith(bytes, flac)) return true;
  if (!_startsWith(bytes, [0x49, 0x44, 0x33]) || bytes.length < 10) {
    return false;
  }
  final tagSize =
      ((bytes[6] & 0x7f) << 21) |
      ((bytes[7] & 0x7f) << 14) |
      ((bytes[8] & 0x7f) << 7) |
      (bytes[9] & 0x7f);
  return _startsWith(bytes, flac, tagSize + 10);
}

/// 魔数识别容器扩展名。顺序重要：ID3 可以前缀 FLAC，FLAC 先于 MP3 检查。
String? detectMediaExtension(Uint8List bytes) {
  if (bytes.length < 4) return null;

  final hasId3 = _startsWith(bytes, [0x49, 0x44, 0x33]);
  if (_hasFlacSignature(bytes)) return '.flac';
  if (_startsWith(bytes, [0x52, 0x49, 0x46, 0x46]) &&
      _startsWith(bytes, [0x57, 0x41, 0x56, 0x45], 8)) {
    return '.wav';
  }
  if (_startsWith(bytes, [0x4f, 0x67, 0x67, 0x53])) return '.ogg';
  if (_hasIsoBox(bytes, 'ftyp') ||
      _hasIsoBox(bytes, 'styp') ||
      _hasIsoBox(bytes, 'moof')) {
    return '.m4a';
  }
  if (bytes[0] == 0x47 && (bytes.length < 189 || bytes[188] == 0x47)) {
    return '.ts';
  }
  if (_startsWith(bytes, [0x1a, 0x45, 0xdf, 0xa3])) return '.webm';
  if (_startsWith(bytes, [
    0x30,
    0x26,
    0xb2,
    0x75,
    0x8e,
    0x66,
    0xcf,
    0x11,
    0xa6,
    0xd9,
    0x00,
    0xaa,
    0x00,
    0x62,
    0xce,
    0x6c,
  ])) {
    return '.wma';
  }
  if (hasId3 || _isMpegAudioFrame(bytes)) return '.mp3';
  if (_startsWith(bytes, [0x41, 0x44, 0x49, 0x46]) || _isAdtsFrame(bytes)) {
    return '.aac';
  }
  return null;
}

/// 两个扩展名是否同一媒体家族（.m4a ≈ .mp4，.mflac ≈ .flac 等）。
bool mediaExtensionsCompatible(String a, String b) {
  String normalize(String ext) {
    final value = ext.startsWith('.')
        ? ext.toLowerCase()
        : '.${ext.toLowerCase()}';
    if (value == '.mflac') return '.flac';
    if (value == '.mgg') return '.ogg';
    if (value == '.mmp4' ||
        value == '.m4s' ||
        value == '.mp4' ||
        value == '.m4b' ||
        value == '.m4r') {
      return '.m4a';
    }
    if (value == '.opus') return '.ogg';
    return value;
  }

  return normalize(a) == normalize(b);
}

/// 校验字节是已知的媒体容器。扩展名不一致时抛错（下载路径用
/// [resolveDownloadedFilePath] 纠正重命名）。
void validateMediaFileSignature(Uint8List bytes, String filePath) {
  if (bytes.length < 4) {
    throw DownloadIntegrityError('Downloaded media file is empty or truncated');
  }
  final detected = detectMediaExtension(bytes);
  if (detected == null) {
    final ext = _extensionOf(filePath);
    throw DownloadIntegrityError(
      'Media signature does not match ${ext.isEmpty ? "the target file" : ext}',
    );
  }
  final extension = _extensionOf(filePath);
  if (extension.isNotEmpty && !mediaExtensionsCompatible(extension, detected)) {
    throw DownloadIntegrityError('Media signature does not match $extension');
  }
}

/// 依据魔数纠正最终落盘扩展名（CDN URL 扩展名缺失/错误时，
/// 文件依然按真实格式落为 .flac/.m4a 而非历史默认 .mp3）。
({String filePath, String detectedExt}) resolveDownloadedFilePath(
  String requestedPath,
  Uint8List signatureBytes,
) {
  final detectedExt = detectMediaExtension(signatureBytes);
  if (detectedExt == null) {
    throw DownloadIntegrityError(
      'Media signature does not match ${_extensionOf(requestedPath)}',
    );
  }
  final requestedExt = _extensionOf(requestedPath);
  if (!const {
    '.mp3',
    '.flac',
    '.mflac',
    '.ogg',
    '.mgg',
    '.opus',
    '.aac',
    '.wav',
    '.m4a',
    '.mmp4',
    '.m4s',
    '.mp4',
    '.m4b',
    '.m4r',
    '.ts',
    '.webm',
    '.wma',
  }.contains(requestedExt)) {
    // Dots in template titles (e.g. "feat. ChiliChill") are not extensions.
    // 无扩展名路径：追加检测出的扩展名（TS 原版保持原样，但无扩展名的
    // 文件在 Android 上不可用——这里刻意更进一步）。
    return (filePath: '$requestedPath$detectedExt', detectedExt: detectedExt);
  }
  if (mediaExtensionsCompatible(requestedExt, detectedExt)) {
    return (filePath: requestedPath, detectedExt: requestedExt);
  }
  final corrected = '${p.withoutExtension(requestedPath)}$detectedExt';
  return (filePath: corrected, detectedExt: detectedExt);
}

void validateCompletedDownload({
  required DownloadResponsePlan plan,
  required int receivedBytes,
  required int fileSize,
}) {
  if (receivedBytes < 0) {
    throw DownloadIntegrityError('Invalid received byte count');
  }
  if (plan.expectedBodySize != null && receivedBytes != plan.expectedBodySize) {
    throw DownloadIntegrityError(
      'Received $receivedBytes bytes, expected ${plan.expectedBodySize}',
    );
  }
  final countedSize = plan.startSize + receivedBytes;
  if (fileSize != countedSize) {
    throw DownloadIntegrityError(
      'Partial file length $fileSize does not match received length $countedSize',
    );
  }
  if (plan.totalSize != null && fileSize != plan.totalSize) {
    throw DownloadIntegrityError(
      'Final file length $fileSize does not match expected length ${plan.totalSize}',
    );
  }
}

String _extensionOf(String path) {
  return p.extension(path).toLowerCase();
}
