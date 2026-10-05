import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/features/settings/about_page.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/workspace_version_preference.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_miuix/miuix.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class Harness {
  final native = NativeWorkspaceFixture();
  String? saved;
  String? baseline;
  int starts = 0;
  bool failWrite = false;
  late final policy = WorkspaceService(
    invoke: (command) async => native.call(command),
    read: () async => saved,
    write: (value) async {
      if (failWrite) throw StateError('preference_store_unavailable');
      saved = value;
    },
  );
  late final WorkspaceRuntime runtime;
  Future<void> mount(WidgetTester tester, {bool about = false}) async {
    activeLanguage = 'zh-Hans';
    PackageInfo.setMockInitialValues(
      appName: 'BakaMusic',
      packageName: 'test.baka',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    await policy.restore();
    baseline = saved;
    runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [
        WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (_, _) async {
          starts++;
        }, stop: () async {}),
      ],
    );
    addTearDown(() {
      policy.dispose();
      native.dispose();
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: about
              ? AboutPage(runtime: runtime)
              : MiuixScaffold(
                  content: (_) => BakaCard(
                    child: WorkspaceVersionPreference(
                      version: '0.1.0',
                      runtime: runtime,
                    ),
                  ),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    var completed = false;
    final closing = runtime.close().then((_) => completed = true);
    for (var frame = 0; frame < 20 && !completed; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(
      completed,
      true,
      reason: 'runtime shutdown must settle before leaving the widget test',
    );
    await closing;
    runtime.dispose();
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> tap(WidgetTester tester, [int count = 1]) async {
    for (var i = 0; i < count; i++) {
      await tester.tap(find.byKey(const ValueKey('workspace-version')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'shared about page exposes the same unlock entry inside its card',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester, about: true);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('workspace-version')),
        200,
        scrollable: find.descendant(
          of: find.byKey(const PageStorageKey('about-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const ValueKey('workspace-version'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('workspace-version')),
          matching: find.byType(BakaCard),
        ),
        findsOneWidget,
      );
      await owner.tap(tester, 7);
      expect(find.text('开启在线工作区'), findsOneWidget);
      expect(owner.policy.snapshot!.networkAllowed, false);
      expect(owner.starts, 0);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await owner.finish(tester);
    },
  );

  testWidgets(
    'seven activations request confirmation; cancel resets and confirm enables future online startup without switching',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester);
      await owner.tap(tester, 6);
      expect(find.text('开启在线工作区'), findsNothing);
      expect(owner.policy.snapshot!.onlineUnlocked, false);
      await owner.tap(tester);
      expect(find.text('开启在线工作区'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(owner.policy.snapshot!.onlineUnlocked, false);
      expect(owner.saved, owner.baseline);
      await owner.tap(tester, 6);
      expect(find.text('开启在线工作区'), findsNothing);
      await owner.tap(tester);
      await tester.tap(find.byKey(const ValueKey('workspace-unlock-confirm')));
      await tester.pumpAndSettle();
      expect(owner.policy.snapshot!.onlineUnlocked, true);
      expect(owner.saved, contains('"onlineUnlocked":true'));
      expect(owner.policy.snapshot!.startupMode, WorkspaceStartupMode.online);
      expect(owner.saved, contains('"startupMode":"online"'));
      expect(owner.runtime.mode, WorkspaceMode.local);
      expect(owner.policy.snapshot!.networkAllowed, false);
      expect(owner.starts, 0);
      await owner.tap(tester, 7);
      expect(find.text('开启在线工作区'), findsNothing);
      await owner.finish(tester);
    },
  );

  testWidgets(
    'failed unlock persistence surfaces the failure and keeps producers stopped',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester);
      owner.failWrite = true;
      await owner.tap(tester, 7);
      await tester.tap(find.byKey(const ValueKey('workspace-unlock-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('开启失败，请重试。'), findsOneWidget);
      expect(owner.saved, owner.baseline);
      expect(owner.policy.snapshot!.onlineUnlocked, false);
      expect(owner.policy.operational, true);
      expect(owner.policy.snapshot!.networkAllowed, false);
      expect(owner.starts, 0);
      expect(
        tester
            .widget<MiuixButton>(
              find.byKey(const ValueKey('workspace-unlock-confirm')),
            )
            .onPressed,
        isNotNull,
      );
      owner.failWrite = false;
      await tester.tap(find.byKey(const ValueKey('workspace-unlock-confirm')));
      await tester.pumpAndSettle();
      expect(owner.policy.snapshot!.onlineUnlocked, true);
      expect(owner.policy.snapshot!.networkAllowed, false);
      expect(owner.starts, 0);
      await owner.finish(tester);
    },
  );

  testWidgets(
    'long gaps reset the count and keyboard activation supports the same gesture',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester);
      await owner.tap(tester, 6);
      // Stopwatch uses real monotonic time; fake animation time is not a gesture clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2100)),
      );
      await owner.tap(tester);
      expect(find.text('开启在线工作区'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('开启在线工作区'), findsOneWidget);
      expect(owner.starts, 0);
      await owner.finish(tester);
    },
  );

  testWidgets(
    'version exposes a screen reader activation without a separate hidden gesture',
    (tester) async {
      final handle = tester.ensureSemantics();

      final owner = Harness();
      await owner.mount(tester);
      final node = tester.getSemantics(
        find.byKey(const ValueKey('workspace-version')),
      );
      expect(node.label, '版本 0.1.0');
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), true);
      for (var i = 0; i < 7; i++) {
        tester.binding.performSemanticsAction(
          SemanticsActionEvent(
            type: SemanticsAction.tap,
            viewId: tester.view.viewId,
            nodeId: node.id,
          ),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('开启在线工作区'), findsOneWidget);
      expect(owner.saved, owner.baseline);
      await owner.finish(tester);
      handle.dispose();
    },
  );
}
