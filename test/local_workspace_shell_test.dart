import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/features/local_music/local_settings_page.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'shared local dock stays usable at 200 percent on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: LocalWorkspaceShell(
              miniPlayer: const SizedBox.shrink(),
              pageBuilder: (_, index, _) => Center(child: Text('page $index')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['听听', '曲库', '歌单', '设置']) {
        expect(find.byTooltip(label), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('local-tab-3')));
      await tester.pumpAndSettle();
      expect(find.text('page 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local tabs are lazy and retain drafts through switching and resize',
    (tester) async {
      final created = <int>[];
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalWorkspaceShell(
              miniPlayer: const Text('mini-player'),
              pageBuilder: (_, index, select) => _DraftPage(
                key: ValueKey(index),
                index: index,
                created: created,
              ),
            ),
          ),
        ),
      );
      expect(created, [0]);
      expect(find.text('mini-player'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('local-tab-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'retained query');
      for (final index in [2, 3, 0, 1]) {
        await tester.tap(find.byKey(ValueKey('local-tab-$index')));
        await tester.pumpAndSettle();
      }
      expect(created, [0, 1, 2, 3]);
      expect(find.text('retained query'), findsOneWidget);
      tester.view.physicalSize = const Size(1000, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();
      expect(find.text('retained query'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('local-tab-0')))
            .properties
            .selected,
        isTrue,
      );
      expect(created, [0, 1, 2, 3]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'local settings groups controls and opens the library without online entries',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'BakaMusic',
        packageName: 'test.baka',
        version: '1.2.3',
        buildNumber: '1',
        buildSignature: '',
      );
      var opens = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: LocalSettingsPage(onOpenLibrary: () => opens++),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.ancestor(of: find.text('曲库与文件'), matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      expect(
        find.ancestor(of: find.text('语言'), matching: find.byType(BakaCard)),
        findsOneWidget,
      );
      expect(find.text('插件'), findsNothing);
      expect(find.text('下载'), findsNothing);
      await tester.tap(find.text('曲库与文件'));
      expect(opens, 1);
      expect(tester.takeException(), isNull);
    },
  );
}

class _DraftPage extends StatefulWidget {
  const _DraftPage({super.key, required this.index, required this.created});
  final int index;
  final List<int> created;
  @override
  State<_DraftPage> createState() => _DraftPageState();
}

class _DraftPageState extends State<_DraftPage> {
  final controller = TextEditingController();
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.index);
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ListView(children: [TextField(controller: controller)]);
}
