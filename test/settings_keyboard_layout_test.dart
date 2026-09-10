import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
                    content: (_) => MiuixOverlayDialog(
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
}
