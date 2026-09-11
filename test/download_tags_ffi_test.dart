import 'dart:io';

import 'package:baka_music/rust/download_tags.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('native transaction tags real FLAC and MP3 from a worker isolate', () async {
    final directory = await Directory.systemTemp.createTemp('baka-tag-ffi-');
    addTearDown(() => directory.delete(recursive: true));
    final cover = await File(
      'rust/crates/baka-ffi/tests/tag_fixtures/cover.png',
    ).readAsBytes();
    for (final extension in ['flac', 'mp3']) {
      final audio = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.$extension',
      ).copy('${directory.path}/中文歌曲.$extension');
      await writeDownloadTags(
        path: audio.path,
        title: '中文标题',
        artist: 'A / B',
        album: '专辑',
        lyrics: '[00:01.00]歌词',
        cover: cover,
      );
      expect(await audio.length(), greaterThan(100));
    }
    expect(await directory.list().length, 2);
  });

  test('native failure retains damaged source and releases temporary files', () async {
    final directory = await Directory.systemTemp.createTemp('baka-tag-failed-');
    addTearDown(() => directory.delete(recursive: true));
    final audio = File('${directory.path}/broken.flac');
    final bytes = [0x66, 0x4c, 0x61, 0x43, ...List.filled(128, 0)];
    await audio.writeAsBytes(bytes);
    await expectLater(
      writeDownloadTags(path: audio.path, title: 'Title', artist: 'Artist'),
      throwsA(isA<FileSystemException>()),
    );
    expect(await audio.readAsBytes(), bytes);
    expect(await directory.list().length, 1);
  });
}
