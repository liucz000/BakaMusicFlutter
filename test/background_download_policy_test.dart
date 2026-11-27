import 'package:baka_music/download/background_download_policy.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/ios_background_download.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/background_download');
  late List<MethodCall> submitted;
  setUp(() {
    submitted = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          submitted.add(call);
          return {'taskId': 'fixture', 'generation': '3'};
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'real worker FFI permits HTTPS without returning URL/credentials',
    () async {
      final decision = await NativeBackgroundDownloadPolicy.evaluate(
        url: 'https://cdn.example.test/song?key=fixture',
        headers: {'Referer': 'https://www.bilibili.com/', 'User-Agent': 'test'},
      );
      expect(decision.eligible, isTrue);
      expect(decision.reason, 'direct_https');
    },
  );

  for (final entry in {
    'http://127.0.0.1:1234/decoded': 'local_endpoint',
    'https://[::ffff:127.0.0.1]/decoded': 'local_endpoint',
    'https://NAS.local/song': 'local_endpoint',
    'https://192.168.0.1/song': 'local_endpoint',
    'http://cdn.example.test/song': 'insecure_transport',
    'https://user:private@cdn.example.test/song': 'url_credentials',
    'file:///private/song.mp3': 'non_http_source',
  }.entries) {
    test(
      '${entry.value} never reaches the native start channel: ${entry.key}',
      () async {
        await expectLater(
          IosBackgroundDownload.start(
            taskId: 'fixture',
            generation: '3',
            url: entry.key,
            destination: '/fixture/song.part',
          ),
          throwsA(
            isA<IosBackgroundDownloadForegroundRequired>().having(
              (e) => e.reason,
              'reason',
              entry.value,
            ),
          ),
        );
        expect(submitted, isEmpty);
      },
    );
  }

  test(
    'sensitive/unknown headers are classified, not sent to URLSession',
    () async {
      for (final header in [
        'Cookie',
        'Authorization',
        'X-Api-Key',
        'Range',
        'Host',
      ]) {
        await expectLater(
          IosBackgroundDownload.start(
            taskId: 'fixture',
            generation: '3',
            url: 'https://cdn.example.test/song',
            destination: '/fixture/song.part',
            headers: {header: 'private'},
          ),
          throwsA(
            isA<IosBackgroundDownloadForegroundRequired>().having(
              (e) => e.toString(),
              'redacted reason',
              isNot(contains('private')),
            ),
          ),
        );
      }
      expect(submitted, isEmpty);
    },
  );

  test(
    'eligible requests submit the reviewed snapshot and preserve identity',
    () async {
      final headers = {'User-Agent': 'fixture'};
      final result = IosBackgroundDownload.start(
        taskId: 'fixture',
        generation: '3',
        url: 'https://cdn.example.test/song',
        destination: '/fixture/song.part',
        headers: headers,
      );
      headers['Authorization'] = 'not-reviewed';
      expect((await result)['generation'], '3');
      expect(submitted.single.method, 'start');
      expect(submitted.single.arguments, {
        'taskId': 'fixture',
        'generation': '3',
        'url': 'https://cdn.example.test/song',
        'destination': '/fixture/song.part',
        'headers': {'User-Agent': 'fixture'},
      });
    },
  );

  test(
    'cancellation during policy evaluation prevents native submission',
    () async {
      var checks = 0;
      await expectLater(
        IosBackgroundDownload.start(
          taskId: 'fixture',
          generation: '3',
          url: 'https://cdn.example.test/song',
          destination: '/fixture/song.part',
          checkCancelled: () {
            if (++checks == 2) throw const DownloadCancelledException();
          },
        ),
        throwsA(isA<DownloadCancelledException>()),
      );
      expect(checks, 2);
      expect(submitted, isEmpty);
    },
  );
}
