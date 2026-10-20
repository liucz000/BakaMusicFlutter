import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/shell/workspace_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class Harness {
  final native = NativeWorkspaceFixture();
  final created = <String>[];
  int starts = 0;
  Completer<void>? barrier;
  bool failStart = false;
  late final policy = WorkspaceService(
    invoke: (command) async => native.call(command),
    read: () async => null,
    write: (_) async {},
  );
  late final WorkspaceRuntime runtime;
  Future<void> mount(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
    Brightness brightness = Brightness.light,
    BorderRadius? displayCornerRadii,
    WidgetBuilder? localBuilder,
    Widget Function(Widget)? wrap,
  }) async {
    await policy.restore();
    runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [
        WorkspaceStartupStep(WorkspaceNetworkCapability.plugin, (_, _) async {
          starts++;
          await barrier?.future;
          if (failStart) throw StateError('start_failed');
        }, stop: () async {}),
      ],
    );
    addTearDown(() {
      policy.dispose();
      native.dispose();
    });
    final app = MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .applyDisplayCornerRadii(displayCornerRadii),
        child: child!,
      ),
      theme: ThemeData(
        platform: platform,
        brightness: brightness,
        pageTransitionsTheme: appPageTransitionsTheme,
      ),
      home: RepaintBoundary(
        key: const ValueKey('workspace-paint'),
        child: WorkspaceShell(
          runtime: runtime,
          localBuilder:
              localBuilder ??
              (_) => Editor(name: 'local', created: created, color: Colors.red),
          onlineBuilder: (_) =>
              Editor(name: 'online', created: created, color: Colors.blue),
        ),
      ),
    );
    await tester.pumpWidget(wrap?.call(app) ?? app);
    await tester.pumpAndSettle();
  }

  Future<void> mode(WidgetTester tester, WorkspaceMode mode) async {
    final switched = runtime.switchMode(mode);
    await tester.pump();
    await switched;
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    var done = false;
    final closed = runtime.close().then((_) => done = true);
    for (var i = 0; i < 20 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done, true);
    await closed;
    runtime.dispose();
    await tester.pumpWidget(const SizedBox());
  }
}

class Editor extends StatefulWidget {
  const Editor({
    super.key,
    required this.name,
    required this.created,
    required this.color,
  });
  final String name;
  final List<String> created;
  final Color color;
  @override
  State<Editor> createState() => EditorState();
}

