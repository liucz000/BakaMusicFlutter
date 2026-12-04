import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_music_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttp extends HttpOverrides {}

Future<void> complete(LocalMusicSession session) async {
  for (var i = 0; i < 500; i++) {
    if (session.importer.phase == LocalImportPhase.complete) return;
    if (session.importer.phase == LocalImportPhase.error) {
      throw session.importer.error!;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('fixture_import_timeout');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'source removal and missing cleanup keep queue and original files intact',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'baka-maintenance-',
      );
      final bridge = await RustBridge.ensureCore();
      final session = await LocalMusicSession.open(
        bridge: bridge,
        directory: directory.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await directory.delete(recursive: true);
      });
      final original = File('${directory.path}/keep.flac');
      await original.writeAsString('unchanged');
      final source = await session.library.createSource();
      var generation = await session.library.startScan(source);
      await session.library.commitBatch(
        source: source,
        generation: generation,
        sequence: '0',
        observations: const [
          LocalObservation(locator: 'keep.flac', size: 9),
          LocalObservation(locator: 'gone.flac', size: 9),
        ],
        complete: true,
      );
      generation = await session.library.startScan(source);
      await session.library.commitBatch(
        source: source,
        generation: generation,
        sequence: '0',
        observations: const [LocalObservation(locator: 'keep.flac', size: 9)],
        complete: true,
      );
      await session.selectSource(source);
      final before = session.revision;
      final queue = bridge.playbackQueue({'command': 'snapshot'});
      expect(await session.library.missingCount(source), 1);
      expect(await session.manageSource(source, remove: false), 1);
      expect(session.selected!.generation, isNot(generation));
      expect(await session.library.missingCount(source), 0);
      expect((await session.library.page(source)).length, 1);
      expect(await session.manageSource(source, remove: true), 1);
      expect(session.selected, isNull);
      expect(session.revision, greaterThan(before));
      expect(await session.library.sourcePage(), isEmpty);
      expect(await original.readAsString(), 'unchanged');
      expect(bridge.playbackQueue({'command': 'snapshot'}), queue);
    },
  );
  test('availability refresh keeps selection and queue while notifying source views', () async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp('baka-source-refresh-');
    final bridge = await RustBridge.ensureCore();
    final session = await LocalMusicSession.open(
      bridge: bridge,
      directory: temp.path,
    );
    addTearDown(() async {
      await session.close();
      session.dispose();
      await temp.delete(recursive: true);
    });
    final original = await session.library.registerSource(
      label: 'Original.wav',
      kind: LocalSourceKind.documentTree,
      grantRef: 'original-reference',
    );
    final other = await session.library.registerSource(
      label: 'Other',
      kind: LocalSourceKind.documentTree,
      grantRef: 'other-reference',
    );
    await session.selectSource(original.id);
    final before = session.revision;
    final queue = bridge.playbackQueue({'command': 'snapshot'});
    final scanPhase = session.importer.phase;
    var notifications = 0;
    session.addListener(() => notifications++);
    await session.library.setSourceAvailability(
      source: original.id,
      generation: original.generation,
      availability: LocalSourceAvailability.permissionRequired,
    );
    await session.refreshSource(original.id);
    expect(session.selected!.id, original.id);
    expect(
      session.selected!.availability,
      LocalSourceAvailability.permissionRequired,
    );
    expect(session.revision, before + 1);
    expect(notifications, 1);
    await session.refreshSource(other.id);
    expect(session.selected!.id, original.id);
    expect(notifications, 2);
    expect(session.importer.phase, scanPhase);
    expect(bridge.playbackQueue({'command': 'snapshot'}), queue);
    await session.close();
    await session.refreshSource(original.id);
    expect(notifications, 2);
  });
  test(
    'session owns selection import resolver and close without queue changes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final temp = await Directory.systemTemp.createTemp('baka-local-session-');
      final first = await Directory('${temp.path}/first').create();
      final second = await Directory('${temp.path}/second').create();
      final audio = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
      ).readAsBytes();
      await File('${first.path}/one.flac').writeAsBytes(audio);
      await File('${second.path}/two.wav').writeAsBytes(audio);
      final bridge = await RustBridge.ensureCore();
      bridge.playbackQueue({
        'command': 'replace',
        'index': 0,
        'tracks': [
          {
            'providerId': '__local_library__',
            'kind': 'music',
            'id': 'existing',
            'title': 'Existing',
          },
        ],
      });
      final queue = bridge.playbackQueue({'command': 'snapshot'});
      var session = await LocalMusicSession.open(
        bridge: bridge,
        directory: temp.path,
      );
      addTearDown(() async {
        await session.close();
        session.dispose();
        await temp.delete(recursive: true);
      });
      expect(() => session.dispose(), throwsStateError);
      expect(session.selected, isNull);
      await session.importDirectory(
        label: 'First',
        grantRef: 'first-key',
        directory: first.path,
      );
      await complete(session);
      final sourceId = session.selected!.id;
      final firstRevision = session.revision;
      final asset = (await session.library.page(sourceId)).single;
      final source = await session.resolver.resolve(
        LocalMediaResolver.track(asset, title: 'One'),
      );
      final uri = Uri.parse(source.url);
      if (uri.scheme == 'file') {
        expect(await File.fromUri(uri).readAsBytes(), audio);
      } else {
        final client = _RealHttp().createHttpClient(null)
          ..findProxy = (_) => 'DIRECT';
        try {
          final request = await client.getUrl(uri);
          request.headers.set('Range', 'bytes=0-43');
          final response = await request.close();
          expect(response.statusCode, HttpStatus.partialContent);
          final header = await response.fold<List<int>>(
            [],
            (bytes, chunk) => bytes..addAll(chunk),
          );
          expect(header.length, 44);
          expect(header, audio.take(44));
        } finally {
          client.close(force: true);
        }
      }
      await LocalMediaResolver.releasePlaybackLease(source.playbackLease);
      expect(session.importer.hasSession, isFalse);
      expect(session.busy, isFalse);
      await expectLater(
        session.importDirectory(
          label: 'Bad',
          grantRef: 'bad-key',
          directory: '${temp.path}/missing',
        ),
        throwsA(isA<RustBridgeException>()),
      );
      expect(session.selected!.id, sourceId);
      expect(session.error, isNotNull);
      expect(session.busy, isFalse);
      await session.importDirectory(
        label: 'Second',
        grantRef: 'second-key',
        directory: second.path,
      );
      await complete(session);
      expect(session.selected!.id, isNot(sourceId));
      expect(session.revision, greaterThan(firstRevision));
      expect(session.error, isNull);
      expect(session.showImportProgress, isTrue);
      await session.selectSource(sourceId);
      expect(session.showImportProgress, isFalse);
      expect(session.selected!.id, sourceId);
      final closing = session.close();
      await expectLater(session.selectSource(sourceId), throwsStateError);
      await closing;
      await session.close();
      session.dispose();
      session = await LocalMusicSession.open(
        bridge: bridge,
        directory: temp.path,
      );
      await session.selectSource(sourceId);
      expect((await session.library.page(sourceId)).single.id, asset.id);
      await expectLater(
        session.resolver.resolve(LocalMediaResolver.track(asset, title: 'One')),
        throwsA(isA<RustBridgeException>()),
      );
      // Reacquiring an explicit binding is required after owner restart.
      await session.importDirectory(
        label: 'First',
        grantRef: 'first-key',
        directory: first.path,
      );
      await complete(session);
      expect(
        (await session.library.page(sourceId)).single.trackId,
        asset.trackId,
      );
      final queued = session.importDirectory(
        label: 'Second',
        grantRef: 'second-key',
        directory: second.path,
      );
      final rejected = expectLater(queued, throwsStateError);
      await session.close();
      await rejected;
      expect(bridge.playbackQueue({'command': 'snapshot'}), queue);
    },
  );
}
