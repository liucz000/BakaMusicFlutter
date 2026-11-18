import 'dart:async';

import 'package:baka_music/features/local_music/local_import_panel.dart';
import 'package:baka_music/services/local_import_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

class _Controller extends ChangeNotifier implements LocalImportController {
  @override
  DateTime? completedAt;
  @override
  LocalImportPhase phase = LocalImportPhase.running;
  @override
  bool hasSession = true;
  @override
  bool enriching = false;
  @override
  int examined = 123456;
  @override
  int imported = 100000;
  @override
  int skipped = 23456;
  int pauses = 0, resumes = 0, cancels = 0;
  Completer<void>? gate;
  bool fail = false;
  void update(LocalImportPhase value) {
    phase = value;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    pauses++;
    await gate?.future;
    if (fail) throw StateError('private/path');
    update(LocalImportPhase.paused);
  }

  @override
  Future<void> resume() async {
    resumes++;
    update(LocalImportPhase.running);
  }

  @override
  Future<void> cancel() async {
    cancels++;
    hasSession = false;
    update(LocalImportPhase.cancelled);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _host(
  _Controller controller, {
  double scale = 1,
  Brightness brightness = Brightness.light,
  Future<void> Function()? restart,
  bool compactCompleted = false,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: SingleChildScrollView(
          child: LocalImportPanel(
            controller: controller,
            onRestart: restart,
            compactCompleted: compactCompleted,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('returning to the library never revives an expired completion', (
    tester,
  ) async {
    final controller = _Controller()
      ..phase = LocalImportPhase.complete
      ..completedAt = DateTime.now().subtract(const Duration(seconds: 2));
    await tester.pumpWidget(_host(controller, compactCompleted: true));
    expect(find.text('目录扫描完成'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  testWidgets(
    'completion dismisses after 1.2 seconds without resetting on updates',
    (tester) async {
      final controller = _Controller();
      await tester.pumpWidget(_host(controller, compactCompleted: true));
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('正在扫描音乐目录'), findsOneWidget);
      controller.update(LocalImportPhase.complete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('目录扫描完成'), findsOneWidget);
      controller.update(LocalImportPhase.complete);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('目录扫描完成'), findsNothing);
      controller.update(LocalImportPhase.complete);
      await tester.pump();
      expect(find.text('目录扫描完成'), findsNothing);
      controller.update(LocalImportPhase.running);
      await tester.pump();
      expect(find.text('正在扫描音乐目录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
    },
  );

  testWidgets(
    'completion can close manually and a new controller cancels the old timer',
    (tester) async {
      final controller = _Controller()..phase = LocalImportPhase.complete;
      final replacement = _Controller();
      await tester.pumpWidget(_host(controller));
      await tester.tap(find.byTooltip('关闭扫描提示'));
      await tester.pump();
      expect(find.text('目录扫描完成'), findsNothing);
      controller.update(LocalImportPhase.running);
      controller.update(LocalImportPhase.complete);
      await tester.pump();
      expect(find.text('目录扫描完成'), findsOneWidget);
      await tester.pumpWidget(_host(replacement));
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('正在扫描音乐目录'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      replacement.dispose();
    },
  );

  testWidgets('completed scan stays compact until details are requested', (
    tester,
  ) async {
    final controller = _Controller()..phase = LocalImportPhase.complete;
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller, compactCompleted: true));
    expect(find.text('目录扫描完成'), findsOneWidget);
    expect(find.text('已识别 100000 首歌曲 · 跳过 23456 项'), findsOneWidget);
    expect(find.textContaining('已检查'), findsNothing);
    await tester.tap(find.text('目录扫描完成'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已检查'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('已检查'), findsOneWidget);
    await tester.tap(find.text('收起扫描详情'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已检查'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'commands await acknowledgement, debounce and retain controller ownership',
    (tester) async {
      final controller = _Controller()..gate = Completer<void>();
      await tester.pumpWidget(_host(controller));
      await tester.tap(find.text('暂停'));
      await tester.pump();
      await tester.tap(find.text('暂停'));
      expect(controller.pauses, 1);
      expect(find.text('正在处理…'), findsOneWidget);
      controller.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('扫描已暂停'), findsOneWidget);
      await tester.tap(find.text('继续'));
      await tester.pumpAndSettle();
      expect(controller.resumes, 1);
      await tester.tap(find.text('取消扫描'));
      await tester.pumpAndSettle();
      expect(controller.cancels, 1);
      expect(find.text('扫描已取消'), findsOneWidget);
      expect(find.text('已加入曲库的音乐会保留，取消扫描不会删除文件。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      controller.update(
        LocalImportPhase.complete,
      ); // Widget does not dispose owner.
      controller.dispose();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tag stage explains progress and retains pause/cancel controls', (
    tester,
  ) async {
    final controller = _Controller()..enriching = true;
    await tester.pumpWidget(_host(controller));
    expect(find.text('正在补全歌曲信息'), findsOneWidget);
    expect(find.text('正在扫描音乐目录'), findsNothing);
    expect(find.text('暂停'), findsOneWidget);
    expect(find.text('取消扫描'), findsOneWidget);
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(find.text('扫描已暂停'), findsOneWidget);
  });

  testWidgets('command failures stay visible without leaking private paths', (
    tester,
  ) async {
    final controller = _Controller()..fail = true;
    await tester.pumpWidget(_host(controller));
    await tester.tap(find.text('暂停'));
    await tester.pumpAndSettle();
    expect(find.textContaining('请检查音乐目录是否可以访问'), findsOneWidget);
    expect(find.textContaining('private/path'), findsNothing);
    controller.update(LocalImportPhase.error);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(controller.resumes, 1);
    controller.hasSession = false;
    controller.update(LocalImportPhase.error);
    var restarts = 0;
    await tester.pumpWidget(
      _host(
        controller,
        restart: () async {
          restarts++;
        },
      ),
    );
    await tester.tap(find.text('重新选择目录'));
    await tester.pumpAndSettle();
    expect(restarts, 1);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final width in [320.0, 844.0]) {
      testWidgets('all phases fit at 200 percent $brightness/$width', (
        tester,
      ) async {
        tester.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        tester.view.physicalSize = Size(width, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = _Controller();
        for (final phase in LocalImportPhase.values) {
          controller.phase = phase;
          await tester.pumpWidget(
            _host(controller, scale: 2, brightness: brightness),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final element in find.byType(MiuixTextButton).evaluate()) {
            expect(
              tester.getSize(find.byWidget(element.widget)).height,
              greaterThanOrEqualTo(48),
            );
          }
        }
      });
    }
  }
}
