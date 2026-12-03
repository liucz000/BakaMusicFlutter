import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_dialog.dart';
import 'package:baka_music/ui/adaptive/adaptive_display.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_body.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/app.dart';
import 'package:baka_music/ui/appearance.dart';
import 'package:baka_music/ui/shell/workspace_shell.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

const _capture = ValueKey('car-navigation-capture');
const _editor = ValueKey('car-dialog-editor');
const _save = ValueKey('car-dialog-save');

class _Harness {
  final native = NativeWorkspaceFixture();
  late final policy = WorkspaceService(
    invoke: (command) async => native.call(command),
    read: () async => null,
    write: (_) async {},
  );
  late final runtime = WorkspaceRuntime(policy: policy, onlineSteps: const []);
  final page = GlobalKey<_PageState>();

  Future<void> mount(WidgetTester tester, Brightness brightness) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(2560, 1440);
    tester.view.viewPadding = const FakeViewPadding(top: 48, bottom: 32);
    tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
    addTearDown(tester.view.reset);
    AppearanceSettings.instance.value = AppearanceOptions(
      mode: brightness == Brightness.light
          ? MiuixColorSchemeMode.light
          : MiuixColorSchemeMode.dark,
    );
    addTearDown(
      () => AppearanceSettings.instance.value = const AppearanceOptions(),
    );
    await policy.restore();

