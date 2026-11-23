import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/settings/workspace_preferences.dart';
import 'package:baka_music/features/local_music/local_settings_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:baka_music/widgets/workspace_controls_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class _Player extends Fake implements PlayerService {
  @override
  String? get continuablePlaybackSession => null;
  @override
  final currentTrack = ValueNotifier<Track?>(null);
}

void main() {
  Future<List<int>> modePixels(WidgetTester tester) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('workspace-card-paint')),
    );
    final rect = tester.getRect(
      find.byKey(const ValueKey('workspace-mode-control')),
    );
    final origin = boundary.localToGlobal(Offset.zero);
    final image = await boundary.toImage();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final pixels = bytes!.buffer.asUint8List();
      final x = (rect.left - origin.dx).round();
      final y = (rect.top - origin.dy).round();
      return [
        for (var row = y; row < y + rect.height.floor(); row++)
          ...pixels.sublist(
            (row * image.width + x) * 4,
            (row * image.width + x + rect.width.floor()) * 4,
          ),
      ];
    } finally {
      image.dispose();
    }
  }

  testWidgets('local settings keep workspace options side by side at 320px', (
    tester,
  ) async {
    await tester.runAsync(() async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final native = NativeWorkspaceFixture();
      final policy = WorkspaceService(
        invoke: (command) async => native.call(command),
        read: () async => null,
        write: (_) async {},
      );
      await policy.restore();
      final runtime = WorkspaceRuntime(policy: policy, onlineSteps: []);
      final player = _Player();
      final downloads = ValueNotifier(0);
      try {
        await runtime.unlock(confirmed: true);
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: WorkspaceControlsScope(
                runtime: runtime,
                player: player,
                activeDownloads: downloads,
                child: const LocalSettingsPage(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        for (final mode in WorkspaceMode.values) {
          await runtime.switchMode(mode);
          await tester.pumpAndSettle();
          final local = tester.getRect(
            find.byKey(const ValueKey('workspace-option-local')),
          );
          final online = tester.getRect(
            find.byKey(const ValueKey('workspace-option-online')),
          );
          expect(local.top, online.top);
          expect(local.width, online.width);
          expect(local.right, lessThan(online.left));
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await runtime.close();
        runtime.dispose();
        policy.dispose();
        native.dispose();
        player.currentTrack.dispose();
        downloads.dispose();
      }
    });
  });

  for (final fail in [false, true]) {
    testWidgets(
      'shared workspace card persists before adopting startup choice: fail=$fail',
      (tester) async {
        await tester.runAsync(() async {
          tester.view.physicalSize = fail
              ? const Size(844, 390)
              : const Size(320, 600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final native = NativeWorkspaceFixture();
          String? stored;
          bool failWrite = false;
          Completer<void>? entered, release;
          final policy = WorkspaceService(
            invoke: (command) async => native.call(command),
            read: () async => stored,
            write: (value) async {
              if (release != null) {
                entered!.complete();
                await release.future;
              }
              if (failWrite) throw StateError('fixture save failed');
              stored = value;
            },
          );
          await policy.restore();
          var starts = 0, stops = 0;
          final runtime = WorkspaceRuntime(
            policy: policy,
            onlineSteps: [
              WorkspaceStartupStep(
                WorkspaceNetworkCapability.download,
                (_, _) async {
                  starts++;
                },
                stop: () async {
                  stops++;
                },
              ),
            ],
          );
          final player = _Player(), downloads = ValueNotifier(0);
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
                home: Scaffold(
                  body: WorkspaceControlsScope(
                    runtime: runtime,
                    player: player,
                    activeDownloads: downloads,
                    child: const SingleChildScrollView(
                      child: RepaintBoundary(
                        key: ValueKey('workspace-card-paint'),
                        child: WorkspacePreferences(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          try {
            expect(
              find.byKey(const ValueKey('workspace-settings-card')),
              findsNothing,
            );
            await runtime.unlock(confirmed: true);
            await tester.pumpAndSettle();
            expect(starts, 0);
            final preference = find.byKey(
              const ValueKey('workspace-startup-preference'),
            );
            expect(
              find.ancestor(of: preference, matching: find.byType(BakaCard)),
              findsOneWidget,
            );
            expect(
              tester.widget<MiuixSwitchPreference>(preference).value,
              false,
            );
            final epoch = policy.snapshot!.epoch;
            final card = find.byKey(const ValueKey('workspace-settings-card'));
            final cardRect = tester.getRect(card);
            final beforePixels = await modePixels(tester);
            final titleColor = tester
                .widget<Text>(find.text(tr('记住上次工作区')))
                .style!
                .color;
            entered = Completer<void>();
            release = Completer<void>();
            failWrite = fail;
            await tester.tap(find.text(tr('记住上次工作区')));
            await entered.future;
            await tester.pump();
            expect(runtime.busy, true);
            expect(runtime.switching, false);
            expect(find.text(tr('正在切换工作区…')), findsNothing);
            expect(tester.getRect(card), cardRect);
            expect(runtime.mode, WorkspaceMode.local);
            expect(starts, 0);
            expect(stops, 0);
            expect(
              tester.widget<MiuixSwitchPreference>(preference).value,
              false,
            );
            expect(
              tester.widget<MiuixSwitchPreference>(preference).enabled,
              true,
            );
            expect(
              tester
                  .widget<AbsorbPointer>(
                    find.byKey(const ValueKey('workspace-settings-save-guard')),
                  )
                  .absorbing,
              true,
            );
            for (final milliseconds in [0, 16, 80, 200]) {
              await tester.pump(Duration(milliseconds: milliseconds));
              expect(await modePixels(tester), beforePixels);
              expect(
                tester.widget<Text>(find.text(tr('记住上次工作区'))).style!.color,
                titleColor,
              );
              expect(
                tester.widget<MiuixSwitch>(find.byType(MiuixSwitch)).enabled,
                true,
              );
            }
            await tester.tap(find.text(tr('记住上次工作区')), warnIfMissed: false);
            await tester.pump();
            expect(runtime.mode, WorkspaceMode.local);
            expect(starts, 0);
            release.complete();
            for (var i = 0; i < 200 && runtime.busy; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await tester.pump();
            }
            release = null;
            await tester.pumpAndSettle();
            expect(find.text(tr('正在切换工作区…')), findsNothing);
            if (fail) {
              expect(policy.operational, true);
              expect(policy.nativeFaultConfirmed, false);
              expect(policy.snapshot!.networkAllowed, false);
              expect(jsonDecode(stored!)['startupMode'], 'online');
              expect(find.text(tr('工作区设置保存失败')), findsOneWidget);
              expect(
                tester.widget<MiuixSwitchPreference>(preference).value,
                false,
              );
              expect(
                tester.widget<MiuixSwitchPreference>(preference).enabled,
                true,
              );
              failWrite = false;
              await tester.tap(find.text(tr('记住上次工作区')));
              await tester.pumpAndSettle();
              expect(
                tester.widget<MiuixSwitchPreference>(preference).value,
                true,
              );
              expect(jsonDecode(stored!)['startupMode'], 'rememberLast');
              expect(tester.getRect(card), cardRect);
              expect(starts, 0);
            } else {
              expect(
                tester.widget<MiuixSwitchPreference>(preference).value,
                true,
              );
              expect(jsonDecode(stored!)['startupMode'], 'rememberLast');
              expect(tester.getRect(card), cardRect);
              expect(policy.snapshot!.epoch, epoch);
              expect(starts, 0);
              await tester.tap(find.text(tr('在线音乐')));
              await tester.pumpAndSettle();
              expect(runtime.mode, WorkspaceMode.online);
              expect(starts, 1);
              downloads.value = 2;
              await tester.tap(find.text(tr('本地音乐')));
              await tester.pumpAndSettle();
              expect(
                find.text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [2])),
                findsOneWidget,
              );
              await tester.ensureVisible(find.text(tr('取消')));
              await tester.pumpAndSettle();
              await tester.tap(find.text(tr('取消')));
              await tester.pumpAndSettle();
              expect(runtime.mode, WorkspaceMode.online);
              expect(stops, 0);
              await tester.tap(find.text(tr('记住上次工作区')));
              await tester.pump();
              expect(find.text(tr('正在切换工作区…')), findsNothing);
              await tester.pumpAndSettle();
              expect(jsonDecode(stored!)['startupMode'], 'online');
              expect(runtime.mode, WorkspaceMode.online);
              expect(
                tester.widget<MiuixSwitchPreference>(preference).value,
                false,
              );
            }
            expect(tester.takeException(), isNull);
          } finally {
            if (release?.isCompleted == false) release!.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await runtime.close();
            runtime.dispose();
            policy.dispose();
            native.dispose();
            downloads.dispose();
            player.currentTrack.dispose();
          }
        });
      },
    );
  }
}
