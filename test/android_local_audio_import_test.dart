import 'package:baka_music/services/android_local_audio_import.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements LocalMusicSession {
  final calls = <(String, String, String)>[];
  bool closed = false;
  @override
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
  }) async {
    if (closed) throw StateError('closed');
    calls.add((label, grantRef, directory));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/local_music');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'picker cancel leaves session untouched; managed path starts import',
    () async {
      final session = _Session();
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickAudioCopy');
        return null;
      });
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isFalse);
      expect(session.calls, isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'directory': '/app/files/local_music_imports',
          'grantRef': 'android-managed-audio-v1',
        },
      );
      expect(await AndroidLocalAudioImport.chooseAndImport(session), isTrue);
      expect(session.calls.single, (
        '导入的音频',
        'android-managed-audio-v1',
        '/app/files/local_music_imports',
      ));
    },
  );
  test(
    'invalid response and platform errors never fabricate a source',
    () async {
      final session = _Session();
      for (final response in [
        <String, dynamic>{},
        {'directory': '/tmp', 'grantRef': 'wrong'},
        {'directory': '', 'grantRef': 'android-managed-audio-v1'},
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => response);
        await expectLater(
          AndroidLocalAudioImport.chooseAndImport(session),
          throwsFormatException,
        );
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'local_import_copy'),
      );
      await expectLater(
        AndroidLocalAudioImport.chooseAndImport(session),
        throwsA(isA<PlatformException>()),
      );
      expect(session.calls, isEmpty);
    },
  );
  test('closed owner rejects late successful picker response', () async {
    final session = _Session()..closed = true;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {
        'directory': '/app/files/local_music_imports',
        'grantRef': 'android-managed-audio-v1',
      },
    );
    await expectLater(
      AndroidLocalAudioImport.chooseAndImport(session),
      throwsStateError,
    );
    expect(session.calls, isEmpty);
  });
}
