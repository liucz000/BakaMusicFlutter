import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/ios_music_directory.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const grant = '00000000-0000-0000-0000-000000000001';
LocalSource makeSource({
  String id = 's',
  String availability = 'available',
  String? ref,
  String generation = '1',
}) => LocalSource.fromJson({
  'id': id,
  'label': 'Music',
  'kind': 'directory',
  'grantRef': ref ?? '${IosMusicDirectory.prefix}$grant',
  'generation': generation,
  'availability': availability,
});

class Library extends Fake implements LocalLibraryService {
  final roots = <String, LocalSource>{'s': makeSource()};
  final bindings = <String>[];
  String? bindingError;
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => afterId == null ? roots.values.toList() : [];
  @override
  Future<LocalSource> source(String id) async => roots[id]!;
  @override
  Future<LocalAsset> asset(String id) async => LocalAsset.fromJson({
    'id': id,
    'trackId': 'track',
    'sourceId': 's',
    'available': true,
    'metadataRevision': 0,
    'observed': {'locator': '/original/song.flac', 'size': 10},
  });
  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    final old = roots[source]!;
    expect(generation, old.generation);
    final next = LocalSource.fromJson({
      'id': source,
      'label': old.label,
      'kind': old.kind.name,
      'grantRef': old.grantRef,
      'availability': availability.name,
      'generation':
          (int.parse(generation) + (old.availability == availability ? 0 : 1))
              .toString(),
    });
    roots[source] = next;
    return next;
  }

  @override
  Future<String> bindDirectoryImport({
    required String source,
    required String generation,
    required String grantRef,
    required String directory,
  }) async {
    if (bindingError != null) throw RustBridgeException(bindingError!);
    bindings.add(directory);
    return directory;
  }
}

class Session extends Fake implements LocalMusicSession {
  @override
  final Library library = Library();
  @override
  LocalSource? selected;
  final imports = <(String, String)>[];
  @override
  Future<void> selectSource(String id) async {
    selected = library.roots[id];
  }

  @override
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
  }) async {
    imports.add((grantRef, directory));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Map<String, dynamic>? response;
  setUp(() {
    calls.clear();
    response = {
      'id': grant,
      'availability': 'available',
      'directory': '/original/Music',
    };
    messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (call) async {
      calls.add(call);
      return response;
    });
  });
  tearDown(
    () => messenger.setMockMethodCallHandler(IosMusicDirectory.channel, null),
  );

  test('cancelled picker leaves selection and library untouched', () async {
    final session = Session();
    response = null;
    expect(
      await IosMusicDirectory(session.library).chooseAndScan(session),
      isFalse,
    );
    expect(session.imports, isEmpty);
    expect(session.selected, isNull);
    expect(session.library.bindings, isEmpty);
  });
  test('malformed picker paths and references cannot start a scan', () async {
    final session = Session();
    final adapter = IosMusicDirectory(session.library);
    for (final value in [
      {'id': grant, 'availability': 'available', 'directory': 'relative/Music'},
      {
        'id': grant,
        'availability': 'available',
        'directory': '/Music\u0000other',
      },
      {
        'id': '------------------------------------',
        'availability': 'available',
        'directory': '/Music',
      },
    ]) {
      response = value;
      await expectLater(adapter.chooseAndScan(session), throwsFormatException);
    }
    expect(session.imports, isEmpty);
  });
  test(
    'an available read reuses the binding while a scan may own the source',
    () async {
      final session = Session();
      expect(
        await IosMusicDirectory(session.library).read('asset', () async => 5),
        5,
      );
      expect(session.library.bindings, isEmpty);
      expect(session.library.roots['s']!.generation, '1');
    },
  );
  test(
    'picker scans original path and persists only opaque grant reference',
    () async {
      final session = Session();
      expect(
        await IosMusicDirectory(session.library).chooseAndScan(session),
        isTrue,
      );
      expect(session.imports, [
        ('${IosMusicDirectory.prefix}$grant', '/original/Music'),
      ]);
      expect(calls.single.method, 'pickMusicDirectory');
    },
  );
  test(
    'restore binds saved source without prompting or starting a scan',
    () async {
      final session = Session();
      await IosMusicDirectory(session.library).restore(session);
      expect(session.library.bindings, ['/original/Music']);
      expect(session.imports, isEmpty);
      expect(session.selected?.id, 's');
      expect(calls.single.method, 'restoreMusicDirectory');
      expect(calls.single.arguments, {'id': grant});
    },
  );
  test('permission loss retains index and blocks native asset reads', () async {
    final session = Session();
    response = {'id': grant, 'availability': 'permissionRequired'};
    final changed = <String>[];
    final adapter = IosMusicDirectory(
      session.library,
      onSourceChanged: (id) async {
        changed.add(id);
      },
    );
    await expectLater(
      adapter.read('asset', () async => fail('read after revoked grant')),
      throwsStateError,
    );
    expect(
      session.library.roots['s']!.availability,
      LocalSourceAvailability.permissionRequired,
    );
    expect(session.library.roots, hasLength(1));
    expect(session.library.bindings, isEmpty);
    expect(changed, ['s']);
  });
  test(
    'recovering permission rebinds the new native generation before reading',
    () async {
      final session = Session();
      session.library.roots['s'] = makeSource(availability: 'offline');
      final result = await IosMusicDirectory(session.library)
          .read('asset', () async {
            expect(session.library.bindings, ['/original/Music']);
            return 7;
          });
      expect(result, 7);
      expect(session.library.roots['s']!.generation, '2');
    },
  );
  test(
    'directory disappearing during bind becomes offline without scanning',
    () async {
      final session = Session();
      session.library.bindingError = 'local_library_invalid_directory';
      await IosMusicDirectory(session.library).restore(session);
      expect(
        session.library.roots['s']!.availability,
        LocalSourceAvailability.offline,
      );
      expect(session.imports, isEmpty);
    },
  );
  test('protocol and database failures remain visible', () async {
    final session = Session();
    response!['id'] = 'wrong-reference';
    await expectLater(
      IosMusicDirectory(session.library).restore(session),
      throwsFormatException,
    );
    response!['id'] = grant;
    session.library.bindingError = 'database_failure';
    await expectLater(
      IosMusicDirectory(session.library).restore(session),
      throwsA(
        isA<RustBridgeException>().having(
          (e) => e.message,
          'message',
          'database_failure',
        ),
      ),
    );
  });
  test(
    'rescan refuses offline roots and unrelated sources are not probed',
    () async {
      final session = Session();
      session.selected = session.library.roots['s'];
      response = {'id': grant, 'availability': 'offline'};
      await expectLater(
        IosMusicDirectory(session.library).rescan(session),
        throwsStateError,
      );
      expect(session.imports, isEmpty);
      calls.clear();
      session.library.roots['s'] = makeSource(
        ref: 'android-local-directory-v1:/storage/Music',
      );
      await IosMusicDirectory(session.library).restore(session);
      expect(
        await IosMusicDirectory(session.library).read('asset', () async => 3),
        3,
      );
      expect(calls, isEmpty);
    },
  );
}