class EditorState extends State<Editor> {
  final input = TextEditingController();
  final scroll = ScrollController();
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.name);
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    key: ValueKey('${widget.name}-base'),
    color: widget.color,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      // A dedicated blank paint band keeps pixel guards independent of rows.
      body: Padding(
        padding: const EdgeInsets.only(bottom: 32),
        child: ListView(
          controller: scroll,
          children: [
            TextField(key: ValueKey('${widget.name}-input'), controller: input),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                AdaptivePageRoute<void>(
                  settings: RouteSettings(name: '/${widget.name}/detail'),
                  builder: (_) => Scaffold(
                    body: TextField(key: ValueKey('${widget.name}-detail')),
                  ),
                ),
              ),
              child: Text('${widget.name} detail'),
            ),
            for (var i = 0; i < 40; i++)
              SizedBox(height: 48, child: Text('${widget.name} row $i')),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('home back reaches the platform after switching workspaces', (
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
    await owner.mount(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    await tester.tap(find.text('local detail'));
    await tester.pumpAndSettle();
    await owner.runtime.unlock(confirmed: true);
    await owner.mode(tester, WorkspaceMode.online);
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    expect(find.byKey(const ValueKey('online-base')), findsOneWidget);
    // A dialog must consume one back, and the following back must reach the OS
    // even though the hidden local Navigator still has a detail route.
    calls.clear();
    final dialog = showDialog<void>(
      context: tester.element(find.byKey(const ValueKey('online-input'))),
      useRootNavigator: false,
      builder: (_) => const AlertDialog(content: Text('Workspace dialog')),
    );
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await dialog;
    expect(find.text('Workspace dialog'), findsNothing);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));

    // Reverse the roles: retained online details must not block local Home.
    await tester.tap(find.text('online detail'));
    await tester.pumpAndSettle();
    await owner.mode(tester, WorkspaceMode.local);
    expect(find.byKey(const ValueKey('local-detail')), findsOneWidget);
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('local-base')), findsOneWidget);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    await owner.finish(tester);
  });

  testWidgets('local tab history cannot intercept online home back', (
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
        pageBuilder: (_, index, _) => Center(child: Text('local tab $index')),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('local-navigation-rail-3')));
    await tester.pumpAndSettle();
    final settingsDialog = showDialog<void>(
      context: tester.element(find.text('local tab 3')),
      useRootNavigator: false,
      builder: (_) => const AlertDialog(content: Text('Local settings dialog')),
    );
    await tester.pumpAndSettle();
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await settingsDialog;
    expect(find.text('Local settings dialog'), findsNothing);
    expect(find.text('local tab 3'), findsOneWidget);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
    // Manual tab selection back to Home must clear the outer back interceptor.
    await tester.tap(find.byKey(const ValueKey('local-navigation-rail-0')));
    await tester.pumpAndSettle();
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    await tester.tap(find.byKey(const ValueKey('local-navigation-rail-3')));
    await tester.pumpAndSettle();
    await owner.runtime.unlock(confirmed: true);
    await owner.mode(tester, WorkspaceMode.online);
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    await owner.mode(tester, WorkspaceMode.local);
    expect(find.text('local tab 3'), findsOneWidget);
    calls.clear();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('local tab 0'), findsOneWidget);
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'SystemNavigator.pop'), hasLength(1));
    await owner.finish(tester);
  });

  testWidgets(
    'workspace back respects the base route veto instead of popping it',
    (tester) async {
      final owner = Harness();
      var attempts = 0;
      await owner.mount(
        tester,
        localBuilder: (_) => PopScope<void>(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) attempts++;
          },
          child: const Scaffold(body: Text('Retained base')),
        ),
      );
      for (var i = 0; i < 3; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Retained base'), findsOneWidget);
      }
      expect(attempts, 3);
      await owner.finish(tester);
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final brightness in Brightness.values) {
      for (final size in [const Size(390, 844), const Size(844, 390)]) {
        testWidgets(
          'independent retained workspace routes $platform $brightness $size',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final owner = Harness();
            await owner.mount(
              tester,
              platform: platform,
              brightness: brightness,
            );
            expect(owner.created, ['local']);
            expect(
              find.byKey(const ValueKey('workspace-heading')),
              findsNothing,
            );
            await tester.enterText(
              find.byKey(const ValueKey('local-input')),
              'local draft',
            );
            final unlock = owner.runtime.unlock(confirmed: true);
            await tester.pump();
            await unlock;
            await tester.pumpAndSettle();
            expect(owner.starts, 0);
            expect(find.byType(SegmentedButton<WorkspaceMode>), findsNothing);
            expect(
              find.byKey(const ValueKey('workspace-heading')),
              findsNothing,
            );
            await tester.tap(find.text('local detail'));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('local-detail')),
              'local detail draft',
            );
            await owner.mode(tester, WorkspaceMode.online);
            expect(owner.created, ['local', 'online']);
            expect(find.byKey(const ValueKey('local-detail')), findsNothing);
            await tester.enterText(
              find.byKey(const ValueKey('online-input')),
              'online draft',
            );
            await tester.tap(find.text('online detail'));
            await tester.pumpAndSettle();
            await tester.enterText(
              find.byKey(const ValueKey('online-detail')),
              'online detail draft',
            );
            await owner.mode(tester, WorkspaceMode.local);
            expect(
              tester
                      .widget<TextField>(
                        find.byKey(const ValueKey('local-detail')),
                      )
                      .controller
                      ?.text ??
                  tester
                      .state<EditableTextState>(find.byType(EditableText))
                      .textEditingValue
                      .text,
              'local detail draft',
            );
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(owner.runtime.mode, WorkspaceMode.local);
            expect(
              tester
                  .widget<TextField>(find.byKey(const ValueKey('local-input')))
                  .controller!
                  .text,
              'local draft',
            );
            final editor = tester.state<EditorState>(find.byType(Editor));
            editor.scroll.jumpTo(480);
            await tester.pump();
            await owner.mode(tester, WorkspaceMode.online);
            expect(
              tester
                  .state<EditableTextState>(find.byType(EditableText))
                  .textEditingValue
                  .text,
              'online detail draft',
            );
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(owner.runtime.mode, WorkspaceMode.online);
            expect(
              tester
                  .widget<TextField>(find.byKey(const ValueKey('online-input')))
                  .controller!
                  .text,
              'online draft',
            );
            await owner.mode(tester, WorkspaceMode.local);
            expect(editor.scroll.offset, 480);
            expect(owner.created, ['local', 'online']);
            expect(tester.takeException(), isNull);
            await owner.finish(tester);
          },
        );
      }
    }
  }

  testWidgets(
    'mode switch paints the outgoing and incoming route trees without an uncovered frame',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester);
      final unlock = owner.runtime.unlock(confirmed: true);
      await tester.pump();
      await unlock;
      await tester.pumpAndSettle();
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final switchFuture = owner.runtime.switchMode(WorkspaceMode.online);
      await tester.pump();
      await switchFuture;
      await tester.pump();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('local-base'))).dx,
        closeTo(0, 0.01),
      );
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('online-base'))).dx,
        closeTo(width, 0.01),
      );
      expect(find.byKey(const ValueKey('workspace-heading')), findsNothing);
      await tester.pump(const Duration(milliseconds: 90));
      final local = tester
          .getTopLeft(find.byKey(const ValueKey('local-base')))
          .dx;
      final online = tester
          .getTopLeft(find.byKey(const ValueKey('online-base')))
          .dx;
      expect(local, inExclusiveRange(-width, 0));
      expect(online, inExclusiveRange(0, width));
      expect(online - local, closeTo(width, 0.01));
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('workspace-paint')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final pixels = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          final y = image.height - 12;
          for (var x = 2; x < image.width - 2; x += 7) {
            final offset = (y * image.width + x) * 4;
            final color = Color.fromARGB(
              pixels.getUint8(offset + 3),
              pixels.getUint8(offset),
              pixels.getUint8(offset + 1),
              pixels.getUint8(offset + 2),
            );
            expect(
              color.toARGB32(),
              anyOf(Colors.red.toARGB32(), Colors.blue.toARGB32()),
            );
          }
        } finally {
          image.dispose();
        }
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('local-base')), findsNothing);
      expect(find.byKey(const ValueKey('online-base')), findsOneWidget);
      await owner.finish(tester);
    },
  );

  testWidgets(
    'pending or failed online startup never constructs its page tree',
    (tester) async {
      final owner = Harness();
      await owner.mount(tester);
      final unlock = owner.runtime.unlock(confirmed: true);
      await tester.pump();
      await unlock;
      owner.barrier = Completer<void>();
      owner.failStart = true;
      final request = owner.runtime.switchMode(WorkspaceMode.online);
      final failure = expectLater(
        request,
        throwsA(isA<WorkspaceRuntimeFailure>()),
      );
      await tester.pump();
      expect(owner.runtime.busy, true);
      expect(owner.created, ['local']);
      owner.barrier!.complete();
      await tester.pump();
      await failure;
      await tester.pumpAndSettle();
      expect(owner.runtime.mode, WorkspaceMode.local);
      expect(owner.created, ['local']);
      await owner.finish(tester);
    },
  );
}
