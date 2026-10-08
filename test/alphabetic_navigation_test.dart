import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/alphabetic_rail.dart';
import 'package:baka_music/widgets/alphabetic_list_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'local_track_list_test.dart' show Library;

class IndexedLibrary extends Library {
  final hydrated = <List<String>>[];
  @override
  Future<Map<String, dynamic>> browseIndex(Map<String, Object?> scope) async =>
      {
        'entries': [
          for (var i = 0; i < 125; i++)
            {
              'assetId': '$i',
              'trackId': 'track-$i',
              'sourceId': 's',
              'title': i == 124 ? '张三' : 'Alpha $i',
            },
        ],
        'sections': {'A': 0, 'Z': 124},
      };
  @override
  Future<List<LocalMetadataEntry>> metadataByIds(List<String> ids) async {
    hydrated.add(ids);
    return [
      for (final id in ids)
        LocalMetadataEntry.fromJson({
          'asset': {
            'id': id,
            'trackId': 'track-$id',
            'sourceId': 's',
            'available': true,
            'metadataRevision': 0,
            'observed': {'locator': '$id.flac', 'size': 1, 'modifiedMs': 0},
          },
          'metadata': {
            'status': 'parsed',
            'title': id == '124' ? '张三' : 'Alpha $id',
            'artists': [],
          },
          'stale': false,
          'favorite': false,
        }),
    ];
  }
}

void main() {
  testWidgets('Z navigates past the first native page with bounded hydration', (
    tester,
  ) async {
    final library = IndexedLibrary();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Scaffold(
            body: LocalTrackList(
              library: library,
              source: 's',
              onPlay: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(library.hydrated.first, hasLength(50));
    expect(find.text('上一页'), findsNothing);
    expect(find.text('下一页'), findsNothing);
    await tester.tap(find.text('Z'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('local-track-track-124')), findsOneWidget);
    expect(find.text('张三'), findsWidgets);
    expect(library.hydrated.any((ids) => ids.contains('124')), isTrue);
    expect(library.hydrated.every((ids) => ids.length <= 50), isTrue);
    expect(tester.takeException(), isNull);
  });
  testWidgets('edge drag and absent letters do not trigger invalid jumps', (
    tester,
  ) async {
    final selected = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlphabeticRail(
            top: 0,
            bottom: 0,
            sections: const {'A': 0, 'Z': 120, '#': 124},
            onSelect: selected.add,
            child: const Text('songs'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('B'));
    expect(selected, isEmpty);
    final a = tester.getCenter(find.text('A')),
        z = tester.getCenter(find.text('Z'));
    final gesture = await tester.startGesture(a);
    await gesture.moveTo(z);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selected, [120]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('short viewport and large text keep visible initials unclipped', (
    tester,
  ) async {
    final selected = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SizedBox(
              height: 160,
              child: AlphabeticRail(
                top: 0,
                bottom: 0,
                sections: const {'A': 0, 'Z': 120},
                onSelect: selected.add,
                child: const Text('songs'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('B'), findsNothing);
    expect(tester.getSize(find.text('A')).height, lessThanOrEqualTo(80));
    await tester.tap(find.text('Z'));
    await tester.pumpAndSettle();
    expect(selected, [120]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlay index preserves full-bleed cover viewport', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlphabeticRail(
            reserveSpace: false,
            sections: const {'A': 0},
            onSelect: (_) {},
            child: const ColoredBox(
              key: ValueKey('full-cover'),
              color: Colors.blue,
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('full-cover'))).right,
      tester.getRect(find.byType(Scaffold)).right,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shared named lists use native Chinese ordering without changing original mode',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlphabeticListView<String>(
              preserveOrder: true,
              items: const ['张三', 'Alice', '八', '9'],
              label: (s) => s,
              itemBuilder: (_, s) => ListTile(title: Text(s)),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(
        tester.getTopLeft(find.text('张三')).dy,
        lessThan(tester.getTopLeft(find.text('Alice')).dy),
      );
      await tester.tap(find.byTooltip('按名称 A–Z 排序'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Alice')).dy,
        lessThan(tester.getTopLeft(find.text('八')).dy),
      );
      expect(
        tester.getTopLeft(find.text('八')).dy,
        lessThan(tester.getTopLeft(find.text('张三')).dy),
      );
      expect(find.text('Z'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
