import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> until(
  LocalImportController controller,
  LocalImportPhase phase,
) async {
  if (controller.phase == phase) return;
  final done = Completer<void>();
  void listener() {
    if (controller.phase == phase && !done.isCompleted) done.complete();
  }

  controller.addListener(listener);
  try {
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    controller.removeListener(listener);
  }
}

class _GatedLibrary extends Fake implements LocalLibraryService {
  _GatedLibrary(this.inner);
  final LocalLibraryService inner;
  Completer<void>? gate;
  final entered = Completer<void>();
  int steps = 0;
  @override
  Future<LocalDirectorySession> startDirectoryImport({
    required String source,
    required String directory,
  }) => inner.startDirectoryImport(source: source, directory: directory);
  @override
  Future<void> pauseDirectoryImport(LocalDirectorySession session) =>
      inner.pauseDirectoryImport(session);
  @override
  Future<void> resumeDirectoryImport(LocalDirectorySession session) =>
      inner.resumeDirectoryImport(session);
  @override
  Future<void> cancelDirectoryImport(LocalDirectorySession session) =>
      inner.cancelDirectoryImport(session);
  @override
  Future<void> releaseDirectoryImport(LocalDirectorySession session) =>
      inner.releaseDirectoryImport(session);
  @override
  Future<LocalDirectoryStep> stepDirectoryImport(
    LocalDirectorySession session, {
    required String sequence,
    int budget = 128,
  }) {
    steps++;
    return inner.stepDirectoryImport(
      session,
      sequence: sequence,
      budget: budget,
    );
  }

