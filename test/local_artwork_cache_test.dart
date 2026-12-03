import 'dart:async';

import 'package:baka_music/services/local_artwork_cache.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_artwork_test.dart' show entry;

class _Library extends Fake implements LocalLibraryService {
  final reads = <String, int>{};
  Future<String?> Function(String id)? load;

  @override
  Future<String?> resolveArtwork(String id) {
    reads.update(id, (n) => n + 1, ifAbsent: () => 1);
    return load?.call(id) ?? Future.value('file:///cache/$id.png');
  }
}

void main() {
  test(
    'completed results are evicted after browsing a large catalog',
    () async {
      final library = _Library();
      for (var i = 0; i < 2048; i++) {
        await LocalArtworkCache.resolve(library, entry('$i').asset);
      }
      for (
        var i = 2048 - LocalArtworkCache.completedEntryLimit;
        i < 2048;
        i++
      ) {
        final result = LocalArtworkCache.resolve(library, entry('$i').asset);
        expect(result, isA<SynchronousFuture<String?>>());
        await result;
        expect(library.reads['$i'], 1);
      }
      // Revisited old entries must not remain permanently retained.
      await LocalArtworkCache.resolve(library, entry('0').asset);
      expect(library.reads['0'], 2);
      debugPrint(
        '2048 distinct completed covers: oldest entry reread '
        '${library.reads['0']! - 1} time(s)',
      );
    },
  );

  test(
    'completed hits promote recency and null results stay synchronous',
    () async {
      final library = _Library()..load = (_) async => null;
      for (var i = 0; i < LocalArtworkCache.completedEntryLimit; i++) {
        await LocalArtworkCache.resolve(library, entry('$i').asset);
      }
      final hit = LocalArtworkCache.resolve(library, entry('0').asset);
      expect(hit, isA<SynchronousFuture<String?>>());
      expect(await hit, isNull);
      await LocalArtworkCache.resolve(library, entry('extra').asset);
      await LocalArtworkCache.resolve(library, entry('0').asset);
      expect(library.reads['0'], 1);
      await LocalArtworkCache.resolve(library, entry('1').asset);
      expect(library.reads['1'], 2);
    },
  );

  test('completed eviction never duplicates a still-pending read', () async {
    final held = Completer<String?>();
    final library = _Library()
      ..load = (id) => id == 'held' ? held.future : Future.value(null);
    final first = LocalArtworkCache.resolve(library, entry('held').asset);
    for (var i = 0; i < 2048; i++) {
      await LocalArtworkCache.resolve(library, entry('$i').asset);
    }
    final repeated = LocalArtworkCache.resolve(library, entry('held').asset);
    expect(repeated, same(first));
    expect(library.reads['held'], 1);
    held.complete('file:///held.png');
    expect(await first, 'file:///held.png');
    expect(await repeated, 'file:///held.png');
    expect(
      LocalArtworkCache.resolve(library, entry('held').asset),
      isA<SynchronousFuture<String?>>(),
    );
  });

  test(
    'synchronous native completion is retained without another read',
    () async {
      final library = _Library()
        ..load = (_) => SynchronousFuture('file:///sync.png');
      expect(
        await LocalArtworkCache.resolve(library, entry('a').asset),
        'file:///sync.png',
      );
      final repeated = LocalArtworkCache.resolve(library, entry('a').asset);
      expect(repeated, isA<SynchronousFuture<String?>>());
      expect(await repeated, 'file:///sync.png');
      expect(library.reads['a'], 1);
    },
  );

  for (final oldFails in [false, true]) {
    for (final oldFirst in [false, true]) {
      test(
        'superseded result cannot replace successor: fail=$oldFails first=$oldFirst',
        () async {
          final old = Completer<String?>();
          final next = Completer<String?>();
          var calls = 0;
          final library = _Library()
            ..load = (_) => calls++ == 0 ? old.future : next.future;
          final oldRead = LocalArtworkCache.resolve(library, entry('a').asset);
          final asset = entry('a', revision: 1).asset;
          final newRead = LocalArtworkCache.resolve(library, asset);
          void finishOld() {
            if (oldFails) {
              old.completeError(StateError('old read failed'));
            } else {
              old.complete('file:///old.png');
            }
          }

          if (oldFirst) {
            finishOld();
            await oldRead;
            expect(LocalArtworkCache.resolve(library, asset), same(newRead));
            next.complete('file:///new.png');
          } else {
            next.complete('file:///new.png');
            await newRead;
            finishOld();
          }
          expect(await newRead, 'file:///new.png');
          expect(await oldRead, oldFails ? null : 'file:///old.png');
          expect(
            await LocalArtworkCache.resolve(library, asset),
            'file:///new.png',
          );
          expect(library.reads['a'], 2);
        },
      );
    }
  }

  test('synchronous and asynchronous failures are not retained', () async {
    for (final synchronous in [false, true]) {
      final library = _Library()
        ..load = (_) {
          if (synchronous) throw StateError('temporary');
          return Future.error(StateError('temporary'));
        };
      expect(
        await LocalArtworkCache.resolve(library, entry('a').asset),
        isNull,
      );
      library.load = (_) async => 'file:///retry.png';
      expect(
        await LocalArtworkCache.resolve(library, entry('a').asset),
        'file:///retry.png',
      );
      expect(library.reads['a'], 2);
    }
  });

  test(
    'library identity and every observation stamp isolate completed results',
    () async {
      final base = {
        'id': 'a',
        'trackId': 'track-a',
        'sourceId': 's',
        'available': true,
        'metadataRevision': 0,
        'observed': {'locator': '/music/a', 'size': 1, 'modifiedMs': 100},
      };
      for (final change in [
        {'metadataRevision': 1},
        {
          'observed': {'locator': '/new/a', 'size': 1, 'modifiedMs': 100},
        },
        {
          'observed': {'locator': '/music/a', 'size': 2, 'modifiedMs': 100},
        },
        {
          'observed': {'locator': '/music/a', 'size': 1, 'modifiedMs': 200},
        },
      ]) {
        final library = _Library();
        await LocalArtworkCache.resolve(library, LocalAsset.fromJson(base));
        await LocalArtworkCache.resolve(
          library,
          LocalAsset.fromJson({...base, ...change}),
        );
        expect(library.reads['a'], 2);
      }
      final a = _Library();
      final b = _Library();
      final asset = LocalAsset.fromJson(base);
      await LocalArtworkCache.resolve(a, asset);
      await LocalArtworkCache.resolve(b, asset);
      expect(a.reads['a'], 1);
      expect(b.reads['a'], 1);
      expect(
        await LocalArtworkCache.resolve(
          a,
          LocalAsset.fromJson({...base, 'available': false}),
        ),
        isNull,
      );
      await LocalArtworkCache.resolve(a, asset);
      expect(a.reads['a'], 1);
    },
  );
}
