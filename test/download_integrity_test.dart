// 下载完整性校验测试 —— 与 Electron 端 download-integrity.ts 的行为向量对齐。

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/download/download_integrity.dart';

Uint8List bytes(List<int> list) => Uint8List.fromList(list);

void main() {
  group('parseContentRange', () {
    test('valid header', () {
      final range = parseContentRange('bytes 100-199/1000');
      expect(range, isNotNull);
      expect(range!.start, 100);
      expect(range.end, 199);
      expect(range.total, 1000);
    });

    test('invalid headers return null', () {
      expect(parseContentRange(null), isNull);
      expect(parseContentRange(''), isNull);
      expect(parseContentRange('bytes 200-199/1000'), isNull);
      expect(parseContentRange('bytes abc-def/ghi'), isNull);
      expect(parseContentRange('bytes 0-999'), isNull);
    });
  });

  group('validateMediaContentType', () {
    test('audio and allowed application types pass', () {
      validateMediaContentType('audio/mpeg');
      validateMediaContentType('audio/flac');
      validateMediaContentType('video/mp4');
      validateMediaContentType('application/octet-stream');
      validateMediaContentType('application/octet-stream; charset=binary');
      validateMediaContentType(null); // 缺头不拒绝
    });

    test('non-media types throw', () {
      expect(
        () => validateMediaContentType('text/html'),
        throwsA(isA<DownloadIntegrityError>()),
      );
      expect(
        () => validateMediaContentType('application/json'),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });
  });

  group('createDownloadResponsePlan', () {
    test('200 fresh download', () {
      final plan = createDownloadResponsePlan(
        status: 200,
        headers: {'content-type': 'audio/mpeg', 'content-length': '1000'},
        existingSize: 0,
      );
      expect(plan.append, isFalse);
      expect(plan.startSize, 0);
      expect(plan.expectedBodySize, 1000);
      expect(plan.totalSize, 1000);
    });

    test('206 resume with matching range', () {
      final plan = createDownloadResponsePlan(
        status: 206,
        headers: {
          'content-type': 'audio/mpeg',
          'content-length': '800',
          'content-range': 'bytes 200-999/1000',
        },
        existingSize: 200,
      );
      expect(plan.append, isTrue);
      expect(plan.startSize, 200);
      expect(plan.expectedBodySize, 800);
      expect(plan.totalSize, 1000);
    });

    test('206 with mismatched start throws', () {
      expect(
        () => createDownloadResponsePlan(
          status: 206,
          headers: {'content-range': 'bytes 500-999/1000'},
          existingSize: 200,
        ),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });

    test('206 without content-range throws', () {
      expect(
        () => createDownloadResponsePlan(
          status: 206,
          headers: {},
          existingSize: 0,
        ),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });

    test('403/500 status throws', () {
      expect(
        () => createDownloadResponsePlan(
          status: 403,
          headers: {'content-type': 'audio/mpeg'},
          existingSize: 0,
        ),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });

    test('non-media content-type throws even on 200', () {
      expect(
        () => createDownloadResponsePlan(
          status: 200,
          headers: {'content-type': 'text/html', 'content-length': '10'},
          existingSize: 0,
        ),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });
  });

  group('detectMediaExtension', () {
    test('mp3 via ID3', () {
      expect(
        detectMediaExtension(bytes([0x49, 0x44, 0x33, 3, 0, 0, 0, 0])),
        '.mp3',
      );
    });

    test('flac direct and id3-prefixed', () {
      expect(
        detectMediaExtension(bytes([0x66, 0x4c, 0x61, 0x43, 0, 0])),
        '.flac',
      );
      // ID3 头（声明 0 长标签）+ fLaC：ID3 可以前缀 FLAC
      final id3Flac = bytes([
        0x49,
        0x44,
        0x33,
        4,
        0,
        0,
        0,
        0,
        0,
        0,
        0x66,
        0x4c,
        0x61,
        0x43,
      ]);
      expect(detectMediaExtension(id3Flac), '.flac');
    });

    test('m4a via ftyp iso box', () {
      final m4a = bytes([
        0,
        0,
        0,
        24,
        0x66,
        0x74,
        0x79,
        0x70,
        0x4d,
        0x34,
        0x41,
      ]);
      expect(detectMediaExtension(m4a), '.m4a');
    });

    test('ogg and wav', () {
      expect(
        detectMediaExtension(bytes([0x4f, 0x67, 0x67, 0x53, 0, 0])),
        '.ogg',
      );
      expect(
        detectMediaExtension(
          bytes([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45]),
        ),
        '.wav',
      );
    });

    test('mpeg frame sync', () {
      expect(detectMediaExtension(bytes([0xff, 0xfb, 0x90, 0x00])), '.mp3');
    });

    test('aac adts', () {
      expect(detectMediaExtension(bytes([0xff, 0xf1, 0x50, 0x80])), '.aac');
    });

    test('unknown returns null', () {
      expect(detectMediaExtension(bytes([1, 2, 3, 4])), isNull);
      expect(detectMediaExtension(bytes([1, 2])), isNull);
    });
  });

  group('mediaExtensionsCompatible', () {
    test('family aliases', () {
      expect(mediaExtensionsCompatible('.m4a', '.mp4'), isTrue);
      expect(mediaExtensionsCompatible('.mflac', '.flac'), isTrue);
      expect(mediaExtensionsCompatible('.opus', '.ogg'), isTrue);
      expect(mediaExtensionsCompatible('.mp3', '.flac'), isFalse);
    });
  });

  group('validateCompletedDownload', () {
    final freshPlan = DownloadResponsePlan(
      append: false,
      startSize: 0,
      expectedBodySize: 1000,
      totalSize: 1000,
    );

    test('fresh download exact match', () {
      validateCompletedDownload(
        plan: freshPlan,
        receivedBytes: 1000,
        fileSize: 1000,
      );
    });

    test('resume counts existing + received', () {
      final plan = DownloadResponsePlan(
        append: true,
        startSize: 200,
        expectedBodySize: 800,
        totalSize: 1000,
      );
      validateCompletedDownload(plan: plan, receivedBytes: 800, fileSize: 1000);
    });

    test('mismatch throws', () {
      expect(
        () => validateCompletedDownload(
          plan: freshPlan,
          receivedBytes: 999,
          fileSize: 999,
        ),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });
  });

  group('resolveDownloadedFilePath', () {
    test('preserves title dots when appending the detected extension', () {
      final sig = bytes([0x30, 0x30, 0x30, 0x30, 0x66, 0x74, 0x79, 0x70]);
      for (final name in [
        '1% Low Battery Girl (feat. ChiliChill)',
        '1% Low Battery Girl (feat. ChiliChill) - Sān-Z & HOYO-MiX',
        'Dr. A.B. - Vol. 1',
        'song.demo',
      ]) {
        final path = '/music.v1/$name';
        expect(resolveDownloadedFilePath(path, sig).filePath, '$path.m4a');
        expect(
          resolveDownloadedFilePath('$path.flac', sig).filePath,
          '$path.m4a',
        );
      }
    });

    test('keeps compatible extension', () {
      final sig = bytes([0x66, 0x4c, 0x61, 0x43]);
      final r = resolveDownloadedFilePath('/music/AB - CD.flac', sig);
      expect(r.filePath, '/music/AB - CD.flac');
      expect(r.detectedExt, '.flac');
    });

    test('corrects wrong extension from magic bytes', () {
      final sig = bytes([0x66, 0x4c, 0x61, 0x43]);
      final r = resolveDownloadedFilePath('/music/AB - CD.mp3', sig);
      expect(r.filePath, '/music/AB - CD.flac');
    });

    test('appends extension when missing', () {
      final sig = bytes([0x4f, 0x67, 0x67, 0x53]);
      final r = resolveDownloadedFilePath('/music/AB - CD', sig);
      expect(r.filePath, '/music/AB - CD.ogg');
    });

    test('throws on non-media', () {
      expect(
        () => resolveDownloadedFilePath('/music/x.mp3', bytes([1, 2, 3])),
        throwsA(isA<DownloadIntegrityError>()),
      );
    });
  });

  group('createDownloadPartPath', () {
    test('hidden part file with task hash', () {
      final part = createDownloadPartPath('/music/AB - CD.mp3', 'task-1');
      expect(part.startsWith('/music/.'), isTrue);
      expect(part.contains('.part'), isTrue);
      // 不同 taskId 产生不同 part 文件
      expect(
        createDownloadPartPath('/music/AB - CD.mp3', 'task-2'),
        isNot(part),
      );
    });
  });
}
