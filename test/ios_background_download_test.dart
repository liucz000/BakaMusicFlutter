import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/download/ios_background_download.dart';

void main() {
  test('background download event preserves task generation and progress', () {
    final event = IosBackgroundDownloadEvent.fromMap({
      'kind': 'progress',
      'taskId': 'qq:123',
      'generation': 7,
      'receivedBytes': 128,
      'totalBytes': 512,
    });
    expect(event.kind, 'progress');
    expect(event.taskId, 'qq:123');
    expect(event.generation, 7);
    expect(event.receivedBytes, 128);
    expect(event.totalBytes, 512);
  });

  test('background download event tolerates missing optional fields', () {
    final event = IosBackgroundDownloadEvent.fromMap({'kind': 'cancelled'});
    expect(event.kind, 'cancelled');
    expect(event.taskId, isEmpty);
    expect(event.generation, isNull);
    expect(event.error, isNull);
  });
}