    // A real file-backed shared wallpaper makes a hidden/blank outgoing route
    // visibly different from the theme surface during intermediate frames.
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('baka-car-route-'),
    ))!;
    final path = '${directory.path}/wallpaper.png';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF16864D));
      final picture = recorder.endRecording();
      final image = await picture.toImage(8, 8);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(path).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      picture.dispose();
    });
    WallpaperSettings.instance.value = WallpaperState(
      imagePath: path,
      options: const WallpaperOptions(enabled: true, blur: 0, scrim: .45),
    );
    addTearDown(() async {
      WallpaperSettings.instance.value = const WallpaperState();
      await directory.delete(recursive: true);
      policy.dispose();
      native.dispose();
    });
    await tester.pumpWidget(
      RepaintBoundary(
        key: _capture,
        child: BakaApp(
          home: WorkspaceShell(
            runtime: runtime,
            localBuilder: (_) => _Page(key: page),
            onlineBuilder: (_) => const SizedBox(),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(AppDisplayScope.scaleOf(page.currentContext!), 2);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    final closed = runtime.close();
    await tester.pump();
    await closed;
    runtime.dispose();
  }
}

class _Page extends StatefulWidget {
  const _Page({super.key});
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  final editor = TextEditingController(text: 'retained car editor');
  bool dialog = false;
  int backAttempts = 0;

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemeWallpaper(
    child: PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) backAttempts++;
      },
      child: MiuixScaffold(
        containerColor: Colors.transparent,
        content: (padding) => AdaptivePageBody(
          padding: padding,
          builder: (context, padding) => Stack(
            children: [
              Padding(
                padding: padding,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: TextButton(
                    onPressed: () => setState(() => dialog = true),
                    child: const Text('Open car editor'),
                  ),
                ),
              ),
              AdaptiveOverlayDialog(
                show: dialog,
                title: 'Edit collection',
                onDismissRequest: () => setState(() => dialog = false),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(key: _editor, controller: editor),
                    const SizedBox(height: 12),
                    MiuixButton(
                      key: _save,
                      onPressed: () {},
                      child: const Text('Save car editor'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<Color> _wallpaperPixel(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_capture),
  );
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final offset = (1300 * image.width + 2) * 4;
      return Color.fromARGB(
        bytes.getUint8(offset + 3),
        bytes.getUint8(offset),
        bytes.getUint8(offset + 1),
        bytes.getUint8(offset + 2),
      );
    } finally {
      image.dispose();
    }
  }))!;
}

Rect _semanticWindowRect(SemanticsNode node) {
  var transform = Matrix4.identity();
  SemanticsNode? current = node;
  while (current != null) {
    final local = current.transform;
    if (local != null) transform = local.clone()..multiply(transform);
    current = current.parent;
  }
  return MatrixUtils.transformRect(transform, node.rect);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'car AdaptivePageRoute preserves painted workspace at frame zero and during push/pop $brightness',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final owner = _Harness();
        await owner.mount(tester, brightness);
        final state = owner.page.currentState!;
        final navigator = Navigator.of(owner.page.currentContext!);
        final button = find.byType(TextButton);
        final semanticsRect = _semanticWindowRect(tester.getSemantics(button));
        final paintedRect = tester.getRect(button);
        expect(semanticsRect.left, closeTo(paintedRect.left, .01));
        expect(semanticsRect.top, closeTo(paintedRect.top, .01));
        expect(semanticsRect.width, closeTo(paintedRect.width, .01));
        expect(semanticsRect.height, closeTo(paintedRect.height, .01));
        expect(paintedRect.height, tester.getSize(button).height * 2);
        semantics.dispose();
        final wallpaper = await _wallpaperPixel(tester);
        expect(wallpaper.g, greaterThan(wallpaper.r));
        final route = AdaptivePageRoute<void>(
          builder: (_) => const Scaffold(
            backgroundColor: Color(0xFF2448BE),
            body: Center(child: Text('Car secondary destination')),
          ),
        );
        navigator.push(route);
        await tester.pump();
        expect(route.animation!.value, 0);
        expect(await _wallpaperPixel(tester), wallpaper);
        await tester.pump(const Duration(milliseconds: 70));
        expect(route.animation!.value, inExclusiveRange(0, 1));
        expect(await _wallpaperPixel(tester), wallpaper);
        expect(owner.page.currentState, same(state));
        await tester.pumpAndSettle();
        navigator.pop();
        await tester.pump();
        expect(route.animation!.value, 1);
        expect(await _wallpaperPixel(tester), const Color(0xFF2448BE));
        await tester.pump(const Duration(milliseconds: 80));
        expect(route.animation!.value, inExclusiveRange(0, 1));
        expect(await _wallpaperPixel(tester), wallpaper);
        await tester.pumpAndSettle();
        expect(owner.page.currentState, same(state));
        expect(Navigator.of(owner.page.currentContext!), same(navigator));
        expect(navigator.canPop(), isFalse);
        expect(tester.takeException(), isNull);
        await owner.finish(tester);
      },
    );

    testWidgets(
      'car large-font editor consumes physical IME once; popup then back preserves base $brightness',
      (tester) async {
        final owner = _Harness();
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await owner.mount(tester, brightness);
        final state = owner.page.currentState!;
        final navigator = Navigator.of(owner.page.currentContext!);
        await tester.tap(find.text('Open car editor'));
        await tester.pumpAndSettle();
        final resting = tester.getRect(find.byKey(_save));
        await tester.enterText(
          find.byKey(_editor),
          'large font retained draft',
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 400);
        tester.view.padding = const FakeViewPadding(top: 48);
        await tester.pumpAndSettle();
        final raised = tester.getRect(find.byKey(_save));
        final field = tester.getRect(find.byKey(_editor));
        // On a large scene the shared dialog is centered in the visible area.
        // Its center moves by half the newly obscured height (400 - nav 32).
        expect(resting.bottom - raised.bottom, closeTo((400 - 32) / 2, 2));
        for (final rect in [raised, field]) {
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(2560));
          expect(rect.top, greaterThanOrEqualTo(48));
          expect(rect.bottom, lessThanOrEqualTo(1040));
        }
        expect(
          MediaQuery.textScalerOf(tester.element(find.byKey(_editor)))
              .scale(20),
          32,
        );
        // Popup hosts belong to the full window, outside the body's IME padding.
        for (final element in find.byType(MiuixPopupHost).evaluate()) {
          expect(tester.getRect(find.byWidget(element.widget)).height, 1440);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(state.dialog, isFalse);
        expect(state.editor.text, 'large font retained draft');
        final attempts = state.backAttempts;
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(state.backAttempts, attempts + 1);
        expect(owner.page.currentState, same(state));
        expect(navigator.canPop(), isFalse);
        expect(find.text('Open car editor'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await owner.finish(tester);
      },
    );
  }
}
