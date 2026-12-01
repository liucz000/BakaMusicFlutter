import 'dart:io';

import 'package:baka_music/download/download_directory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const documents = MethodChannel('cc.baka.music/documents');
  const downloadStorage = MethodChannel('cc.baka.music/downloadStorage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];
  late String? supportPath;
  late String documentsPath;
  late String androidMusicPath;

  setUp(() {
    calls.clear();
    supportPath = '/var/mobile/Containers/Data/Application/CONTAINER/Library/Application Support';
    documentsPath = '/unrelated/Documents';
    androidMusicPath = '/storage/emulated/0/Music';
    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      calls.add('path_provider:${call.method}');
      return switch (call.method) {
        'getApplicationSupportDirectory' => supportPath,
        'getApplicationDocumentsDirectory' => documentsPath,
        _ => throw StateError('Unexpected path provider call: ${call.method}'),
      };
    });
    messenger.setMockMethodCallHandler(downloadStorage, (call) async {
      calls.add('downloadStorage:${call.method}');
      expect(call.method, 'downloadStorageInfo');
      return {'music': androidMusicPath, 'sdk': 35};
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(pathProvider, null);
    messenger.setMockMethodCallHandler(documents, null);
    messenger.setMockMethodCallHandler(downloadStorage, null);
  });

  for (final root in [
    '/var/mobile/Containers/Data/Application/CONTAINER/Library/Application Support',
    '/private/var/mobile/Containers/Data/Application/CONTAINER/Library/Application Support',
    '/simulators/iPhone 测试/data/Library/Application Support',
  ]) {
    test(
      'iOS downloads stay inside $root, including a trailing slash',
      () async {
        supportPath = '$root/';

        final path = await DownloadDirectory.defaultPathForPlatform('ios');

        expect(path, '$root/Music/BakaMusic');
        expect(p.posix.isWithin(root, path), isTrue);
        expect(calls, ['path_provider:getApplicationSupportDirectory']);
      },
    );
  }

  test(
    'iOS resolves the current container on each default-path lookup',
    () async {
      final original = await DownloadDirectory.defaultPathForPlatform('ios');
      expect(original, '$supportPath/Music/BakaMusic');
      supportPath = '/var/mobile/Containers/Data/Application/NEW_CONTAINER/Library/Application Support';

      final relocated = await DownloadDirectory.defaultPathForPlatform('ios');

      expect(relocated, '$supportPath/Music/BakaMusic');
      expect(relocated, isNot(original));
      expect(calls, [
        'path_provider:getApplicationSupportDirectory',
        'path_provider:getApplicationSupportDirectory',
      ]);
    },
  );

  test(
    'missing iOS support directory propagates without Documents lookup',
    () async {
      supportPath = null;

      await expectLater(
        DownloadDirectory.defaultPathForPlatform('ios'),
        throwsA(isA<MissingPlatformDirectoryException>()),
      );
      expect(calls, ['path_provider:getApplicationSupportDirectory']);
    },
  );

  test('iOS path provider errors propagate without switching roots', () async {
    messenger.setMockMethodCallHandler(pathProvider, (call) async {
      calls.add(call.method);
      throw PlatformException(code: 'support_directory');
    });

    await expectLater(
      DownloadDirectory.defaultPathForPlatform('ios'),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'support_directory',
        ),
      ),
    );
    expect(calls, ['getApplicationSupportDirectory']);
  });

  test('Android keeps the native public Music root', () async {
    androidMusicPath = '/storage/emulated/10/音乐 Music/';

    expect(
      await DownloadDirectory.defaultPathForPlatform('android'),
      '/storage/emulated/10/音乐 Music/BakaMusic',
    );
    expect(calls, ['downloadStorage:downloadStorageInfo']);
  });

  for (final missingHandler in [false, true]) {
    test(
      'Android default path works when documents channel ${missingHandler ? 'is absent' : 'throws MissingPluginException'}',
      () async {
        messenger.setMockMethodCallHandler(
          documents,
          missingHandler
              ? null
              : (call) async {
                  calls.add('documents:${call.method}');
                  throw MissingPluginException();
                },
        );

        expect(
          await DownloadDirectory.defaultPathForPlatform('android'),
          '/storage/emulated/0/Music/BakaMusic',
        );
        expect(calls, ['downloadStorage:downloadStorageInfo']);
      },
    );
  }

  test(
    'Android storage errors propagate without desktop path lookup',
    () async {
      messenger.setMockMethodCallHandler(downloadStorage, (call) async {
        calls.add(call.method);
        throw PlatformException(code: 'storage_info');
      });

      await expectLater(
        DownloadDirectory.defaultPathForPlatform('android'),
        throwsA(isA<PlatformException>()),
      );
      expect(calls, ['downloadStorageInfo']);
    },
  );

  for (final fixture in [
    (
      platform: 'windows',
      documents: r'C:\Users\听歌 User\Documents',
      expected: r'C:\Users\听歌 User\Music\BakaMusic',
    ),
    (
      platform: 'windows',
      documents: 'C:\\Users\\听歌 User\\Documents\\',
      expected: r'C:\Users\听歌 User\Music\BakaMusic',
    ),
    (
      platform: 'windows',
      documents: r'\\SERVER\Users\听歌 User\Documents',
      expected: r'\\SERVER\Users\听歌 User\Music\BakaMusic',
    ),
    (
      platform: 'macos',
      documents: '/Users/听歌 User/Documents/',
      expected: '/Users/听歌 User/Music/BakaMusic',
    ),
    (
      platform: 'linux',
      documents: '/home/听歌 User/Documents/',
      expected: '/home/听歌 User/Music/BakaMusic',
    ),
  ]) {
    test(
      '${fixture.platform} preserves the desktop path for ${fixture.documents}',
      () async {
        documentsPath = fixture.documents;

        expect(
          await DownloadDirectory.defaultPathForPlatform(fixture.platform),
          fixture.expected,
        );
        expect(calls, ['path_provider:getApplicationDocumentsDirectory']);
      },
    );
  }

  test('defaultPath uses the runtime OS rather than the UI platform', () async {
    final originalPlatform = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = originalPlatform);
    debugDefaultTargetPlatformOverride = Platform.isIOS
        ? TargetPlatform.android
        : TargetPlatform.iOS;
    final root = p.join(Directory.systemTemp.path, 'baka-path-fixture');
    documentsPath = p.join(root, 'Documents');
    supportPath = p.join(root, 'Application Support');
    androidMusicPath = p.join(root, 'Music');

    expect(
      await DownloadDirectory.defaultPath(),
      p.join(Platform.isIOS ? supportPath! : root, 'Music', 'BakaMusic'),
    );
    expect(calls, [
      if (Platform.isAndroid)
        'downloadStorage:downloadStorageInfo'
      else if (Platform.isIOS)
        'path_provider:getApplicationSupportDirectory'
      else
        'path_provider:getApplicationDocumentsDirectory',
    ]);
  });
}
