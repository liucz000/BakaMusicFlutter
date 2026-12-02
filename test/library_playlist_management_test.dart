import 'package:baka_music/features/library/library_playlist_management.dart';
import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/ui/adaptive/adaptive_dialog.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_shell_test.dart' show Harness;

class _ManagementFixture extends StatefulWidget {
  const _ManagementFixture(this.controller);
  final LibraryPlaylistManagementController controller;
  @override
  State<_ManagementFixture> createState() => _ManagementFixtureState();
}

class _ManagementFixtureState extends State<_ManagementFixture> {
  bool popup = false;
  @override
  Widget build(BuildContext context) => LibraryPlaylistManagementBackBoundary(
    controller: widget.controller,
    child: Stack(
      children: [
        Column(
          children: [
            TextButton(
              onPressed: () => widget.controller.beginSelection('a'),
              child: const Text('Select playlist'),
            ),
            BakaMenu<String>(
              tooltip: 'Playlist test more',
              items: const [BakaMenuItem('delete', 'Test delete playlists')],
              onSelected: (_) {},
            ),
            TextButton(
              onPressed: () => setState(() => popup = true),
              child: const Text('Confirm removal'),
            ),
          ],
        ),
        AdaptiveOverlayDialog(
          show: popup,
          title: 'Removal dialog',
          onDismissRequest: () => setState(() => popup = false),
          content: const Text('Confirmation content'),
        ),
      ],
    ),
  );
}

