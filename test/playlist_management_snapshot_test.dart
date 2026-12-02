import 'package:baka_music/features/library/library_playlist_management.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('snapshot reads reuse immutable values until collection mutation', () {
    final controller = LibraryPlaylistManagementController();
    addTearDown(controller.dispose);
    controller.beginSelection('a');
    final selected = controller.selectedIds;
    expect(controller.selectedIds, same(selected));
    expect(() => selected.add('b'), throwsUnsupportedError);
    controller.toggle('b');
    expect(selected, {'a'});
    expect(controller.selectedIds, {'a', 'b'});
    controller.beginSorting(['a', 'b']);
    final draft = controller.draftIds;
    expect(controller.draftIds, same(draft));
    expect(() => draft.add('c'), throwsUnsupportedError);
    controller.reorderItem(0, 1);
    expect(draft, ['a', 'b']);
    expect(controller.draftIds, ['b', 'a']);
  });

  test(
    'every mutation publishes fresh snapshots before notifying listeners',
    () {
      final controller = LibraryPlaylistManagementController();
      addTearDown(controller.dispose);
      Set<String> selected = controller.selectedIds;
      List<String> draft = controller.draftIds;
      controller.addListener(() {
        selected = controller.selectedIds;
        draft = controller.draftIds;
      });
      controller.beginSelection('a');
      expect(selected, {'a'});
      controller.toggle('b');
      expect(selected, {'a', 'b'});
      controller.selectRange('b', ['a', 'b', 'c']);
      expect(selected, {'a'});
      controller.selectRange('c', ['a', 'b', 'c']);
      expect(selected, {'a'});
      controller.selectAll(['a', 'b', 'c']);
      expect(selected, {'a', 'b', 'c'});
      final beforeReconcile = selected;
      controller.reconcile(['b', 'c']);
      expect(controller.selectedIds, {'b', 'c'});
      expect(beforeReconcile, {'a', 'b', 'c'});
      controller.beginSorting(['a', 'b', 'c']);
      expect(selected, isEmpty);
      expect(draft, ['a', 'b', 'c']);
      controller.reorder(0, 3);
      expect(draft, ['b', 'c', 'a']);
      controller.moveToTop('a');
      expect(draft, ['a', 'b', 'c']);
      final beforeOrderReconcile = draft;
      controller.reconcile(['new', 'c', 'a']);
      expect(controller.draftIds, ['new', 'a', 'c']);
      expect(beforeOrderReconcile, ['a', 'b', 'c']);
      controller.cancel();
      expect(selected, isEmpty);
      expect(draft, isEmpty);
      controller.beginSelection('c');
      controller.busy = true;
      final busySelection = controller.selectedIds;
      controller.toggle('a');
      controller.cancel();
      expect(controller.selectedIds, same(busySelection));
      controller.retire();
      expect(selected, isEmpty);
      expect(draft, isEmpty);
      expect(busySelection, {'c'});
    },
  );

  test('playlist snapshot read host measurement', () {
    for (final count in [100, 1000, 5000]) {
      final controller = LibraryPlaylistManagementController();
      final ids = List.generate(count, (index) => 'playlist-$index');
      controller.beginSelection();
      controller.selectAll(ids);
      final selectionWatch = Stopwatch()..start();
      for (final id in ids) {
        expect(controller.selectedIds.contains(id), isTrue);
      }
      selectionWatch.stop();
      controller.beginSorting(ids);
      final orderWatch = Stopwatch()..start();
      for (var index = 0; index < ids.length; index++) {
        expect(controller.draftIds[index], ids[index]);
      }
      orderWatch.stop();
      debugPrint(
        'playlist snapshots $count reads: selection '
        '${selectionWatch.elapsedMicroseconds} us, order '
        '${orderWatch.elapsedMicroseconds} us',
      );
      controller.dispose();
    }
  }, skip: !const bool.fromEnvironment('BAKA_PLAYLIST_SNAPSHOT_BENCHMARK'));
}
