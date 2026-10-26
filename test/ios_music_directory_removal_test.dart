import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/ios_music_directory.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final failure in [false, true]) {
    test(
      'native deletion commits before bookmark cleanup (cleanup failure=$failure)',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'baka-ios-remove-',
        );
        final service = await LocalLibraryService.open(
          bridge: await RustBridge.ensureCore(),
          directory: directory.path,
        );
        addTearDown(() async {
          messenger.setMockMethodCallHandler(IosMusicDirectory.channel, null);
          await service.close();
          await directory.delete(recursive: true);
        });
        const id = '00000000-0000-0000-0000-000000000001';
        const ref = '${IosMusicDirectory.prefix}$id';
        final source = await service.registerSource(
          label: 'Original Music',
          kind: LocalSourceKind.directory,
          grantRef: ref,
        );
        service.assetAccess = IosMusicDirectory(service);
        final beforeRevision = LocalLibraryService.favoritesRevision.value;
        var calls = 0;
        messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (
          call,
        ) async {
          expect(call.method, 'forgetMusicDirectory');
          expect(call.arguments, {'id': id});
          // Native DB deletion/tombstone already exists when the OS callback runs.
          expect(await service.sourcePage(), isEmpty);
          expect(
            await service.wasSourceRemoved(
              kind: LocalSourceKind.directory,
              grantRef: ref,
            ),
            isTrue,
          );
          calls++;
          if (failure) throw PlatformException(code: 'music_directory_access');
          return <String, dynamic>{};
        });
        expect(await service.removeSource(source.id), 0);
        expect(calls, 1);
        expect(LocalLibraryService.favoritesRevision.value, beforeRevision + 1);
        await expectLater(
          service.removeSource(source.id),
          throwsA(isA<RustBridgeException>()),
        );
        expect(
          calls,
          1,
        ); // A failed/repeated deletion never forgets a new grant.
      },
    );
  }
}
