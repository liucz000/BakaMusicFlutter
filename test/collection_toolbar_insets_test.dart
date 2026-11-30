import 'package:baka_music/features/collections/collection_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, safe, close, direction) in [
    (const Size(390, 844), EdgeInsets.zero, false, TextDirection.ltr),
    (const Size(430, 932), EdgeInsets.zero, false, TextDirection.ltr),
    (const Size(768, 1024), EdgeInsets.zero, true, TextDirection.ltr),
    (
      const Size(844, 390),
      const EdgeInsets.only(left: 44),
      false,
      TextDirection.ltr,
    ),
    (
      const Size(844, 390),
      const EdgeInsets.only(right: 44),
      true,
      TextDirection.ltr,
    ),
    (const Size(390, 844), EdgeInsets.zero, false, TextDirection.rtl),
  ]) {
    testWidgets('toolbar edge insets $size $safe $close $direction', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(padding: safe, viewPadding: safe),
              child: Directionality(textDirection: direction, child: child!),
            ),
            home: Scaffold(
              body: CollectionView(
                title: 'Playlist',
                subtitle: 'Creator',
                count: 40,
                loadedCount: 40,
                itemCount: 40,
                closeButton: close,
                onBack: () {},
                onRefresh: () {},
                onSearch: () {},
                itemBuilder: (_, i) =>
                    SizedBox(height: 72, child: Text('Song $i')),
              ),
            ),
          ),
        ),
      );

      void expectEqualInsets() {
        final toolbar = find.byKey(const ValueKey('collection-toolbar'));
        final icons = find.descendant(of: toolbar, matching: find.byType(Icon));
        final centers = [
          for (final icon in icons.evaluate())
            tester.getCenter(find.byWidget(icon.widget)).dx,
        ]..sort();
        final left = centers.first - safe.left - 24;
        final right = size.width - safe.right - centers.last - 24;
        expect(left, closeTo(12, .01));
        expect(right, closeTo(left, .01));
        expect(tester.takeException(), isNull);
      }

      expectEqualInsets();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expectEqualInsets();
    });
  }
}
