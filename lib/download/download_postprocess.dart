// Download post-processing: sidecar lyrics plus embedded tags, cover and lyric.

import 'package:baka_music/l10n/strings.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../data/model/models.dart';
import '../rust/bridge.dart';
import '../rust/download_tags.dart';
import 'download_cancellation.dart';
import 'audio_download.dart';
import 'download_http.dart';
import 'embedded_lyric_options.dart';

class DownloadPostprocessOptions {
  const DownloadPostprocessOptions({
    this.writeMetadata = true,
    this.writeCover = true,
    this.writeLyrics = true,
    this.writeLyricFile = false,
    this.embeddedLyrics,
    this.conversion = DownloadConversion.original,
    this.mp3Bitrate = DownloadMp3Bitrate.v0,
  });

  final bool writeMetadata;
  final bool writeCover;
  final bool writeLyrics;
  final bool writeLyricFile;

  /// Null retains the existing native export contract for upgraded settings/jobs.
  final EmbeddedLyricOptions? embeddedLyrics;
  final DownloadConversion conversion;
  final DownloadMp3Bitrate mp3Bitrate;

  DownloadPostprocessOptions copyWith({
    bool? writeMetadata,
    bool? writeCover,
    bool? writeLyrics,
    bool? writeLyricFile,
    EmbeddedLyricOptions? embeddedLyrics,
    DownloadConversion? conversion,
    DownloadMp3Bitrate? mp3Bitrate,
  }) => DownloadPostprocessOptions(
    writeMetadata: writeMetadata ?? this.writeMetadata,
    writeCover: writeCover ?? this.writeCover,
    writeLyrics: writeLyrics ?? this.writeLyrics,
    writeLyricFile: writeLyricFile ?? this.writeLyricFile,
    embeddedLyrics: embeddedLyrics ?? this.embeddedLyrics,
    conversion: conversion ?? this.conversion,
    mp3Bitrate: mp3Bitrate ?? this.mp3Bitrate,
  );
}

enum DownloadConversion { original, auto }

enum DownloadMp3Bitrate {
  cbr192('192k'),
  cbr256('256k'),
  cbr320('320k'),
  v0('v0');

  const DownloadMp3Bitrate(this.value);
  final String value;

  static DownloadMp3Bitrate restore(Object? value) => values.firstWhere(
    (rate) => rate.value == value || rate.value == '${value}k',
    orElse: () => v0,
  );
}

class DownloadPostprocessResult {
  const DownloadPostprocessResult({
    this.filePath,
    this.lyricFilePath,
    this.warnings = const [],
  });

  final String? lyricFilePath;
  final String? filePath;
  final List<String> warnings;
}

class DownloadCover {
  const DownloadCover(this.bytes, this.mimeType);
  final Uint8List bytes;
  final String mimeType;

  String get fileExtension => switch (mimeType) {
    'image/jpeg' => 'jpg',
    'image/png' => 'png',
    'image/gif' => 'gif',
    'image/webp' => 'webp',
    _ => throw StateError(tr("封面内容不是受支持的图片")),
  };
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
  throw StateError(tr("缺少 Rust 增强 LRC 导出结果，请更新原生库后重试"));
}

Future<DownloadCover?> fetchDownloadCover(
  String? url, {
  Map<String, String> headers = const {},
  int maxBytes = 10 * 1024 * 1024,
  HttpClient? clientOverride,
  Future<void> Function()? checkAdmission,
  DownloadCancellationToken? cancellation,
}) async {
  await checkAdmission?.call();
  cancellation?.throwIfCancelled();
  if (url == null || url.trim().isEmpty) return null;
  final client = clientOverride ?? HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  final releaseAbort = cancellation?.registerAbort(
    () => client.close(force: true),
  );
  try {
    final uri = Uri.parse(url);
    final response = await sendDownloadRequest(
      client: client,
      uri: uri,
      headers: {
        HttpHeaders.acceptHeader: 'image/*',
        HttpHeaders.userAgentHeader:
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/128.0 Mobile Safari/537.36',
        ...headers,
      },
      checkAdmission: checkAdmission,
      cancellation: cancellation,
      timeout: const Duration(seconds: 20),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('cover HTTP ${response.statusCode}', uri: uri);
    }
    final declaredLength = response.contentLength;
    if (declaredLength > maxBytes) {
      throw StateError(tr("封面超过 {0}MB", [maxBytes ~/ (1024 * 1024)]));
    }
    final builder = BytesBuilder(copy: false);
    var length = 0;
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      await checkAdmission?.call();
      cancellation?.throwIfCancelled();
      length += chunk.length;
      if (length > maxBytes) {
        throw StateError(tr("封面超过 {0}MB", [maxBytes ~/ (1024 * 1024)]));
      }
      builder.add(chunk);
    }
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    final bytes = builder.takeBytes();
    final detected = _detectImageMime(bytes);
    if (detected == null) throw StateError(tr("封面内容不是受支持的图片"));
    final declared = response.headers.contentType?.mimeType.toLowerCase();
    if (declared != null && !declared.startsWith('image/')) {
      throw StateError(tr("封面 MIME 类型异常：{0}", [declared]));
    }
    return DownloadCover(bytes, detected);
  } finally {
    releaseAbort?.call();
    if (clientOverride == null) client.close(force: true);
  }
}

