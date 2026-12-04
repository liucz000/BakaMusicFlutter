import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Test-only transport observation, forwarding every command to real SQLite.
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:sqflite_common/src/internals.dart';
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Map<String, int>> _reference(Database db, List<String> ids) async {
  final counts = <String, int>{};
  for (var offset = 0; offset < ids.length; offset += 400) {
    final keys = ids
        .skip(offset)
        .take(400)
        .map((id) => jsonEncode(['music', id]))
        .toList();
    final rows = await db.query(
      'listening_stats',
      columns: ['track_key', 'play_count'],
      where:
          'provider_id = ? AND play_count > 0 AND track_key IN '
          '(${List.filled(keys.length, '?').join(',')})',
      whereArgs: [Track.localProviderId, ...keys],
    );
    for (final row in rows) {
      counts[(jsonDecode(row['track_key'] as String) as List)[1] as String] =
          (row['play_count'] as num).toInt();
    }
  }
  return counts;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('scoped counts preserve boundaries with bounded database transport', () async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    var calls = 0;
    final batchSizes = <int>[];
    databaseFactory = buildDatabaseFactory(
      invokeMethod: (method, [arguments]) {
        calls++;
        if (method == 'batch') {
          final operations = (arguments as Map)['operations'] as List;
          batchSizes.add(operations.length);
          for (final operation in operations) {
            expect(
              ((operation as Map)['arguments'] as List).length,
              lessThanOrEqualTo(401),
            );
          }
        }
        return databaseFactoryFfi.internalsInvokeMethod<Object?>(
          method,
          arguments,
        );
      },
    );
    final root = await Directory.systemTemp.createTemp('local-counts-perf-');
    await databaseFactory.setDatabasesPath(root.path);
    final library = await LibraryService.open();
    final db = (await LibraryDb.open()).database;
    addTearDown(() async {
      await db.close();
      await root.delete(recursive: true);
    });
    final seed = db.batch();
    for (final i in [0, 399, 400, 6399, 6400, 9999, 49999]) {
      seed.insert('listening_stats', {
        'provider_id': Track.localProviderId,
        'track_key': jsonEncode(['music', 'song-$i']),
        'track_json': '{}',
        'play_count': i + 1,
        'listened_ms': 0,
        'last_played_at': 0,
      });
    }
    await seed.commit(noResult: true);
    final ids = [for (var i = 0; i < 50000; i++) 'song-$i'];
    expect(await library.localPlayCounts(trackIds: []), isEmpty);
    for (final size in [1, 400, 401, 6400, 6401, 10000, 50000]) {
      final scope = ids.sublist(0, size);
      final expected = await _reference(db, scope);
      calls = 0;
      batchSizes.clear();
      final actual = await library.localPlayCounts(trackIds: scope);
      expect(actual, expected);
      debugPrint(
        'local counts $size IDs: $calls transport calls, batches=$batchSizes',
      );
      expect(calls, (size / 6400).ceil());
      expect(batchSizes, everyElement(inInclusiveRange(1, 16)));
    }
    for (final size in [1000, 10000, 50000]) {
      final scope = ids.sublist(0, size);
      await _reference(db, scope);
      await library.localPlayCounts(trackIds: scope);
      Future<int> measure(Future<Object?> Function() run) async {
        final times = <int>[];
        for (var i = 0; i < 5; i++) {
          final watch = Stopwatch()..start();
          await run();
          times.add(watch.elapsedMicroseconds);
        }
        times.sort();
        return times[times.length ~/ 2];
      }

      final before = await measure(() => _reference(db, scope));
      final after = await measure(
        () => library.localPlayCounts(trackIds: scope),
      );
      debugPrint(
        'local counts $size IDs median us: reference=$before candidate=$after',
      );
    }
    expect(await library.localPlayCounts(trackIds: ['song-400', 'song-400']), {
      'song-400': 401,
    });
  });
}
