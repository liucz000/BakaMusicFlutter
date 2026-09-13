import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/services/external_document_inbox.dart';

void main() {
  test(
    'external documents parse metadata and unsupported platforms stay idle',
    () async {
      final document = ExternalDocument.fromMap({
        'name': 'backup.json',
        'path': 'C:/missing/backup.json',
      });
      expect(document.name, 'backup.json');
      expect(document.path, 'C:/missing/backup.json');
      expect(document.error, isNull);
      expect(document.isReadable, isFalse);

      final inbox = ExternalDocumentInbox(platform: TargetPlatform.android);
      expect(inbox.isSupported, isFalse);
      await inbox.initialize();
      expect(inbox.takePending(), isEmpty);
      await inbox.dispose();
    },
  );

  test('error records are retained as unreadable documents', () {
    final document = ExternalDocument.fromMap({
      'name': 'broken.js',
      'error': 'read failed',
    });
    expect(document.error, 'read failed');
    expect(document.isReadable, isFalse);
  });
}
