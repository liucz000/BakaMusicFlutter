import 'dart:async';

import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const uri = 'content://fixture/document/A%2Fb';
LocalAsset makeAsset() => LocalAsset.fromJson({
  'id': 'asset',
  'trackId': 'track',
  'sourceId': 'source',
  'available': true,
  'metadataRevision': 1,
  'observed': {'locator': uri, 'size': 12, 'modifiedMs': 1},
});

class Library extends Fake implements LocalLibraryService {
  final calls = <String>[];
  LocalSourceAvailability availability = LocalSourceAvailability.available;
  String reference = AndroidOriginalMusicAccess.prefix + uri;
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => afterId == null ? [await source('source')] : [];
  @override
  Future<LocalAsset> asset(String id) async => assetFixture;
  final assetFixture = makeAsset();
  @override
  Future<LocalSource> source(String id) async => LocalSource.fromJson({
    'id': 'source',
    'label': 'song.wav',
    'kind': 'documentTree',
    'grantRef': reference,
    'generation': '2',
    'availability': availability.name,
  });
  @override
  Future<void> bindDocument(String id, int fd) async {
    calls.add('bind:$fd');
  }

  @override
  Future<void> bindTreeDocument(String id, int fd, String name) async {
    calls.add('bindTree:$fd:$name');
  }

  @override
  Future<void> releaseDocument(String id) async {
    calls.add('release');
  }

  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    this.availability = availability;
    calls.add('availability:${availability.name}');
    return this.source(source);
  }

  @override
  Future<Map<String, dynamic>> importDocument({
    required String uri,
    required String name,
    required int fd,
  }) async {
    calls.add('import:$uri');
    return {
      'asset': {
        'id': 'asset',
        'trackId': 'track',
        'sourceId': 'source',
        'available': true,
        'metadataRevision': 1,
        'observed': {'locator': uri, 'size': 12, 'modifiedMs': 1},
      },
    };
  }
}

