import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_shell_test.dart' show Harness;

void main() {
  testWidgets('workspace base menu consumes back and clears the interceptor', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final owner = Harness();
    await owner.mount(
      tester,
      wrap: (child) => MiuixSystemTheme(child: child),
      localBuilder: (_) => LocalWorkspaceShell(
        miniPlayer: const SizedBox.shrink(),
        pageBuilder: (_, index, _) => index == 0
            ? Center(
                child: BakaMenu<String>(
                  tooltip: 'Base more',
                  items: const [BakaMenuItem('action', 'Base action')],
                  onSelected: (_) {},
                ),
              )
            : Text('Tab $index'),
      ),
    );
    await tester.tap(find.byTooltip('Base more'));
    await tester.pumpAndSettle();
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Base action'), findsNothing);
    expect(find.byTooltip('Base more'), findsOneWidget);
    expect(
      calls.where((call) => call.method == 'SystemNavigator.pop'),
      isEmpty,
    );
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'SystemNavigator.pop'),
      hasLength(1),
    );
    await owner.finish(tester);
  });

  testWidgets('workspace hide dismisses retained menu and its route history', (
    tester,
  ) async {
    final owner = Harness();
    await owner.mount(
      tester,
      wrap: (child) => MiuixSystemTheme(child: child),
      localBuilder: (_) => LocalWorkspaceShell(
        miniPlayer: const SizedBox.shrink(),
        pageBuilder: (_, index, _) => index == 0
            ? Center(
                child: BakaMenu<String>(
                  tooltip: 'Retained more',
                  items: const [BakaMenuItem('action', 'Retained action')],
                  onSelected: (_) {},
                ),
              )
            : Text('Tab $index'),
      ),
    );
    await tester.tap(find.byTooltip('Retained more'));
    await tester.pumpAndSettle();
    expect(find.text('Retained action'), findsOneWidget);
    await owner.runtime.unlock(confirmed: true);
    await owner.mode(tester, WorkspaceMode.online);
    expect(find.text('Retained action'), findsNothing);
    await owner.mode(tester, WorkspaceMode.local);
    expect(find.text('Retained action'), findsNothing);
    final route = ModalRoute.of(
      tester.element(find.byTooltip('Retained more')),
    )!;
    expect(route.willHandlePopInternally, isFalse);
    await owner.finish(tester);
    expect(tester.takeException(), isNull);
  });
}
