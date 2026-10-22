import 'dart:ui' as ui;

import 'package:baka_music/features/local_music/local_workspace_shell.dart';
import 'package:baka_music/ui/remote_navigation.dart';
import 'package:baka_music/widgets/floating_player.dart';
import 'package:baka_music/widgets/glass_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget app(Widget child, {Brightness brightness = Brightness.light}) =>
    MiuixTheme(
      data: brightness == Brightness.light
          ? MiuixThemeData.light()
          : MiuixThemeData.dark(),
      child: MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.android,
          brightness: brightness,
        ),
        builder: (_, child) => RemoteNavigation(child: child!),
        home: Scaffold(body: child),
      ),
    );

void main() {
  testWidgets('collapsed dock never activates invisible destinations', (
    tester,
  ) async {
    final selections = <int>[];
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.bottomLeft,
          child: SizedBox(
            width: 64,
            child: GlassNavigationBar(
              index: 2,
              expandedWidth: 400,
              collapseProgress: 1,
              onSelected: selections.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selections, [2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog focus is entered and restored using only the remote', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Center(
            child: MiuixButton(
              child: const Text('open'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('dialog'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('close'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final origin = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsNothing);
    expect(FocusManager.instance.primaryFocus, origin);
    expect(tester.takeException(), isNull);
  });

  testWidgets('focus outline paints for remote input and hides for touch', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        Center(
          child: MiuixButton(onPressed: () {}, child: const Text('focus')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final paint = tester
        .widget<CustomPaint>(
          find
              .descendant(
                of: find.byType(RemoteNavigation),
                matching: find.byType(CustomPaint),
              )
              .first,
        )
        .foregroundPainter!;
    Future<bool> hasOutline() async {
      final recorder = ui.PictureRecorder();
      paint.paint(Canvas(recorder), const Size(800, 600));
      final picture = recorder.endRecording();
      final image = await picture.toImage(800, 600);
      final bytes = await image.toByteData();
      image.dispose();
      picture.dispose();
      return bytes!.buffer.asUint8List().any((value) => value != 0);
    }

    expect(await tester.runAsync(hasOutline), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(await tester.runAsync(hasOutline), isTrue);
    await tester.tap(find.text('focus'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(hasOutline), isFalse);
  });

  testWidgets('D-pad scrolls a lazy song viewport to the focused row', (
    tester,
  ) async {
    var selected = -1;
    await tester.pumpWidget(
      app(
        ListView.builder(
          itemCount: 60,
          itemExtent: 72,
          itemBuilder: (_, index) => MiuixArrowPreference(
            title: 'song-$index',
            onClick: () => selected = index,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i <= 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, 20);
    final rect = tester.getRect(find.text('song-20'));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(600));
    expect(tester.takeException(), isNull);
  });

  testWidgets('direction keys still edit text instead of escaping the editor', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'music');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      app(
        Column(
          children: [
            TextField(controller: controller),
            MiuixButton(onPressed: () {}, child: const Text('other')),
          ],
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    controller.selection = const TextSelection.collapsed(offset: 5);
    await tester.pumpAndSettle();
    final editor = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, editor);
    expect(controller.selection.baseOffset, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cold D-pad enters controls and Select activates Miuix settings',
    (tester) async {
      var clicks = 0;
      await tester.pumpWidget(
        app(
          Column(
            children: [
              MiuixArrowPreference(title: 'setting', onClick: () => clicks++),
              MiuixButton(
                onPressed: () => clicks += 10,
                child: const Text('button'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(isA<FocusScopeNode>()));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(clicks, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(clicks, 11);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('dock D-pad confirmation and repeat safety $brightness', (
      tester,
    ) async {
      final selections = <int>[];
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: 400,
              child: GlassNavigationBar(index: 0, onSelected: selections.add),
            ),
          ),
          brightness: brightness,
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(selections, [1]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('landscape local shell rail is operable without touch or Tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      app(
        LocalWorkspaceShell(
          hasPlayer: false,
          miniPlayer: const SizedBox.shrink(),
          pageBuilder: (_, index, _) => Center(child: Text('page-$index')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('page-1'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('page-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('floating player opens with remote and retains pointer tapping', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var opens = 0;
    await tester.pumpWidget(
      app(
        DraggablePlayerAnchor(
          label: 'player',
          onTap: () => opens++,
          child: const ColoredBox(color: Colors.blue),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opens, 1);
    await tester.tap(find.byType(MiuixPressable));
    await tester.pumpAndSettle();
    expect(opens, 2);
    expect(tester.takeException(), isNull);
  });
}
