import 'dart:async';

import 'package:baka_music/core/app_log.dart';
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
  bool relocateOnBind = false;
  final previousRoots = <String?>[];
  Completer<void>? pageGate;
  Object? pageError;
  LocalSource? extra;
  bool failLaterPage = false;
  List<LocalSource>? laterPage;
  @override
  Future<List<LocalSource>> sourcePage({
    String? afterId,
    int limit = 100,
  }) async {
    if (afterId == null) {
      await pageGate?.future;
      if (pageError != null) throw pageError!;
      return roots.values.toList();
    }
    if (failLaterPage) throw StateError('database_page_failure');
    if (laterPage != null && afterId == roots.values.last.id) return laterPage!;
    return [];
  }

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
    final old = roots[source] ?? extra!;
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
    String? previousDirectory,
  }) async {
    if (bindingError != null) throw RustBridgeException(bindingError!);
    bindings.add(directory);
    previousRoots.add(previousDirectory);
    if (relocateOnBind) {
      roots[source] = makeSource(
        id: source,
        generation: (int.parse(generation) + 1).toString(),
      );
    }
    return directory;
  }
}

class Session extends Fake implements LocalMusicSession {
  @override
  final Library library = Library();
  @override
  LocalSource? selected;
  Completer<void>? importGate;
  Object? importError;
  final importStarted = Completer<void>();
  final imports = <(String, String)>[];
  final previousDirectories = <String?>[];
  @override
  Future<void> selectSource(String id) async {
    selected = library.roots[id];
  }

  @override
  Future<void> importDirectory({
    required String label,
    required String grantRef,
    required String directory,
    String? previousDirectory,
  }) async {
    imports.add((grantRef, directory));
    previousDirectories.add(previousDirectory);
    if (!importStarted.isCompleted) importStarted.complete();
    await importGate?.future;
    if (importError != null) throw importError!;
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
  test(
    'copy picker cancellation leaves the existing library untouched',
    () async {
      final session = Session();
      response = null;
      expect(
        await IosMusicDirectory(session.library).chooseCopies(session),
        isFalse,
      );
      expect(calls.single.method, 'pickMusicCopies');
      expect(session.imports, isEmpty);
      expect(session.library.bindings, isEmpty);
      expect(
        session.library.roots['s']!.grantRef,
        '${IosMusicDirectory.prefix}$grant',
      );
    },
  );

  test(
    'copied music imports through the session and carries container relocation',
    () async {
      final session = Session();
      response = {
        'directory': '/new-container/ImportedMusic',
        'previousDirectory': '/old-container/ImportedMusic',
      };
      expect(
        await IosMusicDirectory(session.library).chooseCopies(session),
        isTrue,
      );
      expect(session.imports, [
        (IosMusicDirectory.copiesRef, '/new-container/ImportedMusic'),
      ]);
      expect(session.previousDirectories, ['/old-container/ImportedMusic']);
      expect(calls.map((call) => call.method), ['pickMusicCopies']);
    },
  );

  test(
    'copy and scan failures remain visible and do not replace original grants',
    () async {
      final session = Session();
      messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (_) async {
        throw PlatformException(code: 'music_copy_failed');
      });
      await expectLater(
        IosMusicDirectory(session.library).chooseCopies(session),
        throwsA(isA<PlatformException>()),
      );
      expect(session.imports, isEmpty);
      messenger.setMockMethodCallHandler(
        IosMusicDirectory.channel,
        (_) async => {'directory': '/app/ImportedMusic'},
      );
      session.importError = StateError('scan_failed');
      await expectLater(
        IosMusicDirectory(session.library).chooseCopies(session),
        throwsStateError,
      );
      expect(
        session.library.roots['s']!.grantRef,
        '${IosMusicDirectory.prefix}$grant',
      );
    },
  );

  test('malformed copy locations never start a scan', () async {
    final session = Session();
    for (final directory in [null, 12, 'relative/Music', '/app/\u0000Music']) {
      response = {'directory': directory};
      await expectLater(
        IosMusicDirectory(session.library).chooseCopies(session),
        throwsFormatException,
      );
    }
    response = {
      'directory': '/app/ImportedMusic',
      'previousDirectory': 'relative',
    };
    await expectLater(
      IosMusicDirectory(session.library).chooseCopies(session),
      throwsFormatException,
    );
    expect(session.imports, isEmpty);
  });

  test('copied source restores without external grants and removal sends no native delete', () async {
    final session = Session();
    final copies = makeSource(ref: IosMusicDirectory.copiesRef);
    session.library.roots['s'] = copies;
    response = {'directory': '/app/ImportedMusic'};
    final access = IosMusicDirectory(session.library);
    await access.restore(session);
    expect(session.selected!.grantRef, IosMusicDirectory.copiesRef);
    expect(session.library.bindings, ['/app/ImportedMusic']);
    expect(calls.map((call) => call.method), [
      'retainMusicDirectories',
      'musicCopiesDirectory',
    ]);
    expect(calls.first.arguments, {'ids': []});
    calls.clear();
    await access.sourceRemoved(copies);
    expect(
      calls,
      isEmpty,
      reason: 'removal must not ask native code to delete copies',
    );
  });

