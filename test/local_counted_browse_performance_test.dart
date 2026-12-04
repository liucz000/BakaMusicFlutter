import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Reconstruct the original public-API path, including the first full sorted
// index, scoped SQLite counts, and the final native count-sorted index.
Future<Map<String, dynamic>> _reference(
  LocalLibraryService library,
  LibraryService statistics,
  Map<String, Object?> scope,
) async {
  final preflight = await library.browseIndex({...scope, 'sort': 'sizeDesc'});
  final ids = [
    for (final entry in preflight['entries'] as List)
      entry['trackId'] as String,
  ];
  final counts = await statistics.localPlayCounts(trackIds: ids);
  return library.browseIndex({...scope, 'playCounts': counts});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'counted browsing matches the original pipeline with less bridge payload',
    () async {
      SharedPreferences.setMockInitialValues({});
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'counted-browse-perf-',
      );
      await databaseFactory.setDatabasesPath(directory.path);
      final bridge = await RustBridge.ensureCore();
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: directory.path,
      );
      final statistics = await LibraryService.open();
      final db = (await LibraryDb.open()).database;
      addTearDown(() async {
        await library.close();
        await db.close();
        await directory.delete(recursive: true);
      });
      for (final count in [1000, 10000]) {
        final source = await library.createSource();
        final generation = await library.startScan(source);
        for (
          var offset = 0, sequence = 0;
          offset < count;
          offset += 256, sequence++
        ) {
          final end = (offset + 256).clamp(0, count);
          await library.commitBatch(
            source: source,
            generation: generation,
            sequence: '$sequence',
            complete: end == count,
            observations: [
              for (var i = offset; i < end; i++)
                LocalObservation(locator: 'song-$i.flac', size: count - i),
            ],
          );
        }
        final scope = <String, Object?>{
          'source': source,
          'sort': 'playCountDesc',
        };
        final full = await library.browseIndex({...scope, 'sort': 'sizeDesc'});
        final entries = full['entries'] as List;
        final seed = db.batch();
        for (var i = 0; i < entries.length; i++) {
          seed.insert('listening_stats', {
            'provider_id': Track.localProviderId,
            'track_key': jsonEncode(['music', entries[i]['trackId']]),
            'track_json': '{}',
            'play_count': (i * 37) % 100,
            'listened_ms': 0,
            'last_played_at': 0,
          });
        }
        await seed.commit(noResult: true);
        final expected = await _reference(library, statistics, scope);
        expect((expected['entries'] as List).length, count);
        final baselineOnly =
            Platform.environment['COUNTED_BROWSE_BASELINE_ONLY'] == '1';
        if (!baselineOnly) {
          // The native database permits one owner at a time. Temporarily hand
          // ownership to a raw action caller to inspect the transport payload.
          await library.close();
          final response = await bridge.callEntry('', '__localLibrary', [
            {
              'version': 1,
              'command': {'op': 'open', 'directory': directory.path},
            },
          ]) as Map;
          final handle = response['handle'] as String;
          late final List compact;
          try {
            compact = await bridge.callEntry('', '__localLibrary', [
              {
                'version': 1,
                'command': {
                  'op': 'execute',
                  'handle': handle,
                  'action': {'op': 'browseTrackIds', 'scope': scope},
                },
              },
            ]) as List;
          } finally {
            await bridge.callEntry('', '__localLibrary', [
              {
                'version': 1,
                'command': {'op': 'close', 'handle': handle},
              },
            ]);
            library = await LocalLibraryService.open(
              bridge: bridge,
              directory: directory.path,
            );
          }
          expect(
            compact.toSet(),
            entries.map((entry) => entry['trackId']).toSet(),
          );
          final fullBytes = utf8.encode(jsonEncode(full)).length;
          final compactBytes = utf8.encode(jsonEncode(compact)).length;
          expect(compactBytes, lessThan(fullBytes));
          debugPrint(
            'COUNTED_BROWSE n=$count preflight_json_bytes '
            'reference=$fullBytes compact=$compactBytes',
          );
          expect(await library.browseIndex(scope), expected);
        }
        final samples = [<int>[], <int>[]];
        for (var sample = 0; sample < 9; sample++) {
          for (var slot = 0; slot < (baselineOnly ? 1 : 2); slot++) {
            final variant = baselineOnly ? 0 : (sample + slot) % 2;
            final watch = Stopwatch()..start();
            final result = variant == 0
                ? await _reference(library, statistics, scope)
                : await library.browseIndex(scope);
            watch.stop();
            expect(result, expected);
            if (sample >= 2) samples[variant].add(watch.elapsedMicroseconds);
          }
        }
        for (final times in samples) {
          times.sort();
        }
        debugPrint(
          'COUNTED_BROWSE n=$count median_us reference=${samples[0][3]} '
          'candidate=${baselineOnly ? 'not-run' : samples[1][3]}',
        );
      }
    },
    // Native/SQLite host CPU and JSON work; this does not measure phone frames,
    // release-build latency, native peak memory or power consumption.
    skip: Platform.environment['COUNTED_BROWSE_BENCHMARK'] != '1',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
