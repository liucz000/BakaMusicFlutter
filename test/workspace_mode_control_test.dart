import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:baka_music/widgets/workspace_mode_control.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class _Player extends Fake implements PlayerService {
  String? session;
  @override
  String? get continuablePlaybackSession => session;
  @override
  final currentTrack = ValueNotifier<Track?>(null);
}

class _Harness {
  final native = NativeWorkspaceFixture();
  final player = _Player();
  final downloads = ValueNotifier(0);
  final commands = <Map<String, Object?>>[];
  int starts = 0, stops = 0;
  bool failStart = false;
  Completer<void>? startBarrier;
  late final policy = WorkspaceService(
    invoke: (command) async {
      commands.add(Map.of(command));
      return native.call(command);
    },
    read: () async => null,
    write: (_) async {},
  );
  late final WorkspaceRuntime runtime;

  Future<void> open() async {
    await policy.restore();
    runtime = WorkspaceRuntime(
      policy: policy,
      onlineSteps: [
        WorkspaceStartupStep(
          WorkspaceNetworkCapability.download,
          (_, _) async {
            starts++;
            await startBarrier?.future;
            if (failStart) throw StateError('fixture startup unavailable');
          },
          stop: () async {
            stops++;
          },
        ),
      ],
    );
    addTearDown(() async {
      if (startBarrier?.isCompleted == false) startBarrier!.complete();
      await runtime.close();
      runtime.dispose();
      policy.dispose();
      native.dispose();
      downloads.dispose();
      player.currentTrack.dispose();
    });
  }

