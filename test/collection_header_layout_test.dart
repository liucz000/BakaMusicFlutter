import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';
import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

void main() {
  for (final size in [
    const Size(390, 844),
    const Size(360, 640),
    const Size(568, 320),
    const Size(667, 375),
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
        if (size.height < 480) {
          final header = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
          expect(header.expandedHeight, kToolbarHeight);
          expect(find.byTooltip('播放全部 (44)').hitTestable(), findsOneWidget);
          if (scale == 1) {
            expect(find.text('Song 0').hitTestable(), findsOneWidget);
          }
        }
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final safe in [
    const EdgeInsets.fromLTRB(44, 0, 0, 21),
    const EdgeInsets.fromLTRB(0, 0, 44, 21),
  ]) {
    testWidgets('compact summary and first song clear side cutouts $safe', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var plays = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(padding: safe, viewPadding: safe),
              child: child!,
            ),
            home: Scaffold(
              body: CollectionView(
                title: 'A long collection title / 很长的歌单名称',
                subtitle: 'Creator / 歌单',
                count: 50,
                loadedCount: 50,
                itemCount: 50,
                onBack: () {},
                onRefresh: () {},
                onSearch: () {},
                onSort: (_) {},
                onPlay: () => plays++,
                itemBuilder: (_, i) => SizedBox(
                  key: ValueKey('song-$i'),
                  height: 72,
                  child: Text('Song $i'),
                ),
              ),
            ),
          ),
        ),
      );
      final artwork = tester.getRect(find.byType(TrackArtwork));
      expect(artwork.width, 96);
      expect(artwork.left, greaterThanOrEqualTo(safe.left + 16));
      final play = find.byTooltip('播放全部 (50)');
      final button = find.widgetWithIcon(IconButton, Icons.play_arrow_rounded);
      expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.getRect(play).right, lessThanOrEqualTo(568 - safe.right));
      await tester.tap(play);
      expect(plays, 1);
      expect(find.text('Song 0').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('complete collection details scroll at large text in landscape', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final title = List.filled(6, '完整歌单名称 / Long collection title').join(' ');
    final description = List.generate(
      30,
      (i) => 'Description / 介绍 $i',
    ).join('\n');
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: CollectionView(
            title: title,
            subtitle: '完整作者信息',
            description: description,
            count: 1,
            loadedCount: 1,
            itemCount: 1,
            onBack: () {},
            onRefresh: () {},
            itemBuilder: (_, _) => const Text('Song'),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('详情'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AdaptiveSheetBody),
        matching: find.text(title),
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      description,
    );
    await tester.ensureVisible(find.text('关闭'));
    expect(find.text('关闭').hitTestable(), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AdaptiveSheetBody), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'rotation retains a lazy collection row and its visible fraction',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scroll = AutoScrollController(suggestedRowHeight: 80);
      addTearDown(scroll.dispose);
      var built = 0;
      Future<void> mount(Size size, double scale) async {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: CollectionView(
                controller: scroll,
                title: List.filled(12, 'Long title').join(' '),
                subtitle: 'Creator / 歌单',
                description: List.filled(10, 'Description').join(' '),
                count: 3000,
                loadedCount: 3000,
                itemCount: 3000,
                onBack: () {},
                onRefresh: () {},
                itemBuilder: (context, i) {
                  built++;
                  return SizedBox(
                    height: MediaQuery.sizeOf(context).width < 600 ? 88 : 64,
                    child: Text('Song $i'),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      (int, double) anchor() {
        for (final entry in scroll.tagMap.entries) {
          final box = entry.value.context.findRenderObject()! as RenderBox;
          final top = box.localToGlobal(Offset.zero).dy;
          if (top <= kToolbarHeight && top + box.size.height > kToolbarHeight) {
            return (entry.key, (kToolbarHeight - top) / box.size.height);
          }
        }
        throw StateError('No visible row below pinned toolbar');
      }

      await mount(const Size(390, 844), 1);
      expect(built, lessThan(25));
      final state = tester.state(find.byType(CollectionView));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pumpAndSettle();
      final before = anchor();
      for (final (size, scale) in [
        (const Size(844, 390), 1.0),
        (const Size(568, 320), 2.0),
        (const Size(390, 844), 2.0),
        (const Size(390, 844), 1.0),
      ]) {
        await mount(size, scale);
        expect(tester.state(find.byType(CollectionView)), same(state));
        expect(
          tester
              .widget<CustomScrollView>(find.byType(CustomScrollView))
              .controller,
          same(scroll),
        );
        final after = anchor();
        expect(after.$1, before.$1, reason: '$size / $scale');
        expect(after.$2, closeTo(before.$2, .03), reason: '$size / $scale');
        expect(tester.takeException(), isNull);
      }
      expect(built, lessThan(180));
    },
  );

  testWidgets('collection uses local height rather than whole-window height', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 640,
              height: 320,
              child: CollectionView(
                title: 'Embedded list',
                subtitle: '歌单',
                count: 1,
                loadedCount: 1,
                itemCount: 1,
                onBack: () {},
                onRefresh: () {},
                onPlay: () {},
                itemBuilder: (_, _) => const Text('Song'),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.widget<SliverAppBar>(find.byType(SliverAppBar)).expandedHeight,
      kToolbarHeight,
    );
    expect(find.byTooltip('播放全部 (1)').hitTestable(), findsOneWidget);
    expect(find.text('Song').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
