import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    for (final albumMode in [false, true]) {
      testWidgets('collection overflow icons $size album=$albumMode', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var saved = 0;
        var refreshed = 0;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: CollectionView(
                  title: 'Playlist',
                  subtitle: 'Creator',
                  count: 0,
                  loadedCount: 0,
                  itemCount: 0,
                  albumMode: albumMode,
                  onBack: () {},
                  onSearch: () {},
                  onSave: () => saved++,
                  onRefresh: () => refreshed++,
                  itemBuilder: (_, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        final menuFinder = find.byType(BakaMenu<String>);
        final menu = tester.widget<BakaMenu<String>>(menuFinder);
        final expectedIcons = {
          if (size.width > size.height) 'details': Icons.info_outline_rounded,
          if (!albumMode) 'download': Icons.file_download_outlined,
          'save': Icons.playlist_add_rounded,
          'refresh': Icons.refresh_rounded,
        };
        expect(menu.items.map((item) => item.value), expectedIcons.keys);
        for (final item in menu.items) {
          expect(item.icon, expectedIcons[item.value], reason: item.value);
        }
        if (!albumMode) {
          expect(
            menu.items.singleWhere((i) => i.value == 'download').enabled,
            isFalse,
          );
        }

        Future<void> openMenu() async {
          await tester.tap(menuFinder);
          await tester.pumpAndSettle();
          for (final icon in expectedIcons.values) {
            expect(find.byIcon(icon).hitTestable(), findsOneWidget);
          }
        }

        await openMenu();
        await tester.tap(
          find.text(menu.items.singleWhere((i) => i.value == 'save').label),
        );
        await tester.pumpAndSettle();
        expect(saved, 1);
        await openMenu();
        await tester.tap(
          find.text(menu.items.singleWhere((i) => i.value == 'refresh').label),
        );
        await tester.pumpAndSettle();
        expect(refreshed, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
