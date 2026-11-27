import 'dart:convert';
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

  test('committed native checkpoint retires owned receipts and retains tagged audio', () async {
    final directory = await Directory.systemTemp.createTemp('baka-checkpoint-');
    final ledger = NativeDownloadCoordinator('${directory.path}/jobs.sqlite');
    await ledger.send('open');
    addTearDown(() async {
      await ledger.send('beginRestore');
      await ledger.send('restore', {'ready': true});
      await ledger.send('close');
      await directory.delete(recursive: true);
    });
    final requested = File('${directory.path}/original title');
    final result = File('${directory.path}/original title (1).flac');
    await ledger.send('enqueue', {
      'job': {
        'entity': {
          'providerId': 'org.example.music',
          'kind': 'music',
          'id': 'checkpoint',
        },
        'artifactKind': 'audio',
        'request': {'filePath': requested.absolute.path},
        'track': {'title': 'Song'},
      },
    });
    await ledger.send('restore', {'ready': true});
    final claimed = (await ledger.send('next'))['job'] as Map;
    final artifacts = await _OwnedPublication.create(
      requested,
      result,
      claimed['taskId'] as String,
    );
    // Synthetic tagged bytes deliberately differ from the publication digest.
    // This verifies ownership cleanup through real FFI, not audio playback.
    await result.writeAsString('tagged audio with corrected format');
    final lyrics = File('${directory.path}/original title (1).lrc');
    final userJson = File('${directory.path}/metadata.json');
    await lyrics.writeAsString('[00:01]lyrics');
    await userJson.writeAsString('{"user":"metadata"}');
    final stale = await ledger.send('event', {
      'eventId': 'stale-checkpoint',
      'taskId': claimed['taskId'],
      'generation': '0',
      'operationSeq': claimed['operationSeq'],
      'phase': 'postprocessing',
      'patch': {'filePath': result.absolute.path, 'transferComplete': true},
    });
    expect(stale['accepted'], false);
    expect(await artifacts.receipt.exists(), true);
    final accepted = await ledger.send('event', {
      'eventId': 'accepted-checkpoint',
      'taskId': claimed['taskId'],
      'generation': claimed['generation'],
      'operationSeq': claimed['operationSeq'],
      'phase': 'postprocessing',
      'patch': {'filePath': result.absolute.path, 'transferComplete': true},
    });
    expect(accepted['accepted'], true);
    expect((accepted['job'] as Map)['transferComplete'], true);
    expect(await artifacts.part.exists(), false);
    expect(await artifacts.receipt.exists(), false);
    expect(await result.readAsString(), 'tagged audio with corrected format');
    expect(await lyrics.readAsString(), '[00:01]lyrics');
    expect(await userJson.readAsString(), '{"user":"metadata"}');
    await ledger.send('event', {
      'eventId': 'completed-checkpoint',
      'taskId': claimed['taskId'],
      'generation': claimed['generation'],
      'operationSeq': claimed['operationSeq'],
      'phase': 'completed',
    });
    final restored = (await ledger.send('list'))['jobs'] as List;
    expect((restored.single as Map)['phase'], 'completed');
  });

  test(
    'native discard waits for drain and cancel preserves resumable data',
    () async {
      final directory = await Directory.systemTemp.createTemp('baka-discard-');
      final ledger = NativeDownloadCoordinator('${directory.path}/jobs.sqlite');
      await ledger.send('open');
      addTearDown(() async {
        await ledger.send('beginRestore');
        await ledger.send('restore', {'ready': true});
        await ledger.send('close');
        await directory.delete(recursive: true);
      });
      final audio = File('${directory.path}/audio.mp3');
      await ledger.send('enqueue', {
        'job': {
          'entity': {
            'providerId': 'org.example.music',
            'kind': 'music',
            'id': 'discard',
          },
          'artifactKind': 'audio',
          'request': {'filePath': audio.absolute.path},
          'track': {'title': 'Song'},
        },
      });
      await ledger.send('restore', {'ready': true});
      final claimed = (await ledger.send('next'))['job'] as Map;
      final artifacts = await _OwnedPublication.create(
        audio,
        audio,
        claimed['taskId'] as String,
      );
      await audio.writeAsString('preserve published audio');
      Future<void> expectBlocked(Map job, String code) => expectLater(
        ledger.send('discardPartials', {
          'taskId': job['taskId'],
          'expectedRevision': job['revision'],
        }),
        throwsA(
          isA<DownloadCoordinatorException>().having(
            (error) => error.code,
            'native refusal',
            code,
          ),
        ),
      );
      await expectBlocked(claimed, 'workers_active');
      final cancelled =
          (await ledger.send('cancel', {
                'taskId': claimed['taskId'],
                'expectedRevision': claimed['revision'],
              }))['job']
              as Map;
      await expectBlocked(cancelled, 'workers_active');
      expect(await artifacts.part.readAsString(), 'residual partial');
      expect(await artifacts.receipt.exists(), true);
      final drained =
          (await ledger.send('event', {
                'eventId': 'discard-drained',
                'taskId': claimed['taskId'],
                'generation': claimed['generation'],
                'operationSeq': claimed['operationSeq'],
                'phase': 'drained',
              }))['job']
              as Map;
      expect(await artifacts.part.exists(), true);
      expect(await artifacts.receipt.exists(), true);
      await expectBlocked(cancelled, 'revision_conflict');
      final discarded = await ledger.send('discardPartials', {
        'taskId': drained['taskId'],
        'expectedRevision': drained['revision'],
      });
      expect(discarded['job'], drained);
      expect(await artifacts.part.exists(), false);
      expect(await artifacts.receipt.exists(), false);
      expect(await audio.readAsString(), 'preserve published audio');
      await ledger.send('remove', {
        'taskId': drained['taskId'],
        'expectedRevision': drained['revision'],
      });
      expect((await ledger.send('list'))['jobs'], isEmpty);
      expect(await audio.readAsString(), 'preserve published audio');
    },
  );
}

class _OwnedPublication {
  _OwnedPublication(this.part, this.receipt);

  final File part;
  final File receipt;

  static Future<_OwnedPublication> create(
    File destination,
    File result,
    String taskId,
  ) async {
    final name = destination.uri.pathSegments.last;
    final part = File('${destination.parent.path}/.$name.$taskId.part');
    final receipt = File('${part.path}.publication.json');
    await part.writeAsString('residual partial');
    await receipt.writeAsString(
      jsonEncode({
        'version': 1,
        'owner': '$taskId:representation',
        'destination': destination.absolute.path,
        'result': result.absolute.path,
        'size': 4,
        'digest': 'obsolete before tags',
        'published': true,
      }),
    );
    return _OwnedPublication(part, receipt);
  }
}
