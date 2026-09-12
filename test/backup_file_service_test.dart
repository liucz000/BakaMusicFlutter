import 'dart:io';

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
}
