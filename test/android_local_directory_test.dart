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
  }) async {
    expect(grantRef, '${AndroidLocalDirectory.prefix}$directory');
    imports.add(directory);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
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
