import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:baka_music/ui/shell/workspace_home.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/features/settings/workspace_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'workspace_service_test.dart' show NativeWorkspaceFixture;

class _Player extends Fake implements PlayerService {
  @override
  String? get continuablePlaybackSession => null;
  @override
  final currentTrack = ValueNotifier<Track?>(null);
}

class _Page extends StatefulWidget {
  const _Page({required this.name, required this.created, required this.input});
  final String name;
  final List<String> created;
  final TextEditingController input;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.name);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ListView(
      children: [
        TextField(
          key: ValueKey('${widget.name}-input'),
          controller: widget.input,
        ),
        const WorkspacePreferences(),
      ],
    ),
  );
}

DownloadTask task(String id, DownloadTaskState state) => DownloadTask(
  id: id,
  track: Track(providerId: 'fixture', id: id, title: id),
  url: '',
  quality: '',
  filePath: '',
  state: state,
  receivedBytes: 0,
  totalBytes: 0,
);

void main() {
  for (final fail in [false, true]) {
    testWidgets(
      'application workspace home is lazy and retains both shells: startup fails=$fail',
      (tester) async {
        await tester.runAsync(() async {
          final native = NativeWorkspaceFixture();
          final policy = WorkspaceService(
            invoke: (command) async => native.call(command),
            read: () async => null,
            write: (_) async {},
          );
          await policy.restore();
          final started = Completer<void>(), release = Completer<void>();
          var starts = 0, stops = 0, reads = 0;
          final runtime = WorkspaceRuntime(
            policy: policy,
            onlineSteps: [
              WorkspaceStartupStep(
                WorkspaceNetworkCapability.download,
                (_, _) async {
                  starts++;
                  if (!started.isCompleted) started.complete();
                  await release.future;
                  if (fail) throw StateError('fixture startup failure');
                },
                stop: () async {
                  stops++;
                },
              ),
            ],
          );
          final downloads = ValueNotifier<List<DownloadTask>>([
            task('queued', DownloadTaskState.queued),
            task('active', DownloadTaskState.downloading),
            task('done', DownloadTaskState.completed),
            task('failed', DownloadTaskState.failed),
          ]);
          final player = _Player();
          final created = <String>[];
          final inputs = [TextEditingController(), TextEditingController()];
          Widget page(String name, int index) =>
              _Page(name: name, created: created, input: inputs[index]);
          await tester.pumpWidget(
            MiuixSystemTheme(
              child: MaterialApp(
                theme: ThemeData(pageTransitionsTheme: appPageTransitionsTheme),
                home: WorkspaceHome(
                  runtime: runtime,
                  player: player,
                  localBuilder: (_) => page('local', 0),
                  onlineBuilder: (_) => page('online', 1),
                  downloadTasks: () {
                    reads++;
                    return downloads;
                  },
                ),
              ),
            ),
          );
          try {
            expect(created, ['local']);
            expect(reads, 0);
            expect(
              find.byKey(const ValueKey('workspace-mode-control')),
              findsNothing,
            );
            await tester.enterText(
              find.byKey(const ValueKey('local-input')),
              'local draft',
            );
            await runtime.unlock(confirmed: true);
            await tester.pumpAndSettle();
            expect(starts, 0);
            expect(reads, 0);
            final originalEpoch = policy.snapshot!.epoch;
            await tester.tap(find.text(tr('本地音乐')));
            await tester.pumpAndSettle();
            expect(policy.snapshot!.epoch, originalEpoch);
            await tester.tap(find.text(tr('在线音乐')));
            await started.future;
            await tester.pump();
            expect(created, ['local']);
            expect(reads, 0);
            expect(
              tester
                  .widget<Semantics>(
                    find
                        .descendant(
                          of: find.byKey(
                            const ValueKey('workspace-option-local'),
                          ),
                          matching: find.byType(Semantics),
                        )
                        .first,
                  )
                  .properties
                  .selected,
              true,
            );
            release.complete();
            for (var i = 0; i < 200 && runtime.busy; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await tester.pump();
            }
            await tester.pumpAndSettle();
            expect(runtime.busy, false);
            if (fail) {
              expect(runtime.mode, WorkspaceMode.local);
              expect(policy.snapshot!.networkAllowed, false);
              expect(created, ['local']);
              expect(reads, 0);
              expect(find.text(tr('工作区切换失败，请重试。')), findsOneWidget);
              expect(stops, 1);
            } else {
              expect(created, ['local', 'online']);
              expect(reads, greaterThan(0));
              await tester.enterText(
                find.byKey(const ValueKey('online-input')),
                'online draft',
              );
              await tester.tap(find.text(tr('本地音乐')));
              await tester.pumpAndSettle();
              expect(
                find.text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [2])),
                findsOneWidget,
              );
              downloads.value = [task('active', DownloadTaskState.downloading)];
              await tester.pumpAndSettle();
              expect(
                find.text(tr('切换后暂停 {0} 个下载任务，保留下载进度。', [1])),
                findsOneWidget,
              );
              await tester.tap(find.text(tr('暂停联网并切换')));
              await tester.pumpAndSettle();
              expect(runtime.mode, WorkspaceMode.local);
              expect(inputs[0].text, 'local draft');
              expect(stops, 1);
              final localReads = reads;
              downloads.value = [];
              await tester.pump();
              expect(reads, localReads);
              await tester.tap(find.text(tr('在线音乐')));
              await tester.pumpAndSettle();
              expect(runtime.mode, WorkspaceMode.online);
              expect(inputs[1].text, 'online draft');
              expect(created, ['local', 'online']);
              expect(starts, 2);
            }
            expect(tester.takeException(), isNull);
          } finally {
            if (!release.isCompleted) release.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await runtime.close();
            runtime.dispose();
            policy.dispose();
            native.dispose();
            downloads.dispose();
            player.currentTrack.dispose();
            for (final input in inputs) {
              input.dispose();
            }
          }
        });
      },
    );
  }
}
