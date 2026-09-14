import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/download/ios_background_download.dart';
import 'package:baka_music/download/download_service.dart';

void main() {
  test('background download event preserves task generation and progress', () {
    final event = IosBackgroundDownloadEvent.fromMap({
      'kind': 'progress',
      'taskId': 'qq:123',
      'generation': 7,
      'receivedBytes': 128,
      'totalBytes': 512,
      'errorCode': -1005,
      'errorDomain': 'NSURLErrorDomain',
    });
    expect(event.kind, 'progress');
    expect(event.taskId, 'qq:123');
    expect(event.generation, 7);
    expect(event.receivedBytes, 128);
    expect(event.totalBytes, 512);
    expect(event.errorCode, -1005);
    expect(event.errorDomain, 'NSURLErrorDomain');
  });

  test('background download event tolerates missing optional fields', () {
    final event = IosBackgroundDownloadEvent.fromMap({'kind': 'cancelled'});
    expect(event.kind, 'cancelled');
    expect(event.taskId, isEmpty);
    expect(event.generation, isNull);
    expect(event.error, isNull);
    expect(event.errorCode, isNull);
  });

  test(
    'transient iOS URLSession errors are limited to known network codes',
    () {
      expect(isTransientIosDownloadError(-1005), isTrue);
      expect(isTransientIosDownloadError(-1009), isTrue);
      expect(isTransientIosDownloadError(-1200), isFalse);
      expect(isTransientIosDownloadError(null), isFalse);
    },
  );

  test(
    'coordinator maps progress and completion without native loading',
    () async {
      final calls = <Map<String, Object?>>[];
      final coordinator = IosBackgroundDownloadCoordinator(
        transition:
            ({
              required phase,
              required generation,
              required event,
              eventGeneration,
              error,
            }) async {
              calls.add({
                'phase': phase,
                'generation': generation,
                'event': event,
                'eventGeneration': eventGeneration,
                'error': error,
              });
              return {
                'phase': event == 'transfer_started'
                    ? 'transferring'
                    : 'postprocessing',
                'generation': generation,
                'accepted': true,
              };
            },
      );
      final progress = await coordinator.accept(
        phase: 'resolving',
        generation: 4,
        event: const IosBackgroundDownloadEvent(
          kind: 'progress',
          taskId: 'task',
          generation: 4,
        ),
      );
      final completed = await coordinator.accept(
        phase: 'transferring',
        generation: 4,
        event: const IosBackgroundDownloadEvent(
          kind: 'completed',
          taskId: 'task',
          generation: 4,
        ),
      );
      expect(progress['phase'], 'transferring');
      expect(completed['phase'], 'postprocessing');
      expect(calls.map((call) => call['event']), [
        'transfer_started',
        'transfer_finished',
      ]);
    },
  );

  test(
    'coordinator drops stale callbacks before invoking native transition',
    () async {
      var invoked = false;
      final coordinator = IosBackgroundDownloadCoordinator(
        transition:
            ({
              required phase,
              required generation,
              required event,
              eventGeneration,
              error,
            }) async {
              invoked = true;
              return const {};
            },
      );
      final result = await coordinator.accept(
        phase: 'transferring',
        generation: 8,
        event: const IosBackgroundDownloadEvent(
          kind: 'failed',
          taskId: 'task',
          generation: 7,
          error: 'old callback',
        ),
      );
      expect(result['accepted'], false);
      expect(result['reason'], 'stale_generation');
      expect(invoked, false);
    },
  );
}
