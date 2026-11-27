import 'dart:io';

import 'package:baka_music/download/native_download_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native ledger isolates long typed identities, stale events, delete/recreate and restart', () async {
    final directory = await Directory.systemTemp.createTemp(
      'baka-native-jobs-',
    );
    final ledger = NativeDownloadCoordinator('${directory.path}/jobs.sqlite');
    await ledger.send('open');
    await ledger.send('beginRestore');
    Map<String, Object?> input(Object id) => {
      'entity': {'providerId': 'org.example.music', 'kind': 'music', 'id': id},
      'artifactKind': 'audio',
      'request': {'requestedQuality': 'flac'},
      'track': {'id': id, 'title': 'Song'},
    };
    final long =
        (await ledger.send('enqueue', {
              'job': input('中文:${'x' * 3000}'),
            }))['job']
            as Map;
    expect(long['taskId'], matches(RegExp(r'^dl2_[0-9a-f]{32}$')));
    final integer =
        (await ledger.send('enqueue', {'job': input(7)}))['job'] as Map;
    final decimal =
        (await ledger.send('enqueue', {'job': input(7.0)}))['job'] as Map;
    final string =
        (await ledger.send('enqueue', {'job': input('7')}))['job'] as Map;
    expect(integer['taskId'], decimal['taskId']);
    expect(integer['taskId'], isNot(string['taskId']));
    await expectLater(
      ledger.send('next'),
      throwsA(
        isA<DownloadCoordinatorException>().having(
          (e) => e.code,
          'restore barrier',
          'restore_barrier',
        ),
      ),
    );
    await ledger.send('restore', {'ready': true});
    final claimed = (await ledger.send('next'))['job'] as Map;
    final cancelled =
        (await ledger.send('cancel', {
              'taskId': claimed['taskId'],
              'expectedRevision': claimed['revision'],
            }))['job']
            as Map;
    expect(cancelled['generation'], '2');
    final stale = await ledger.send('event', {
      'eventId': 'old-progress',
      'taskId': claimed['taskId'],
      'generation': claimed['generation'],
      'operationSeq': claimed['operationSeq'],
      'phase': 'transferring',
    });
    expect(stale['accepted'], false);
    await ledger.send('event', {
      'eventId': 'drained',
      'taskId': claimed['taskId'],
      'generation': claimed['generation'],
      'operationSeq': claimed['operationSeq'],
      'phase': 'drained',
    });
    final jobs = (await ledger.send('list'))['jobs'] as List;
    final current =
        jobs.singleWhere((e) => e['taskId'] == claimed['taskId']) as Map;
    await ledger.send('remove', {
      'taskId': current['taskId'],
      'expectedRevision': current['revision'],
    });
    final replacement =
        (await ledger.send('enqueue', {
              'job': input('中文:${'x' * 3000}'),
            }))['job']
            as Map;
    expect(replacement['taskId'], isNot(claimed['taskId']));
    await ledger.send('close');
    final reopened = NativeDownloadCoordinator('${directory.path}/jobs.sqlite');
    final restored = await reopened.send('open');
    expect(restored['restoreReady'], false);
    expect(restored['jobs'], hasLength(3));
    await reopened.send('close');
    await directory.delete(recursive: true);
  });
}