  Future<void> mount(WidgetTester tester) => tester.pumpWidget(
    MiuixSystemTheme(
      child: MaterialApp(
        home: Scaffold(
          body: WorkspaceModeControl(
            runtime: runtime,
            player: player,
            activeDownloads: downloads,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'locked mode hides control; idle switch is direct and debounced',
    (tester) async {
      await tester.runAsync(() async {
        final h = _Harness();
        await h.open();
        await h.mount(tester);
        expect(
          find.byKey(const ValueKey('workspace-mode-control')),
          findsNothing,
        );
        await h.runtime.unlock(confirmed: true);
        await tester.pump();
        expect(find.text(tr('本地音乐')), findsOneWidget);
        final semantics = tester.ensureSemantics();
        try {
          expect(
            tester
                .getSemantics(find.text(tr('本地音乐')))
                .getSemanticsData()
                .flagsCollection
                .isSelected
                .toBoolOrNull(),
            true,
          );
          expect(
            tester
                .getSemantics(find.text(tr('在线音乐')))
                .getSemanticsData()
                .flagsCollection
                .isSelected
                .toBoolOrNull(),
            false,
          );
        } finally {
          semantics.dispose();
        }
        h.startBarrier = Completer<void>();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pump();
        expect(h.starts, 1);
        expect(h.runtime.busy, true);
        expect(find.text(tr('正在切换工作区…')), findsOneWidget);
        h.startBarrier!.complete();
        await (() async {
          while (h.runtime.busy ||
              tester
                      .widget<TextButton>(
                        find.descendant(
                          of: find.byKey(
                            const ValueKey('workspace-option-online'),
                          ),
                          matching: find.byType(TextButton),
                        ),
                      )
                      .onPressed ==
                  null) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
            await tester.pump();
          }
        })().timeout(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(h.runtime.mode, WorkspaceMode.online);
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pumpAndSettle();
        await (() async {
          while (h.runtime.busy || h.runtime.mode != WorkspaceMode.local) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
            await tester.pump();
          }
        })().timeout(const Duration(seconds: 3));
        expect(h.runtime.mode, WorkspaceMode.local);
        expect(h.stops, 1);
        expect(find.text(tr('暂停联网并切换')), findsNothing);
        await h.policy.restoreLocalOnly();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('workspace-mode-control')),
          findsNothing,
        );
        await h.runtime.close();
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets(
    'startup fallback error is visible without a UI request and clears after retry',
    (tester) async {
      await tester.runAsync(() async {
        final h = _Harness();
        await h.open();
        await h.runtime.unlock(confirmed: true);
        h.failStart = true;
        await expectLater(
          h.runtime.switchMode(WorkspaceMode.online),
          throwsA(isA<WorkspaceRuntimeFailure>()),
        );
        await h.mount(tester);
        expect(h.runtime.mode, WorkspaceMode.local);
        expect(find.text(tr('工作区切换失败，请重试。')), findsOneWidget);
        expect(
          find.textContaining('fixture startup unavailable'),
          findsNothing,
        );
        h.failStart = false;
        await tester.tap(find.text(tr('在线音乐')));
        await tester.pumpAndSettle();
        expect(h.runtime.mode, WorkspaceMode.online);
        expect(find.text(tr('工作区切换失败，请重试。')), findsNothing);
        await h.runtime.close();
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets(
    'download count stays live; cancel and barrier dismissal preserve online',
    (tester) async {
      await tester.runAsync(() async {
        final h = _Harness();
        await h.open();
        await h.runtime.unlock(confirmed: true);
        await h.runtime.switchMode(WorkspaceMode.online);
        h.downloads.value = 2;
        await h.mount(tester);
        final epoch = h.policy.snapshot!.epoch;
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(tr('只听完当前曲')), findsNothing);
        expect(find.text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [2])), findsOneWidget);
        h.downloads.value = 3;
        await tester.pump();
        expect(find.text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [3])), findsOneWidget);
        await tester.tap(find.text(tr('取消')));
        await tester.pumpAndSettle();
        expect(h.policy.snapshot!.epoch, epoch);
        expect(h.stops, 0);
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(h.policy.snapshot!.epoch, epoch);
        expect(h.stops, 0);
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('暂停联网并切换')));
        await tester.pumpAndSettle();
        expect(h.runtime.mode, WorkspaceMode.local);
        expect(h.policy.snapshot!.networkAllowed, false);
        expect(h.stops, 1);
        await h.runtime.close();
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets(
    'expired captured song fails closed and shows no native diagnostics',
    (tester) async {
      await tester.runAsync(() async {
        final h = _Harness();
        await h.open();
        await h.runtime.unlock(confirmed: true);
        await h.runtime.switchMode(WorkspaceMode.online);
        h.player.session = 'expired-session';
        h.player.currentTrack.value = Track(
          providerId: 'remote',
          id: 1,
          title: 'Original song',
        );
        await h.mount(tester);
        await tester.tap(
          find.text(
            tr(h.runtime.mode == WorkspaceMode.local ? '在线音乐' : '本地音乐'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Original song'), findsOneWidget);
        h.player.session = 'replacement-session';
        await tester.tap(find.text(tr('只听完当前曲')));
        await tester.pumpAndSettle();
        expect(h.runtime.mode, WorkspaceMode.online);
        expect(h.policy.snapshot!.networkAllowed, true);
        expect(h.stops, 0);
        expect(find.text(tr('工作区切换失败，请重试。')), findsOneWidget);
        final continuation = h.commands.lastWhere(
          (command) =>
              (command['transition'] as Map?)?['type'] == 'continueCurrent',
        );
        expect(
          (continuation['transition'] as Map)['playbackSession'],
          'expired-session',
        );
        expect(
          find.textContaining('playback_installation_expired'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await h.runtime.close();
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );
  for (final dark in [false, true]) {
    for (final size in [const Size(320, 600), const Size(844, 390)]) {
      testWidgets(
        'switch choices remain reachable at 200 percent: $size dark=$dark',
        (tester) async {
          await tester.runAsync(() async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.binding.platformDispatcher.platformBrightnessTestValue = dark
                ? Brightness.dark
                : Brightness.light;
            addTearDown(() {
              tester.view.reset();
              tester.binding.platformDispatcher
                  .clearPlatformBrightnessTestValue();
            });
            final h = _Harness();
            await h.open();
            await h.runtime.unlock(confirmed: true);
            await h.runtime.switchMode(WorkspaceMode.online);
            h.downloads.value = 4;
            h.player.session = 'display-only';
            h.player.currentTrack.value = Track(
              providerId: 'remote',
              id: 1,
              title: 'A long song title that can wrap across several lines',
            );
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      textScaler: const TextScaler.linear(2),
                      viewInsets: const EdgeInsets.only(bottom: 120),
                    ),
                    child: child!,
                  ),
                  home: Scaffold(
                    body: WorkspaceModeControl(
                      runtime: h.runtime,
                      player: h.player,
                      activeDownloads: h.downloads,
                    ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text(tr('本地音乐')));
            await tester.pumpAndSettle();
            expect(find.text(tr('暂停联网并切换')), findsOneWidget);
            expect(find.text(tr('只听完当前曲')), findsOneWidget);
            await tester.ensureVisible(find.text(tr('取消')));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await tester.tap(find.text(tr('取消')));
            await tester.pumpAndSettle();
            expect(h.runtime.mode, WorkspaceMode.online);
            expect(h.stops, 0);
            await h.runtime.close();
            await tester.pumpWidget(const SizedBox.shrink());
          });
        },
      );
    }
  }
}