  @override
  Future<LocalScanProgress> progress(String source) async {
    final progress = await inner.progress(source);
    final wait = gate;
    if (wait != null) {
      if (!entered.isCompleted) entered.complete();
      await wait.future;
    }
    return progress;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('controller pauses, resumes, completes and cancels real native batches', () async {
    SharedPreferences.setMockInitialValues({});
    final temp = await Directory.systemTemp.createTemp(
      'baka-import-controller-',
    );
    final media = await Directory('${temp.path}/media').create();
    for (var i = 0; i < 6; i++) {
      await File('${media.path}/$i.flac').writeAsBytes(
        await File('rust/crates/baka-ffi/tests/tag_fixtures/tone.flac')
            .readAsBytes(),
      );
    }
    await File('${media.path}/cover.png').writeAsBytes([0]);
    final library = await LocalLibraryService.open(
      bridge: await RustBridge.ensureCore(),
      directory: temp.path,
    );
    final controller = LocalImportController(library, budget: 1);
    addTearDown(() async {
      await controller.shutdown();
      controller.dispose();
      await library.close();
      await temp.delete(recursive: true);
    });
    var source = await library.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef: 'fixture',
    );
    source = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: 'fixture',
      directory: media.path,
    );
    expect(
      () => LocalImportController(library, budget: 0),
      throwsArgumentError,
    );
    await expectLater(
      controller.start(source: source.id, directory: '${media.path}/wrong'),
      throwsA(isA<RustBridgeException>()),
    );
    expect(controller.phase, LocalImportPhase.error);
    final starting = controller.start(source: source.id, directory: root);
    final pausing = controller.pause();
    await starting;
    await pausing;
    expect(controller.phase, LocalImportPhase.paused);
    expect((await library.progress(source.id)).state, LocalScanState.paused);
    expect(controller.examined, 0);
    var requestedPause = false;
    Future<void>? midPause;
    void pauseAfterBatch() {
      if (!requestedPause &&
          controller.phase == LocalImportPhase.running &&
          controller.examined > 0) {
        requestedPause = true;
        midPause = controller.pause();
      }
    }

    controller.addListener(pauseAfterBatch);
    await controller.resume();
    await until(controller, LocalImportPhase.paused);
    await midPause;
    controller.removeListener(pauseAfterBatch);
    expect(controller.examined, 1);
    await controller.resume();
    await until(controller, LocalImportPhase.complete);
    expect(controller.examined, 7);
    expect(controller.skipped, 1);
    expect(controller.imported, 6);
    expect((await library.page(source.id)).length, 6);
    await controller.start(source: source.id, directory: root);
    await controller.cancel();
    expect(controller.phase, LocalImportPhase.cancelled);
    expect((await library.progress(source.id)).state, LocalScanState.cancelled);
    expect(
      (await library.page(source.id)).every((asset) => asset.available),
      isTrue,
    );
    await controller.start(source: source.id, directory: root);
    await controller.shutdown();
    await controller.shutdown();
    expect(controller.phase, LocalImportPhase.cancelled);
    await expectLater(controller.resume(), throwsStateError);
    await expectLater(
      controller.start(source: source.id, directory: root),
      throwsStateError,
    );
    // Native iterator was released, so a new owner-facing session can start.
    final next = await library.startDirectoryImport(
      source: source.id,
      directory: root,
    );
    await library.cancelDirectoryImport(next);
    await library.releaseDirectoryImport(next);
    // A pending resume must not restart enumeration after synchronous disposal.
    final gated = _GatedLibrary(library);
    final disposed = LocalImportController(gated, budget: 1);
    final opening = disposed.start(source: source.id, directory: root);
    final paused = disposed.pause();
    await opening;
    await paused;
    gated.gate = Completer<void>();
    final resuming = disposed.resume();
    final rejected = expectLater(resuming, throwsStateError);
    await gated.entered.future;
    disposed.dispose();
    gated.gate!.complete();
    gated.gate = null;
    await rejected;
    expect(gated.steps, 0);
    expect((await library.progress(source.id)).state, LocalScanState.paused);
    await disposed.shutdown();
    expect(disposed.hasSession, isFalse);

    // Closing before an accepted start reaches the queue must not create a scan.
    final closing = LocalImportController(library);
    final beforeClose = (await library.progress(source.id)).generation;
    final startAfterClose = closing.start(source: source.id, directory: root);
    final denied = expectLater(startAfterClose, throwsStateError);
    await closing.shutdown();
    await denied;
    expect((await library.progress(source.id)).generation, beforeClose);
    closing.dispose();
  });
  test('tags become searchable before playback; enrichment pauses and cancels', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = await Directory.systemTemp.createTemp('baka-tag-index-');
    final media = await Directory('${storage.path}/original').create();
    final file = File('${media.path}/original.wav');
    await file.writeAsBytes(_taggedWav('Before playback'));
    await File('${media.path}/broken.flac').writeAsBytes([0]);
    final library = await LocalLibraryService.open(
      bridge: await RustBridge.ensureCore(),
      directory: storage.path,
    );
    final controller = LocalImportController(library);
    addTearDown(() async {
      await controller.shutdown();
      controller.dispose();
      await library.close();
      await storage.delete(recursive: true);
    });
    var source = await library.registerSource(
      label: 'Music',
      kind: LocalSourceKind.directory,
      grantRef: 'fixture',
    );
    source = await library.setSourceAvailability(
      source: source.id,
      generation: source.generation,
      availability: LocalSourceAvailability.available,
    );
    final root = await library.bindDirectoryImport(
      source: source.id,
      generation: source.generation,
      grantRef: 'fixture',
      directory: media.path,
    );
    Future<void>? pause;
    void pauseAtTags() {
      if (controller.enriching && pause == null) pause = controller.pause();
    }

    controller.addListener(pauseAtTags);
    await controller.start(source: source.id, directory: root);
    await until(controller, LocalImportPhase.paused);
    await pause;
    controller.removeListener(pauseAtTags);
    expect(controller.enriching, isTrue);
    expect(controller.imported, 1);
    expect((await library.page(source.id)).length, 1);
    expect(
      (await library.metadataPage(source.id)).every((e) => e.metadata == null),
      isTrue,
    );
    // Enumeration is durable while the controller pauses the tag stage.
    expect((await library.progress(source.id)).state, LocalScanState.complete);
    await controller.resume();
    await until(controller, LocalImportPhase.complete);
    final found = await library.searchMetadata(source.id, 'Before playback');
    expect(found.single.metadata!.title, 'Before playback');
    expect((await library.artistsPage(source.id)).length, 1);
    expect(
      (await library.albumGroupsPage(source.id))
          .where((album) => album.displayAlbum == 'Original Album')
          .single
          .trackCount,
      1,
    );
    expect(await file.readAsBytes(), _taggedWav('Before playback'));
    final revision = found.single.asset.metadataRevision;
    await controller.start(source: source.id, directory: root);
    await until(controller, LocalImportPhase.complete);
    expect(
      (await library.searchMetadata(
        source.id,
        'Before playback',
      )).single.asset.metadataRevision,
      revision,
    );
    // A cancelled tag stage preserves existing indexed tags and original audio.
    pause = null;
    controller.addListener(pauseAtTags);
    await controller.start(source: source.id, directory: root);
    await until(controller, LocalImportPhase.paused);
    await pause;
    controller.removeListener(pauseAtTags);
    await controller.cancel();
    expect(controller.phase, LocalImportPhase.cancelled);
    expect(controller.hasSession, isFalse);
    expect(
      (await library.searchMetadata(source.id, 'Before playback')).length,
      1,
    );
    expect(
      (await Directory(storage.path).list().toList()).whereType<File>().every(
        (f) => !f.path.endsWith('.wav'),
      ),
      isTrue,
    );
  });
}

List<int> _taggedWav(String title) {
  List<int> number(int value, int bytes) {
    final data = ByteData(bytes);
    if (bytes == 4) {
      data.setUint32(0, value, Endian.little);
    } else {
      data.setUint16(0, value, Endian.little);
    }
    return data.buffer.asUint8List();
  }

  List<int> chunk(String key, List<int> data) => [
    ...ascii.encode(key),
    ...number(data.length, 4),
    ...data,
    if (data.length.isOdd) 0,
  ];
  final format = [
    ...number(1, 2),
    ...number(1, 2),
    ...number(8000, 4),
    ...number(16000, 4),
    ...number(2, 2),
    ...number(16, 2),
  ];
  final info = [
    ...ascii.encode('INFO'),
    ...chunk('INAM', [...utf8.encode(title), 0]),
    ...chunk('IART', [...utf8.encode('Local Artist'), 0]),
    ...chunk('IPRD', [...utf8.encode('Original Album'), 0]),
  ];
  final body = [
    ...ascii.encode('WAVE'),
    ...chunk('fmt ', format),
    ...chunk('LIST', info),
    ...chunk('data', List<int>.filled(16000, 0)),
  ];
  return [...ascii.encode('RIFF'), ...number(body.length, 4), ...body];
}