  test(
    'picker diagnostics track native selection and bind without private data',
    () async {
      final entries = <dynamic>[];
      final log = AppLog(
        command: (command) async {
          if (command['op'] == 'append') {
            entries.addAll(command['entries'] as List);
          }
          return {};
        },
      );
      final session = Session();
      var request = 0;
      Future<void> nativeEvent(Map<String, Object?> data) async {
        await messenger.handlePlatformMessage(
          IosMusicDirectory.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('musicDirectoryEvent', data),
          ),
          (_) {},
        );
      }

      messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (
        call,
      ) async {
        request = (call.arguments as Map)['request'] as int;
        await nativeEvent({
          'request': request,
          'stage': 'selected',
          'count': 1,
          'path': '/private/user-secret/song.flac',
          'bookmark': 'private-bookmark',
        });
        await nativeEvent({
          'request': request,
          'stage': '/private/user-secret',
        });
        await nativeEvent({'request': request, 'stage': 'dismiss_ignored'});
        return response;
      });
      expect(
        await IosMusicDirectory(
          session.library,
          log: log,
        ).chooseAndScan(session),
        isTrue,
      );
      // A callback from an already-finished request cannot pollute the next journey.
      await nativeEvent({'request': request, 'stage': 'cancelled'});
      await log.flush();
      expect(entries.map((e) => e['message']), [
        'picker_requested',
        'native selected',
        'native dismiss_ignored',
        'picker_result',
        'bind_scan_started',
        'scan_started',
      ]);
      expect(entries.toString(), isNot(contains('user-secret')));
      expect(entries.toString(), isNot(contains('private-bookmark')));
      expect(entries.toString(), isNot(contains('/original/Music')));
      expect(session.imports, hasLength(1));
    },
  );

  test(
    'grant failures keep safe stage/code, surface the error and allow retry',
    () async {
      final entries = <dynamic>[];
      final log = AppLog(
        command: (command) async {
          if (command['op'] == 'append') {
            entries.addAll(command['entries'] as List);
          }
          return {};
        },
      );
      final session = Session();
      messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (_) async {
        throw PlatformException(
          code: 'music_directory_access',
          message: '/private/user-secret',
          details: {
            'stage': 'scope',
            'nativeDomain': 'NSCocoaErrorDomain',
            'nativeCode': 257,
            'path': '/private/user-secret',
          },
        );
      });
      final adapter = IosMusicDirectory(session.library, log: log);
      await expectLater(
        adapter.chooseAndScan(session),
        throwsA(isA<PlatformException>()),
      );
      expect(session.imports, isEmpty);
      messenger.setMockMethodCallHandler(
        IosMusicDirectory.channel,
        (_) async => response,
      );
      expect(await adapter.chooseAndScan(session), isTrue);
      await log.flush();
      final failure = entries.firstWhere((e) => e['level'] == 'ERROR');
      expect(failure['message'], 'picker_failed');
      expect(failure['detail'], contains('grantStage=scope'));
      expect(failure['detail'], contains('nativeCode=257'));
      expect(entries.toString(), isNot(contains('user-secret')));
    },
  );

  test(
    'cancel, malformed selection and scan failure have distinct safe outcomes',
    () async {
      final entries = <dynamic>[];
      final log = AppLog(
        command: (command) async {
          if (command['op'] == 'append') {
            entries.addAll(command['entries'] as List);
          }
          return {};
        },
      );
      final session = Session();
      final adapter = IosMusicDirectory(session.library, log: log);
      final valid = response;
      response = null;
      expect(await adapter.chooseAndScan(session), isFalse);
      response = {'id': 'invalid-private-id'};
      await expectLater(adapter.chooseAndScan(session), throwsFormatException);
      response = valid;
      session.importError = StateError('/private/secret-source');
      await expectLater(adapter.chooseAndScan(session), throwsStateError);
      await log.flush();
      expect(
        entries.map((e) => e['message']),
        containsAllInOrder([
          'picker_cancelled',
          'response_failed',
          'bind_scan_failed',
        ]),
      );
      expect(entries.toString(), isNot(contains('secret-source')));
      expect(entries.toString(), isNot(contains('private-id')));
    },
  );

  test('moved root refreshes native generation once and never rebinds an active scan on every read', () async {
    final session = Session();
    session.library.relocateOnBind = true;
    response = {
      'id': grant,
      'availability': 'available',
      'directory': '/moved/Music',
      'previousDirectory': '/original/Music',
    };
    final changes = <String>[];
    final adapter = IosMusicDirectory(
      session.library,
      onSourceChanged: (id) async => changes.add(id),
    );
    expect(await adapter.read('asset', () async => 'first'), 'first');
    expect(session.library.previousRoots, ['/original/Music']);
    expect(changes, ['s']);
    // A different short-lived UI adapter shares bindings only with this DB owner.
    expect(
      await IosMusicDirectory(session.library)
          .read('asset', () async => 'next'),
      'next',
    );
    expect(session.library.bindings, ['/moved/Music']);
    response!['directory'] = '/third/Music';
    await adapter.read('asset', () async => true);
    expect(session.library.bindings, ['/moved/Music', '/third/Music']);
    expect(changes, ['s', 's']);
  });

  test('an incomplete source snapshot cannot prune native bookmarks', () async {
    final session = Session();
    session.library.failLaterPage = true;
    await expectLater(
      IosMusicDirectory(session.library).restore(session),
      throwsStateError,
    );
    expect(calls, isEmpty);
    expect(session.library.bindings, isEmpty);
  });
  test(
    'post-delete database errors defer cleanup but initial restore still fails',
    () async {
      for (final error in [
        RustBridgeException('database_failure'),
        StateError('local_library_service_closed'),
      ]) {
        final session = Session();
        final removed = session.library.roots.remove('s')!;
        session.library.pageError = error;
        final adapter = IosMusicDirectory(session.library);
        await adapter.sourceRemoved(removed);
        expect(calls, isEmpty);
        await expectLater(adapter.restore(session), throwsA(same(error)));
        expect(calls, isEmpty);
      }
    },
  );
  test(
    'removal cannot forget a selection still awaiting registration',
    () async {
      final session = Session();
      final removed = session.library.roots.remove('s')!;
      session.importGate = Completer<void>();
      final picking = IosMusicDirectory(session.library).chooseAndScan(session);
      await session.importStarted.future;
      await IosMusicDirectory(session.library).sourceRemoved(removed);
      expect(calls.map((call) => call.method), ['pickMusicDirectory']);
      session.importGate!.complete();
      expect(await picking, isTrue);
    },
  );
  test(
    'a re-registered reference cannot be forgotten by old source cleanup',
    () async {
      final session = Session();
      final removed = session.library.roots.remove('s')!;
      session.library.roots['new'] = makeSource(id: 'new');
      await IosMusicDirectory(session.library).sourceRemoved(removed);
      expect(calls, isEmpty);
    },
  );
  test(
    'a picker overlapping the startup snapshot suppresses stale pruning',
    () async {
      final session = Session();
      session.library.pageGate = Completer<void>();
      final restoring = IosMusicDirectory(session.library).restore(session);
      response = null;
      expect(
        await IosMusicDirectory(session.library).chooseAndScan(session),
        isFalse,
      );
      response = {
        'id': grant,
        'availability': 'available',
        'directory': '/original/Music',
      };
      session.library.pageGate!.complete();
      await restoring;
      expect(calls.map((call) => call.method), [
        'pickMusicDirectory',
        'restoreMusicDirectory',
      ]);
      expect(session.library.bindings, ['/original/Music']);
    },
  );
  test('all source pages are retained including offline grants', () async {
    final session = Session();
    const otherGrant = '00000000-0000-0000-0000-000000000002';
    final other = makeSource(
      id: 't',
      ref: '${IosMusicDirectory.prefix}$otherGrant',
      availability: 'offline',
    );
    session.library.laterPage = [other];
    messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (call) async {
      calls.add(call);
      if (call.method == 'restoreMusicDirectory') {
        return {'id': (call.arguments as Map)['id'], 'availability': 'offline'};
      }
      return null;
    });
    // Make the later page's source addressable by the fake mutation API.
    // Keep it outside the first page so pagination is actually exercised.
    session.library.extra = other;
    await IosMusicDirectory(session.library).restore(session);
    expect(calls.first.arguments, {
      'ids': [grant, otherGrant],
    });
    expect(calls.map((call) => call.method), [
      'retainMusicDirectories',
      'restoreMusicDirectory',
      'restoreMusicDirectory',
    ]);
    expect(session.imports, isEmpty);
  });
  test(
    'cleanup failure does not prevent restoration or committed removal',
    () async {
      final session = Session();
      messenger.setMockMethodCallHandler(IosMusicDirectory.channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method != 'restoreMusicDirectory') {
          throw PlatformException(code: 'busy');
        }
        return response;
      });
      final adapter = IosMusicDirectory(session.library);
      await adapter.restore(session);
      expect(session.library.bindings, ['/original/Music']);
      final removed = session.library.roots.remove('s')!;
      await adapter.sourceRemoved(removed);
      expect(calls.last.method, 'forgetMusicDirectory');
      expect(calls.last.arguments, {'id': grant});
    },
  );
  test('other platforms never have their grants forgotten', () async {
    final session = Session();
    await IosMusicDirectory(session.library)
        .sourceRemoved(makeSource(ref: 'android-local-directory-v1:/Music'));
    expect(calls, isEmpty);
  });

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
      expect(calls.map((call) => call.method), [
        'retainMusicDirectories',
        'restoreMusicDirectory',
      ]);
      expect(calls.first.arguments, {
        'ids': [grant],
      });
      expect(calls.last.arguments, {'id': grant});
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
      expect(calls.single.method, 'retainMusicDirectories');
      expect(calls.single.arguments, {'ids': []});
    },
  );
}
