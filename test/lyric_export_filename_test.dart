import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LRC export preserves its extension in the Android document picker', () {
    final source = File('lib/widgets/track_actions.dart').readAsStringSync();
    final action = source
        .split("case 'lrc':")
        .last
        .split("case 'share':")
        .first;

    expect(action, contains("'\$name.lrc'"));
    expect(action, contains("mimeType: 'application/octet-stream'"));
    expect(action, isNot(contains("mimeType: 'text/plain'")));
    // Export the native-produced LRC, without converting or altering lyrics.
    expect(action, contains('final lrc = lyric.downloadLrc;'));
    expect(action, contains('BackupFileService.save('));
  });
}
