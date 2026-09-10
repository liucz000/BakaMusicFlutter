// Download post-processing: sidecar lyrics plus embedded tags, cover and lyric.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audiotags/audiotags.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../data/model/models.dart';
import '../rust/bridge.dart';

class DownloadPostprocessOptions {
  const DownloadPostprocessOptions({
    this.writeMetadata = true,
    this.writeCover = true,
    this.writeLyrics = true,
    this.writeLyricFile = false,
  });

  final bool writeMetadata;
  final bool writeCover;
  final bool writeLyrics;
  final bool writeLyricFile;

  DownloadPostprocessOptions copyWith({
    bool? writeMetadata,
    bool? writeCover,
    bool? writeLyrics,
    bool? writeLyricFile,
  }) => DownloadPostprocessOptions(
    writeMetadata: writeMetadata ?? this.writeMetadata,
    writeCover: writeCover ?? this.writeCover,
    writeLyrics: writeLyrics ?? this.writeLyrics,
    writeLyricFile: writeLyricFile ?? this.writeLyricFile,
  );
}

class DownloadPostprocessResult {
  const DownloadPostprocessResult({
    this.lyricFilePath,
    this.warnings = const [],
  });

  final String? lyricFilePath;
  final List<String> warnings;
}

class DownloadCover {
  const DownloadCover(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;
}

String combineDownloadedLyrics(LyricText text) {
  final prepared = text.downloadLrc;
  if (prepared != null) return prepared;
  if (text.rawLrc.trim().isEmpty &&
      (text.translation?.trim().isEmpty ?? true) &&
      (text.romanization?.trim().isEmpty ?? true) &&
      (text.parsedLines?.isEmpty ?? true)) {
    return '';
  }
  // Never persist a plugin payload (ciphertext, QRC, YRC or TTML) as an LRC.
  throw StateError('缺少 Rust 增强 LRC 导出结果，请更新原生库后重试');
}

Future<DownloadCover?> fetchDownloadCover(
  String? url, {
  Map<String, String> headers = const {},
  int maxBytes = 10 * 1024 * 1024,
  HttpClient? clientOverride,
}) async {
  if (url == null || url.trim().isEmpty) return null;
  final client = clientOverride ?? HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  try {
    final uri = Uri.parse(url);
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'image/*');
    // A number of artwork CDNs reject Dart's default user agent even though
    // the image is public. Use a browser-like default while still allowing a
    // media source/plugin to override it below.
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36',
    );
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('cover HTTP ${response.statusCode}', uri: uri);
    }
    final declaredLength = response.contentLength;
    if (declaredLength > maxBytes) {
      throw StateError('封面超过 ${maxBytes ~/ (1024 * 1024)}MB');
    }
    final builder = BytesBuilder(copy: false);
    var length = 0;
    await for (final chunk in response) {
      length += chunk.length;
      if (length > maxBytes) {
        throw StateError('封面超过 ${maxBytes ~/ (1024 * 1024)}MB');
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    final detected = _detectImageMime(bytes);
    if (detected == null) throw StateError('封面内容不是受支持的图片');
    final declared = response.headers.contentType?.mimeType.toLowerCase();
    if (declared != null && !declared.startsWith('image/')) {
      throw StateError('封面 MIME 类型异常：$declared');
    }
    return DownloadCover(bytes, detected);
  } finally {
    if (clientOverride == null) client.close(force: true);
  }
}

String? _detectImageMime(Uint8List bytes) {
  bool starts(List<int> signature) {
    if (bytes.length < signature.length) return false;
    for (var i = 0; i < signature.length; i++) {
      if (bytes[i] != signature[i]) return false;
    }
    return true;
  }

  if (starts(const [0xff, 0xd8, 0xff])) return 'image/jpeg';
  if (starts(const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) {
    return 'image/png';
  }
  if (starts(const [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (bytes.length >= 12 &&
      String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    return 'image/webp';
  }
  return null;
}

Future<DownloadPostprocessResult> postprocessDownloadedTrack({
  required String filePath,
  required Track track,
  required RustBridge bridge,
  required DownloadPostprocessOptions options,
  Map<String, String> requestHeaders = const {},
}) async {
  final warnings = <String>[];
  var lyrics = '';
  DownloadCover? cover;

  final futures = <Future<void>>[];
  if ((options.writeMetadata && options.writeLyrics) ||
      options.writeLyricFile) {
    futures.add(() async {
      try {
        lyrics = combineDownloadedLyrics(
          await bridge.getLyric(track).timeout(const Duration(seconds: 20)),
        );
      } catch (error) {
        warnings.add('歌词获取失败：$error');
      }
    }());
  }
  if (options.writeMetadata && options.writeCover) {
    futures.add(() async {
      try {
        cover = await fetchDownloadCover(
          track.artwork,
          headers: requestHeaders,
        );
      } catch (error) {
        warnings.add('封面获取失败：$error');
      }
    }());
  }
  await Future.wait(futures);

  String? lyricFilePath;
  if (options.writeLyricFile && lyrics.trim().isNotEmpty) {
    try {
      final destination = '${p.withoutExtension(filePath)}.lrc';
      await File(destination).writeAsString(lyrics, flush: true);
      lyricFilePath = destination;
    } catch (error) {
      warnings.add('歌词文件写入失败：$error');
    }
  }

  if (options.writeMetadata) {
    try {
      await _writeEmbeddedMetadata(
        filePath: filePath,
        track: track,
        lyrics: options.writeLyrics ? lyrics : '',
        cover: cover,
      );
    } catch (error) {
      warnings.add('音乐标签写入失败：$error');
    }
  }

  return DownloadPostprocessResult(
    lyricFilePath: lyricFilePath,
    warnings: List.unmodifiable(warnings),
  );
}

Future<void> _writeEmbeddedMetadata({
  required String filePath,
  required Track track,
  required String lyrics,
  required DownloadCover? cover,
}) async {
  Picture? picture;
  if (cover != null) {
    var bytes = cover.bytes;
    var mime = switch (cover.mimeType) {
      'image/jpeg' => MimeType.jpeg,
      'image/png' => MimeType.png,
      'image/gif' => MimeType.gif,
      _ => null,
    };
    if (mime == null) {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) throw StateError('封面转码失败');
      bytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 90));
      mime = MimeType.jpeg;
    }
    picture = Picture(
      pictureType: PictureType.coverFront,
      mimeType: mime,
      bytes: bytes,
    );
  }
  await AudioTags.write(
    filePath,
    Tag(
      title: track.title,
      trackArtist: track.artists.join(' / '),
      album: track.album,
      albumArtist: track.artists.isEmpty ? null : track.artists.first,
      lyrics: lyrics.trim().isEmpty ? null : lyrics,
      pictures: [?picture],
    ),
  );
}
