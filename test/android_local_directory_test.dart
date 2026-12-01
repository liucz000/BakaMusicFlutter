import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/android_local_directory.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

LocalSource source(LocalSourceAvailability availability) =>
    LocalSource.fromJson({
      'id': 's',
      'label': 'Music',
      'kind': 'directory',
      'grantRef': '${AndroidLocalDirectory.prefix}/storage/Music',
      'generation': '1',
      'availability': availability.name,
    });

class Library extends Fake implements LocalLibraryService {
  LocalSource current = source(LocalSourceAvailability.available);
  final bindings = <String>[];
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => afterId == null ? [current] : [];
  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    current = _source(availability);
    return current;
  }

  LocalSource _source(LocalSourceAvailability availability) =>
      source(availability);
  @override
  Future<String> bindDirectoryImport({
    required String source,
    required String generation,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    bindings.add(directory);
    return directory;
  }
}

class Session extends Fake implements LocalMusicSession {
  @override
  final Library library = Library();
  @override
  LocalSource? selected;
  final imports = <String>[];
  @override
  Future<void> selectSource(String id) async {
    selected = library.current;
  }

  @override
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    expect(grantRef, '${AndroidLocalDirectory.prefix}$directory');
    imports.add(directory);
  }
}

class MultipleLibrary extends Library {
  String? bindingFailure;
  @override
  Future<String> bindDirectoryImport({
    required String source,
    required String generation,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    if (source == 'a' && bindingFailure != null) {
      throw RustBridgeException(bindingFailure!);
    }
    return super.bindDirectoryImport(
      source: source,
      generation: generation,
      grantRef: grantRef,
      directory: directory,
    );
  }

  final roots = <String, LocalSource>{
    for (final id in ['a', 'b'])
      id: LocalSource.fromJson({
        'id': id,
        'label': id,
        'kind': 'directory',
        'grantRef': '${AndroidLocalDirectory.prefix}/storage/$id',
        'generation': '1',
        'availability': 'available',
      }),
  };
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async => afterId == null
      ? [roots['a']!]
      : afterId == 'a'
      ? [roots['b']!]
      : [];
  @override
  Future<LocalSource> setSourceAvailability({
    required String source,
    required String generation,
    required LocalSourceAvailability availability,
  }) async {
    final updated = LocalSource.fromJson({
      'id': source,
      'label': source,
      'kind': 'directory',
      'grantRef': '${AndroidLocalDirectory.prefix}/storage/$source',
      'generation': generation,
      'availability': availability.name,
    });
    roots[source] = updated;
    return updated;
  }
}

class MultipleSession extends Session {
  final _library = MultipleLibrary();
  @override
  MultipleLibrary get library => _library;
  @override
  Future<void> selectSource(String id) async {
    selected = library.roots[id];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/documents');
  const downloadStorage = MethodChannel('cc.baka.music/downloadStorage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('all-files fallback scans verified storage through Rust without a SAF picker', () async {
    final session = Session();
    final calls = <String>[];
    var authorized = false;
    messenger.setMockMethodCallHandler(downloadStorage, (call) async {
      expect(authorized, isTrue);
      calls.add(call.method);
      expect(call.method, 'downloadStorageInfo');
      return {'music': '/storage/Music', 'sdk': 37};
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(authorized, isTrue);
      calls.add(call.method);
      expect(call.method, 'verifyLocalMusicDirectory');
      expect((call.arguments as Map)['directory'], '/storage');
      return {'availability': 'available', 'directory': '/storage'};
    });
    await AndroidLocalDirectory(
      requestAccess: () async {
        authorized = true;
      },
    ).scanStorage(session);
    expect(calls, ['downloadStorageInfo', 'verifyLocalMusicDirectory']);
    expect(session.imports, ['/storage']);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(downloadStorage, null);
  });
  test('root disappearing between probe and bind stays offline while later roots restore', () async {
    final session = MultipleSession();
    session.library.bindingFailure = 'local_library_invalid_directory';
    final adapter = AndroidLocalDirectory(
      requestAccess: () async => fail('unexpected prompt'),
    );
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'availability': 'available',
        'directory': (call.arguments as Map)['directory'],
      },
    );
    await adapter.restore(session);
    expect(
      session.library.roots['a']!.availability,
      LocalSourceAvailability.offline,
    );
    expect(
      session.library.roots['b']!.availability,
      LocalSourceAvailability.available,
    );
    expect(session.library.bindings, ['/storage/b']);
    expect(session.selected!.id, 'b');
    expect(session.imports, isEmpty);
    session.library.bindingFailure = null;
    await adapter.restore(session);
    expect(
      session.library.roots['a']!.availability,
      LocalSourceAvailability.available,
    );
    expect(session.library.bindings, [
      '/storage/b',
      '/storage/a',
      '/storage/b',
    ]);
    expect(session.imports, isEmpty);
  });

  test('binding protocol and storage failures are not disguised as offline volumes', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'availability': 'available',
        'directory': (call.arguments as Map)['directory'],
      },
    );
    for (final failure in [
      'local_library_binding_mismatch',
      'database_failure',
    ]) {
      final session = MultipleSession();
      session.library.bindingFailure = failure;
      await expectLater(
        AndroidLocalDirectory().restore(session),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'message',
            failure,
          ),
        ),
      );
      expect(session.library.bindings, isEmpty);
      expect(session.imports, isEmpty);
    }
  });

  test('failed volume probe preserves root and restores subsequent pages; retry recovers', () async {
    final session = MultipleSession();
    var broken = true;
    final adapter = AndroidLocalDirectory(
      requestAccess: () async {
        fail('unexpected prompt');
      },
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      final path = (call.arguments as Map)['directory'];
      if (path == '/storage/a' && broken) {
        throw PlatformException(code: 'volume_io', message: 'private path');
      }
      return {'availability': 'available', 'directory': path};
    });
    await adapter.restore(session);
    expect(
      session.library.roots['a']!.availability,
      LocalSourceAvailability.offline,
    );
    expect(
      session.library.roots['b']!.availability,
      LocalSourceAvailability.available,
    );
    expect(session.library.bindings, ['/storage/b']);
    expect(session.selected!.id, 'b');
    expect(session.imports, isEmpty);
    broken = false;
    await adapter.restore(session);
    expect(
      session.library.roots['a']!.availability,
      LocalSourceAvailability.available,
    );
    expect(session.library.bindings, [
      '/storage/b',
      '/storage/a',
      '/storage/b',
    ]);
    expect(session.imports, isEmpty);
  });
  test('restore does not hide malformed platform protocol responses', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'availability': 'unknown'},
    );
    final session = Session();
    await expectLater(
      AndroidLocalDirectory().restore(session),
      throwsFormatException,
    );
    expect(session.library.bindings, isEmpty);
  });

  test('cancel does not request access; selection scans original canonical directory', () async {
    final session = Session();
    var requests = 0;
    final adapter = AndroidLocalDirectory(
      requestAccess: () async {
        requests++;
      },
    );
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await adapter.chooseAndScan(session), isFalse);
    expect(requests, 0);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickLocalMusicDirectory') return '/storage/Music';
      expect(call.method, 'verifyLocalMusicDirectory');
      return {'availability': 'available', 'directory': '/storage/Music'};
    });
    expect(await adapter.chooseAndScan(session), isTrue);
    expect(requests, 1);
    expect(session.imports, ['/storage/Music']);
  });
  test(
    'restore binds only verified roots, without scanning or prompting',
    () async {
      final session = Session();
      final adapter = AndroidLocalDirectory(
        requestAccess: () async {
          fail('unexpected prompt');
        },
      );
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'availability': 'available',
          'directory': '/storage/Music',
        },
      );
      await adapter.restore(session);
      expect(session.library.bindings, ['/storage/Music']);
      expect(session.selected!.id, 's');
      expect(session.imports, isEmpty);
    },
  );
  test(
    'revoked permission and offline directory retain source without binding',
    () async {
      for (final availability in ['permissionRequired', 'offline']) {
        final session = Session();
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => {'availability': availability},
        );
        await AndroidLocalDirectory().restore(session);
        expect(session.selected!.availability.name, availability);
        expect(session.library.bindings, isEmpty);
        expect(session.imports, isEmpty);
      }
    },
  );
  test(
    'retargeted canonical directory is offline, not silently rebound',
    () async {
      final session = Session();
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'availability': 'available',
          'directory': '/storage/Other',
        },
      );
      await AndroidLocalDirectory().restore(session);
      expect(session.selected!.availability, LocalSourceAvailability.offline);
      expect(session.library.bindings, isEmpty);
    },
  );
  test(
    'failed rescan probe marks source offline and explicit retry starts scan',
    () async {
      final session = Session()
        ..selected = source(LocalSourceAvailability.available);
      var failed = true;
      var requests = 0;
      final adapter = AndroidLocalDirectory(
        requestAccess: () async {
          requests++;
        },
      );
      messenger.setMockMethodCallHandler(channel, (_) async {
        if (failed) throw PlatformException(code: 'volume_io');
        return {'availability': 'available', 'directory': '/storage/Music'};
      });
      await expectLater(adapter.rescan(session), throwsStateError);
      expect(session.selected!.id, 's');
      expect(session.selected!.availability, LocalSourceAvailability.offline);
      expect(session.imports, isEmpty);
      expect(session.library.bindings, isEmpty);
      failed = false;
      expect(await adapter.rescan(session), isTrue);
      expect(session.imports, ['/storage/Music']);
      expect(requests, 2);
    },
  );
  test(
    'rescan rejects malformed platform data without starting a scan',
    () async {
      final session = Session()
        ..selected = source(LocalSourceAvailability.available);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'availability': 'available',
          'directory': 'relative/path',
        },
      );
      await expectLater(
        AndroidLocalDirectory(requestAccess: () async {}).rescan(session),
        throwsFormatException,
      );
      expect(session.imports, isEmpty);
    },
  );
  test(
    'rescan refreshes denied permission without starting a destructive scan',
    () async {
      final session = Session()
        ..selected = source(LocalSourceAvailability.available);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'availability': 'permissionRequired'},
      );
      final adapter = AndroidLocalDirectory(
        requestAccess: () async {
          throw StateError('denied');
        },
      );
      await expectLater(adapter.rescan(session), throwsStateError);
      expect(
        session.selected!.availability,
        LocalSourceAvailability.permissionRequired,
      );
      expect(session.imports, isEmpty);
    },
  );
}
