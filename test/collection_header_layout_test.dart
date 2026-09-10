import 'package:baka_music/features/collections/collection_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(360, 640),
    const Size(844, 390),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('compact collection header $size text $scale', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: CollectionView(
                title: '「粤语」呢喃女声，复古情深',
                subtitle: '歌单',
                description: '青春仿佛因我爱你开始\n但却令我看破爱这个字',
                count: 44,
                loadedCount: 44,
                itemCount: 44,
                onBack: () {},
                onRefresh: () {},
                onPlay: () {},
                itemBuilder: (_, i) =>
                    SizedBox(height: 72, child: Text('Song $i')),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final subtitleTop = tester.getTopLeft(find.text('歌单')).dy;
        expect(subtitleTop, greaterThanOrEqualTo(kToolbarHeight));
        if (scale == 1 && size.height > size.width) {
          final header = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
          expect(header.expandedHeight!, lessThanOrEqualTo(size.height * .5));
          expect(find.text('Song 3').hitTestable(), findsOneWidget);
        }
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