Future<DownloadCover?> _fetchTaskCover(
  RustBridge bridge,
  String taskLease,
  String? url,
  Map<String, String> headers,
) async {
  if (url == null || url.trim().isEmpty) return null;
  final result = await bridge.callEntry('', '__downloadPostprocess', [
    {
      'version': 1,
      'taskLease': taskLease,
      'operation': 'cover',
      'payload': {'url': url, 'headers': headers, 'maxBytes': 10 * 1024 * 1024},
    },
  ]) as Map;
  return DownloadCover(
    base64Decode(result['bytes'] as String),
    result['mimeType'] as String,
  );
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
  String? taskLease,
  Map<String, String> requestHeaders = const {},
  Future<void> Function()? checkAdmission,
  DownloadCancellationToken? cancellation,
  FutureOr<void> Function(String path)? onConverted,
}) async {
  await checkAdmission?.call();
  cancellation?.throwIfCancelled();
  final warnings = <String>[];
  if (options.conversion != DownloadConversion.original) {
    try {
      filePath = await transcodeDownloadedFile(
        bridge: bridge,
        taskLease: taskLease,
        path: filePath,
        mode: options.conversion.name,
        bitrate: options.mp3Bitrate.value,
        cancellation: cancellation ?? DownloadCancellationToken(),
        onFinalized: onConverted ?? (_) {},
      );
    } catch (_) {
      // Conversion is optional: a codec/staging failure keeps the completed
      // download. Cancellation and revoked admission still stop the task.
      await checkAdmission?.call();
      cancellation?.throwIfCancelled();
      warnings.add(tr('格式转换未完成，已保留原文件'));
    }
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
  }
  var lyrics = '';
  var embeddedLyrics = '';
  DownloadCover? cover;

  final futures = <Future<void>>[];
  if ((options.writeMetadata && options.writeLyrics) ||
      options.writeLyricFile) {
    futures.add(() async {
      try {
        await checkAdmission?.call();
        cancellation?.throwIfCancelled();
        final text =
            await (taskLease == null
                    ? bridge.getLyric(track)
                    : bridge.getDownloadLyric(track, taskLease: taskLease))
                .timeout(const Duration(seconds: 20));
        lyrics = combineDownloadedLyrics(text);
        if (options.writeMetadata && options.writeLyrics) {
          embeddedLyrics = options.embeddedLyrics == null
              ? lyrics
              : await bridge.exportEmbeddedLyrics(
                  text,
                  options.embeddedLyrics!.toJson(),
                );
          if (options.embeddedLyrics != null && embeddedLyrics.trim().isEmpty) {
            warnings.add(tr('未写入歌词：没有所选类型的歌词'));
          }
        }
      } catch (error) {
        warnings.add(tr("歌词获取失败：{0}", [error]));
      }
    }());
  }
  if (options.writeMetadata && options.writeCover) {
    futures.add(() async {
      try {
        cover = taskLease == null
            ? await fetchDownloadCover(
                track.artwork,
                headers: requestHeaders,
                checkAdmission: checkAdmission,
                cancellation: cancellation,
              )
            : await _fetchTaskCover(
                bridge,
                taskLease,
                track.artwork,
                requestHeaders,
              );
      } catch (error) {
        warnings.add(tr("封面获取失败：{0}", [error]));
      }
    }());
  }
  await Future.wait(futures);
  await checkAdmission?.call();
  cancellation?.throwIfCancelled();

  String? lyricFilePath;
  if (options.writeLyricFile && lyrics.trim().isNotEmpty) {
    try {
      final destination = '${p.withoutExtension(filePath)}.lrc';
      if (taskLease == null) {
        await File(destination).writeAsString(lyrics, flush: true);
        lyricFilePath = destination;
      } else {
        final result = await bridge.callEntry('', '__downloadPostprocess', [
          {
            'version': 1,
            'taskLease': taskLease,
            'operation': 'sidecar',
            'payload': {'path': filePath, 'lyrics': lyrics},
          },
        ]) as Map;
        lyricFilePath = result['path'] as String;
      }
    } catch (error) {
      warnings.add(tr("歌词文件写入失败：{0}", [error]));
    }
  }

  if (options.writeMetadata) {
    await checkAdmission?.call();
    cancellation?.throwIfCancelled();
    try {
      await _writeEmbeddedMetadata(
        filePath: filePath,
        track: track,
        bridge: bridge,
        taskLease: taskLease,
        lyrics: options.writeLyrics ? embeddedLyrics : '',
        cover: cover,
      );
    } catch (error) {
      warnings.add(tr("音乐标签写入失败：{0}", [error]));
    }
  }

  return DownloadPostprocessResult(
    filePath: filePath,
    lyricFilePath: lyricFilePath,
    warnings: List.unmodifiable(warnings),
  );
}

Future<void> _writeEmbeddedMetadata({
  required String filePath,
  required Track track,
  required RustBridge bridge,
  required String? taskLease,
  required String lyrics,
  required DownloadCover? cover,
}) async {
  if (taskLease != null) {
    await bridge.callEntry('', '__downloadPostprocess', [
      {
        'version': 1,
        'taskLease': taskLease,
        'operation': 'tags',
        'payload': {
          'path': filePath,
          'title': track.title,
          'artist': track.artists.join(' / '),
          'album': track.album,
          'album_artist': track.artists.isEmpty ? null : track.artists.first,
          'lyrics': lyrics.trim().isEmpty ? null : lyrics,
          'cover_base64': cover == null ? null : base64Encode(cover.bytes),
        },
      },
    ]);
    return;
  }
  Uint8List? bytes = cover?.bytes;
  if (cover != null &&
      cover.mimeType != 'image/jpeg' &&
      cover.mimeType != 'image/png' &&
      cover.mimeType != 'image/gif') {
    final decoded = img.decodeImage(cover.bytes);
    if (decoded == null) throw StateError(tr("封面转码失败"));
    bytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 90));
  }
  await writeDownloadTags(
    path: filePath,
    title: track.title,
    artist: track.artists.join(' / '),
    album: track.album,
    albumArtist: track.artists.isEmpty ? null : track.artists.first,
    lyrics: lyrics.trim().isEmpty ? null : lyrics,
    cover: bytes,
  );
}
