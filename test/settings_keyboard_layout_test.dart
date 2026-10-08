import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/ui/adaptive/adaptive_dialog.dart';
import 'package:baka_music/ui/adaptive/adaptive_detail_workspace.dart';
import 'package:baka_music/features/collections/collection_page.dart';

void main() {
  testWidgets('shared collection frame keeps dialog above IME exactly once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = TextEditingController(text: 'Retained name');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: DetailPaneScope(
            embedded: true,
            child: CollectionPageFrame(
              child: AdaptiveOverlayDialog(
                show: true,
                title: '重命名',
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MiuixTextField(controller: controller),
                    MiuixButton(onPressed: () {}, child: const Text('保存')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final resting = tester.getBottomLeft(find.text('保存')).dy;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    final raised = tester.getBottomLeft(find.text('保存')).dy;
    expect(resting - raised, closeTo(300, 1));
    expect(tester.getTopLeft(find.byType(MiuixTextField)).dy, greaterThan(0));
    expect(raised, lessThan(544));
    expect(controller.text, 'Retained name');
    expect(tester.takeException(), isNull);
  });

  for (final title in ['下载路径', '文件命名模板']) {
    testWidgets('$title avoids the keyboard exactly once', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final controller = TextEditingController();
      addTearDown(controller.dispose);

      Widget app(double keyboard) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: keyboard),
          ),
          child: MiuixSystemTheme(
            child: Material(
              child: MiuixScaffold(
                content: (_) => Padding(
                  padding: EdgeInsets.only(bottom: keyboard),
                  child: MiuixScaffold(
                    content: (_) => AdaptiveOverlayDialog(
                      show: true,
                      title: title,
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MiuixTextField(controller: controller),
                          const SizedBox(height: 18),
                          MiuixButton(
                            onPressed: () {},
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      final resting = tester.getBottomLeft(find.text('保存')).dy;
      await tester.pumpWidget(app(300));
      await tester.pumpAndSettle();
      final raised = tester.getBottomLeft(find.text('保存')).dy;
      expect(resting - raised, closeTo(300, 1));
      expect(raised, lessThan(844 - 300));
      expect(tester.getTopLeft(find.byType(MiuixTextField)).dy, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(app(0));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('保存')).dy, closeTo(resting, 1));
    });
  }

  for (final size in [const Size(568, 320), const Size(844, 390)]) {
    testWidgets(
      'short dialog scrolls title, form and save above IME at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final controller = TextEditingController(text: 'retained template');
        addTearDown(controller.dispose);
        var saved = false;
        Widget app(double keyboard) => MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              viewPadding: const EdgeInsets.fromLTRB(44, 0, 44, 21),
              padding: EdgeInsets.fromLTRB(44, 0, 44, keyboard > 0 ? 0 : 21),
              viewInsets: EdgeInsets.only(bottom: keyboard),
              textScaler: TextScaler.linear(1.6),
            ),
            child: MiuixSystemTheme(
              child: Material(
                child: MiuixScaffold(
                  content: (_) => Padding(
                    padding: EdgeInsets.only(bottom: keyboard),
                    child: AdaptiveOverlayDialog(
                      show: true,
                      title: '文件命名模板 / Download filename template',
                      summary:
                          'Variables: title, artist, album, quality, platform',
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MiuixTextField(controller: controller),
                          const SizedBox(height: 18),
                          MiuixButton(
                            onPressed: () => saved = true,
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pumpWidget(app(0));
        await tester.pumpAndSettle();
        await tester.pumpWidget(app(160));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('保存'));
        await tester.pumpAndSettle();
        final save = tester.getRect(find.text('保存'));
        expect(save.top, greaterThanOrEqualTo(0));
        expect(save.bottom, lessThan(size.height - 160));
        expect(save.left, greaterThanOrEqualTo(44));
        expect(controller.text, 'retained template');
        await tester.tap(find.text('保存'));
        expect(saved, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