void main() {
  test('selection keys and sorting drafts survive reconciliation and cancel safely', () {
    final c = LibraryPlaylistManagementController();
    addTearDown(c.dispose);
    c.beginSelection('b');
    c.reconcile(['c', 'b', 'a']);
    expect(c.selectedIds, {'b'});
    c.selectAll(['c', 'b', 'a']);
    expect(c.selectedIds, {'a', 'b', 'c'});
    c.selectAll(['c', 'b', 'a']);
    expect(c.selectedIds, isEmpty);
    c.beginSorting(['c', 'b', 'a']);
    c.reorder(2, 0);
    expect(c.draftIds, ['a', 'c', 'b']);
    c.reconcile(['new', 'c', 'a']);
    expect(c.draftIds, ['new', 'a', 'c']);
    c.busy = true;
    c.cancel();
    expect(c.sorting, true);
    c.retire();
    expect(c.active, false);
    expect(c.busy, true);
  });
  test(
    'two swipe endpoints select a range in either direction and retire anchors',
    () {
      final c = LibraryPlaylistManagementController()..beginSelection();
      addTearDown(c.dispose);
      const ids = ['a', 'b', 'c', 'd', 'e'];
      c.selectRange('d', ids);
      expect(c.selectedIds, {'d'});
      c.selectRange('b', ids);
      expect(c.selectedIds, {'b', 'c', 'd'});
      c.selectRange('a', ids);
      c.busy = true;
      c.selectRange('e', ids);
      expect(c.selectedIds, {'a', 'b', 'c', 'd'});
      c.busy = false;
      c.retire();
      c.beginSelection();
      c.toggle('e');
      c.selectRange('b', ids);
      expect(c.selectedIds, {'b', 'e'});
      c.selectRange('c', ids);
      expect(c.selectedIds, {'b', 'c', 'e'});
      c.selectRange('a', ids);
      c.reconcile(['b', 'c', 'e']);
      c.selectRange('e', ['b', 'c', 'e']);
      expect(c.selectedIds, {'b', 'c'});
    },
  );
  test('range operation follows start state across every mixed range', () {
    final c = LibraryPlaylistManagementController();
    addTearDown(c.dispose);
    const ids = ['a', 'b', 'c', 'd', 'e'];
    for (var mask = 0; mask < 32; mask++) {
      for (var start = 0; start < ids.length; start++) {
        for (var end = 0; end < ids.length; end++) {
          c.beginSelection();
          final before = <String>{};
          for (var i = 0; i < ids.length; i++) {
            if ((mask & (1 << i)) != 0) {
              c.toggle(ids[i]);
              before.add(ids[i]);
            }
          }
          final selecting = !before.contains(ids[start]);
          c.selectRange(ids[start], ids);
          expect(c.selectedIds.contains(ids[start]), selecting);
          c.selectRange(ids[end], ids);
          for (var i = 0; i < ids.length; i++) {
            final inRange =
                (i >= start && i <= end) || (i >= end && i <= start);
            expect(
              c.selectedIds.contains(ids[i]),
              inRange ? selecting : before.contains(ids[i]),
              reason: 'mask=$mask start=$start end=$end item=$i',
            );
          }
        }
      }
    }
  });
  test(
    'range intent stays fixed through taps, busy state and select-all reset',
    () {
      final c = LibraryPlaylistManagementController()..beginSelection();
      addTearDown(c.dispose);
      const ids = ['a', 'b', 'c', 'd', 'e'];
      c.selectAll(ids);
      c.selectRange('b', ids);
      expect(c.selectedIds, {'a', 'c', 'd', 'e'});
      c.toggle('b'); // Does not reverse the pending deselection.
      c.toggle('c');
      c.busy = true;
      c.selectRange('a', ids);
      c.busy = false;
      c.selectRange('d', ids);
      expect(c.selectedIds, {'a', 'e'});
      c.selectRange('a', ids);
      c.selectAll(ids); // Select-all retires the pending deselect anchor.
      c.selectRange('e', ids);
      expect(c.selectedIds, {'a', 'b', 'c', 'd'});
      c.selectRange('c', ids);
      expect(c.selectedIds, {'a', 'b'});
      c.retire();
      c.beginSelection();
      c.selectRange('a', ids);
      c.selectRange('b', ids);
      expect(c.selectedIds, {'a', 'b'});
    },
  );
  testWidgets(
    'real workspace back closes popup then selection then tab history',
    (tester) async {
      final c = LibraryPlaylistManagementController();
      final owner = Harness();
      await owner.mount(
        tester,
        wrap: (child) => MiuixSystemTheme(child: child),
        localBuilder: (_) => LocalWorkspaceShell(
          miniPlayer: const SizedBox.shrink(),
          pageBuilder: (_, index, _) =>
              index == 2 ? _ManagementFixture(c) : Text('Tab $index'),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select playlist'));
      await tester.pumpAndSettle();
      expect(c.selecting, true);
      await tester.tap(find.byTooltip('Playlist test more'));
      await tester.pumpAndSettle();
      expect(find.text('Test delete playlists'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Test delete playlists'), findsNothing);
      expect(c.selecting, true);
      await tester.tap(find.text('Confirm removal'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Removal dialog'), findsNothing);
      expect(c.selecting, true);
      expect(find.text('Select playlist'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(c.active, false);
      expect(find.text('Select playlist'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Tab 0'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select playlist'));
      await tester.pumpAndSettle();
      c.busy = true;
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-0')));
      await tester.pumpAndSettle();
      expect(c.active, false);
      expect(c.busy, true);
      c.busy = false;
      await tester.tap(find.byKey(const ValueKey('local-navigation-rail-2')));
      await tester.pumpAndSettle();
      expect(c.active, false);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Tab 0'), findsOneWidget);
      await owner.finish(tester);
      c.dispose();
    },
  );
  for (final width in [280.0, 600.0]) {
    testWidgets('management heading scales within $width width', (
      tester,
    ) async {
      final c = LibraryPlaylistManagementController()..beginSelection('a');
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 800),
                textScaler: TextScaler.linear(2),
              ),
              child: Center(
                child: SizedBox(
                  width: width,
                  child: LibraryPlaylistManagementHeading(
                    controller: c,
                    ids: const ['a'],
                    onDelete: () {},
                    onSaveOrder: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byTooltip('取消全选'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();
    });
  }
}
