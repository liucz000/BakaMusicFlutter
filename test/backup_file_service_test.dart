import 'dart:io';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:baka_music/services/backup_file_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('baka-cover-test-');
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getApplicationDocumentsDirectory');
      return directory.path;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  test('binary export preserves bytes without UTF-8 conversion', () async {
    final bytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0, 0x80, 0xfe]);
    final path = await BackupFileService.saveBytes(
      '歌曲 - 歌手.jpg',
      bytes,
      mimeType: 'image/jpeg',
    );
    expect(path, '${directory.path}${Platform.pathSeparator}歌曲 - 歌手.jpg');
    expect(await File(path!).readAsBytes(), bytes);
  });

  test('text backup export still preserves Unicode', () async {
    const payload = '{"title":"歌曲"}';
    final path = await BackupFileService.save('backup.json', payload);
    expect(await File(path!).readAsString(), payload);
  });

  for (final prefix in ['BakaMusicBackup-', 'MusicFreeBackup-']) {
    test(
      'local restore recognizes $prefix and preserves backup content',
      () async {
        final name = '${prefix}2026-09-12T16-51-17Z.json';
        final payload = createBackupPayload([
          {
            'id': 'sheet-1',
            'ownerId': 'baka',
            'title': '我的歌单',
            'musicList': [
              {'id': 7, 'providerId': 'wy', 'kind': 'music', 'title': '歌曲'},
            ],
          },
        ]);
        await BackupFileService.save(name, payload);

        final picked = await BackupFileService.pick();
        expect(picked?.name, name);
        expect(picked?.payload, payload);
        final restored = parseBackupPayload(picked!.payload);
        expect(restored.musicSheets.single['title'], '我的歌单');
        expect(restored.musicSheets.single['musicList'][0]['id'], 7);
      },
    );
  }

  test('local restore selects the newest backup across both brands', () async {
    final oldPath = await BackupFileService.save(
      'MusicFreeBackup-old.json',
      'old',
    );
    await File(oldPath!).setLastModified(DateTime.utc(2020));
    final name = createBackupFileName();
    await BackupFileService.save(name, 'new');
    await BackupFileService.save('unrelated.json', 'ignore');
    await BackupFileService.save(
      'unrelated-MusicFreeBackup-file.json',
      'ignore',
    );
    await BackupFileService.save('BakaMusicBackup-image.jpg', 'ignore');

    final picked = await BackupFileService.pick();
    expect(picked?.name, name);
    expect(picked?.payload, 'new');
  });
}
