import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tree = 'content://provider/tree/opaque%2Froot';
  test(
    'real tree facade keeps one source, native counters and stale generations',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-tree-facade-',
      );
      final service = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final source = await service.startDocumentTree(uri: tree, label: 'Music');
      expect(source.kind, LocalSourceKind.documentTree);
      expect(source.grantRef, 'android-document-tree-v1:$tree');
      expect(source.availability, LocalSourceAvailability.available);
      final step = await service.commitDocumentTreeBatch(
        source: source.id,
        generation: source.generation,
        sequence: '0',
        entries: const [],
        complete: true,
      );
      expect(step.complete, isTrue);
      expect(step.enriching, isFalse);
      expect(step.imported, 0);
      expect(step.nextSequence, '1');
      final replay = await service.commitDocumentTreeBatch(
        source: source.id,
        generation: source.generation,
        sequence: '0',
        entries: const [],
        complete: true,
      );
      expect(replay.nextSequence, '1');
      final again = await service.startDocumentTree(uri: tree, label: 'Music');
      expect(again.id, source.id);
      expect(again.generation, isNot(source.generation));
      expect(await service.sourcePage(), hasLength(1));
      await expectLater(
        service.commitDocumentTreeBatch(
          source: source.id,
          generation: source.generation,
          sequence: '0',
          entries: const [],
          complete: true,
        ),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'error',
            'local_library_document_tree_stale',
          ),
        ),
      );
    },
  );

  test(
    'real tree facade validates scope before duplicating platform descriptors',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-tree-scope-',
      );
      final service = await LocalLibraryService.open(
        bridge: await RustBridge.ensureCore(),
        directory: directory.path,
      );
      addTearDown(() async {
        await service.close();
        await directory.delete(recursive: true);
      });
      final source = await service.startDocumentTree(uri: tree, label: 'Music');
      await expectLater(
        service.commitDocumentTreeBatch(
          source: source.id,
          generation: source.generation,
          sequence: '0',
          entries: const [
            LocalDocumentTreeEntry(
              uri: 'content://other/tree/opaque%2Froot/document/one',
              name: 'One.wav',
              parentUri: '$tree/document/root',
              relativeDirectory: '',
              fd: -1,
            ),
          ],
          complete: true,
        ),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'error',
            'local_library_document_tree_invalid_batch',
          ),
        ),
      );
      expect((await service.progress(source.id)).nextSequence, '0');
      await expectLater(
        service.commitDocumentTreeBatch(
          source: source.id,
          generation: source.generation,
          sequence: '0',
          entries: const [
            LocalDocumentTreeEntry(
              uri: '$tree/document/one',
              name: 'One.wav',
              parentUri: '$tree/document/root',
              relativeDirectory: '',
              fd: -1,
            ),
          ],
          complete: true,
        ),
        throwsA(
          isA<RustBridgeException>().having(
            (e) => e.message,
            'error',
            'local_library_document_invalid_fd',
          ),
        ),
      );
      expect((await service.progress(source.id)).nextSequence, '0');
      expect(await service.page(source.id), isEmpty);
    },
  );
}
