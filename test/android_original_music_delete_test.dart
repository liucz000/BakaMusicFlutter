import 'dart:async';

import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class DeleteLibrary extends Fake implements LocalLibraryService {
  String uri = 'content://media/external/audio/media/42';
  String? reference = LocalLibraryService.mediaStoreGrant;
  final calls = <String>[];

  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': id,
    'trackId': 'track',
    'sourceId': 'source',
    'available': true,
    'metadataRevision': 1,
    'observed': {'locator': uri, 'size': 10},
  });

  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': id,
    'label': 'Music',
    'kind': 'mediaStore',
    'grantRef': reference,
    'availability': 'available',
    'generation': '1',
  });

  @override
  Future<void> bindTreeDocument(String id, int fd, String name) async {
    calls.add('bind');
  }

  @override
  Future<void> releaseDocument(String id) async {
    calls.add('release');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('original-delete-test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late DeleteLibrary library;
  late AndroidOriginalMusicAccess access;
  Object? response;
  Object? failure;

  setUp(() {
    library = DeleteLibrary();
    access = AndroidOriginalMusicAccess(library, channel: channel);
    response = true;
    failure = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      library.calls.add(call.method);
      if (call.method == 'open') {
        return {
          'uri': library.uri,
          'token': 'held',
          'fd': 42,
          'name': 'song.mp3',
        };
      }
      if (call.method == 'delete') {
        expect(call.arguments, {'uri': library.uri});
        if (failure != null) throw failure!;
        return response;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'returns verified deletion and system cancellation distinctly',
    () async {
      expect(await access.deleteOriginal('asset'), isTrue);
      response = false;
      expect(await access.deleteOriginal('asset'), isFalse);
      expect(library.calls, ['delete', 'delete']);
    },
  );

  test(
    'refused deletion preserves errors and allows a subsequent retry',
    () async {
      failure = PlatformException(code: 'original_music_permission_required');
      await expectLater(
        access.deleteOriginal('asset'),
        throwsA(isA<PlatformException>()),
      );
      failure = null;
      expect(await access.deleteOriginal('asset'), isTrue);
    },
  );

  test('a missing platform result is never deletion success', () async {
    response = null;
    await expectLater(
      access.deleteOriginal('asset'),
      throwsA(isA<FormatException>()),
    );
  });

  test('rejects copied assets and mismatched single document grants', () async {
    for (final reference in [
      null,
      '${AndroidOriginalMusicAccess.prefix}other',
    ]) {
      library.reference = reference;
      await expectLater(
        access.deleteOriginal('asset'),
        throwsA(isA<PlatformException>()),
      );
    }
    expect(library.calls, isEmpty);
  });

  test('only deletes a document inside its currently authorized tree', () async {
    library.uri = 'content://documents/tree/music/document/music%2Fsong.mp3';
    library.reference =
        '${LocalLibraryService.documentTreePrefix}content://documents/tree/other';
    await expectLater(
      access.deleteOriginal('asset'),
      throwsA(isA<PlatformException>()),
    );
    expect(library.calls, isEmpty);
    library.reference =
        '${LocalLibraryService.documentTreePrefix}content://documents/tree/music';
    expect(await access.deleteOriginal('asset'), isTrue);
    expect(library.calls, ['delete']);
  });

  test(
    'rechecks current source authorization after preceding writes',
    () async {
      final held = Completer<void>();
      final write = access.write('asset', () => held.future);
      final deletion = access.deleteOriginal('asset');
      await Future<void>.delayed(Duration.zero);
      library.reference = null;
      final expectation = expectLater(
        deletion,
        throwsA(isA<PlatformException>()),
      );
      held.complete();
      await write;
      await expectation;
      expect(library.calls, ['open', 'bind', 'release', 'close']);
    },
  );

  test('waits for writes and descriptor release before deleting', () async {
    final held = Completer<void>();
    final write = access.write('asset', () => held.future);
    final deletion = access.deleteOriginal('asset');
    await Future<void>.delayed(Duration.zero);
    expect(library.calls, ['open', 'bind']);
    held.complete();
    await write;
    expect(await deletion, isTrue);
    expect(library.calls, ['open', 'bind', 'release', 'close', 'delete']);
  });

  test('holds following reads until system deletion finishes', () async {
    final held = Completer<bool>();
    response = held.future;
    final deletion = access.deleteOriginal('asset');
    final read = access.read('asset', () async => 7);
    await Future<void>.delayed(Duration.zero);
    expect(library.calls, ['delete']);
    held.complete(false);
    expect(await deletion, isFalse);
    expect(await read, 7);
    expect(library.calls, ['delete', 'open', 'bind', 'release', 'close']);
  });
}
