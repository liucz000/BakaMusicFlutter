import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('shared header scrolls and rotates $brightness $scale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        await tester.pumpWidget(
          MiuixTheme(
            data: brightness == Brightness.dark
                ? MiuixThemeData.dark()
                : MiuixThemeData.light(),
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: WorkspacePageScaffold(
                title: '曲库',
                subtitle: '收藏热爱，随时重听',
                content: (padding) => ListView.builder(
                  controller: scroll,
                  padding: padding,
                  itemCount: 60,
                  itemBuilder: (_, index) => Material(
                    type: MaterialType.transparency,
                    child: ListTile(title: Text('Song $index')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
        await tester.drag(find.byType(ListView), const Offset(0, -350));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(0));
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();
        expect(find.byType(WorkspaceTopAppBar), findsNothing);
        expect(scroll.offset, greaterThan(0));
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(find.byType(WorkspaceTopAppBar), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
