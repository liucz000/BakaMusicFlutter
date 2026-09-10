import 'package:baka_music/download/download_directory.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('directory picker returns the selected local path', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickDownloadDirectory');
      return '/storage/emulated/0/Music/歌曲';
    });
    expect(await DownloadDirectory.pick(), '/storage/emulated/0/Music/歌曲');
  });

  test('cancelling the directory picker returns null', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await DownloadDirectory.pick(), isNull);
  });

  test('picker failure propagates to settings error handling', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'directory_picker');
    });
    await expectLater(
      DownloadDirectory.pick(),
      throwsA(isA<PlatformException>()),
    );
  });
}