class Session extends Fake implements LocalMusicSession {
  Session(this.library);
  @override
  final Library library;
  @override
  LocalSource? selected;
  @override
  Future<void> selectSource(String id) async {
    library.calls.add('select');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('original-test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Library library;
  late AndroidOriginalMusicAccess access;
  String? pick;
  Object? failure;
  bool writable = false;
  setUp(() {
    library = Library();
    access = AndroidOriginalMusicAccess(library, channel: channel);
    pick = uri;
    failure = null;
    writable = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      library.calls.add(call.method);
      if (call.method == 'pick') return pick;
      if (call.method == 'open') {
        expect((call.arguments as Map)['uri'], uri);
        writable = (call.arguments as Map)['writable'] == true;
        if (failure != null) throw failure!;
        return {'token': 'held', 'fd': 42, 'uri': uri, 'name': 'song.wav'};
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test(
    'write holds rw original binding until native mutation finishes',
    () async {
      final held = Completer<int>();
      final write = access.write('asset', () {
        library.calls.add('write');
        return held.future;
      });
      await Future<void>.delayed(Duration.zero);
      expect(writable, isTrue);
      expect(library.calls, ['open', 'bind:42', 'write']);
      held.complete(7);
      expect(await write, 7);
      expect(library.calls, ['open', 'bind:42', 'write', 'release', 'close']);
    },
  );
  test(
    'failed native write releases and closes original before next read',
    () async {
      await expectLater(
        access.write('asset', () async => throw StateError('write failed')),
        throwsStateError,
      );
      expect(writable, isTrue);
      expect(library.calls, ['open', 'bind:42', 'release', 'close']);
      library.calls.clear();
      expect(await access.read('asset', () async => 9), 9);
      expect(writable, isFalse);
      expect(library.calls, ['open', 'bind:42', 'release', 'close']);
    },
  );
  test(
    'read-only refusal never mutates or marks readable source offline',
    () async {
      failure = PlatformException(code: 'original_music_read_only');
      await expectLater(
        access.write('asset', () async => fail('must not write')),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'original_music_read_only',
          ),
        ),
      );
      expect(writable, isTrue);
      expect(library.calls, ['open']);
      expect(library.availability, LocalSourceAvailability.available);
    },
  );
  test('tree writes bind original through tree identity contract', () async {
    library.reference = LocalLibraryService.documentTreePrefix + uri;
    expect(await access.write('asset', () async => 3), 3);
    expect(writable, isTrue);
    expect(library.calls, ['open', 'bindTree:42:song.wav', 'release', 'close']);
  });
  test(
    'writes serialize with reads so bindings cannot replace each other',
    () async {
      final held = Completer<void>();
      final first = access.write('asset', () => held.future);
      final second = access.read('asset', () async => 9);
      await Future<void>.delayed(Duration.zero);
      expect(writable, isTrue);
      expect(library.calls, ['open', 'bind:42']);
      held.complete();
      await first;
      expect(await second, 9);
      expect(writable, isFalse);
      expect(library.calls, [
        'open',
        'bind:42',
        'release',
        'close',
        'open',
        'bind:42',
        'release',
        'close',
      ]);
    },
  );
  test(
    'native availability changes publish to the UI before reading or failure',
    () async {
      access = AndroidOriginalMusicAccess(
        library,
        channel: channel,
        onSourceChanged: (id) async {
          library.calls.add('refresh:$id');
        },
      );
      failure = PlatformException(code: 'original_music_permission_required');
      await expectLater(
        access.read('asset', () async => 1),
        throwsA(isA<PlatformException>()),
      );
      expect(library.calls, [
        'open',
        'availability:permissionRequired',
        'refresh:source',
      ]);
      library.calls.clear();
      await expectLater(
        access.read('asset', () async => 1),
        throwsA(isA<PlatformException>()),
      );
      expect(library.calls, [
        'open',
      ]); // No refresh/retry loop for unchanged failure.
      library.calls.clear();
      failure = null;
      expect(await access.read('asset', () async => 1), 1);
      expect(library.calls, [
        'open',
        'availability:available',
        'refresh:source',
        'bind:42',
        'release',
        'close',
      ]);
      library.calls.clear();
      await access.read('asset', () async => 2);
      expect(library.calls, ['open', 'bind:42', 'release', 'close']);
    },
  );
  test('restart probes original source and returns it even when permission is lost', () async {
    failure = PlatformException(code: 'original_music_permission_required');
    expect(await access.restore(), 'source');
    expect(library.availability, LocalSourceAvailability.permissionRequired);
    expect(library.calls, ['open', 'availability:permissionRequired']);
    library.calls.clear();
    failure = null;
    expect(await access.restore(), 'source');
    expect(library.calls, ['open', 'close', 'availability:available']);
    library.calls.clear();
    library.reference = 'android-local-directory-v1:/Music';
    expect(await access.restore(), isNull);
    expect(library.calls, isEmpty);
  });
  test(
    'original read binds and releases before platform close, including failure',
    () async {
      expect(
        await access.read('asset', () async {
          library.calls.add('read');
          return 7;
        }),
        7,
      );
      expect(library.calls, ['open', 'bind:42', 'read', 'release', 'close']);
      library.calls.clear();
      await expectLater(
        access.read('asset', () async => throw StateError('read failed')),
        throwsStateError,
      );
      expect(library.calls, ['open', 'bind:42', 'release', 'close']);
    },
  );
  test('serialized reads cannot release another reader binding', () async {
    final held = Completer<void>();
    final first = access.read('asset', () => held.future);
    final second = access.read('asset', () async => 9);
    await Future<void>.delayed(Duration.zero);
    expect(library.calls, ['open', 'bind:42']);
    held.complete();
    await first;
    expect(await second, 9);
    expect(library.calls, [
      'open',
      'bind:42',
      'release',
      'close',
      'open',
      'bind:42',
      'release',
      'close',
    ]);
  });
  test(
    'permission loss marks original unavailable with no copy fallback',
    () async {
      failure = PlatformException(code: 'original_music_permission_required');
      await expectLater(
        access.read('asset', () async => fail('must not read')),
        throwsA(isA<PlatformException>()),
      );
      expect(library.calls, ['open', 'availability:permissionRequired']);
      failure = null;
      library.calls.clear();
      await access.read('asset', () async => 1);
      expect(library.calls, [
        'open',
        'availability:available',
        'bind:42',
        'release',
        'close',
      ]);
    },
  );
  test('directory assets use their existing native path without platform documents', () async {
    library.reference = 'android-local-directory-v1:/Music';
    expect(await access.read('asset', () async => 1), 1);
    expect(library.calls, isEmpty);
  });
  test('import closes platform handle then publishes source and preserves exact URI', () async {
    final imported = await access.import(Session(library), uri);
    expect(imported.observation.locator, uri);
    expect(library.calls, ['open', 'import:$uri', 'close', 'select']);
  });
  test(
    'recovery rejects a different original and cancellation does not import',
    () async {
      final session = Session(library);
      session.selected = await library.source('source');
      pick = 'content://fixture/document/other';
      await expectLater(access.recover(session), throwsStateError);
      expect(library.calls, ['pick']);
      library.calls.clear();
      pick = null;
      expect(await access.recover(session), true);
      expect(library.calls, ['pick']);
    },
  );
  test(
    'malformed platform response is rejected and its token still closes',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        library.calls.add(call.method);
        return call.method == 'open'
            ? {'token': 'held', 'fd': 42, 'uri': 'changed', 'name': 'song'}
            : null;
      });
      await expectLater(access.name(uri), throwsFormatException);
      expect(library.calls, ['open', 'close']);
    },
  );
}
