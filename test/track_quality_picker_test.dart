import 'package:flutter_miuix/miuix.dart';
import 'package:baka_music/ui/adaptive/adaptive_sheet.dart';

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/track_quality_picker.dart';
import 'package:baka_music/download/download_service.dart';

void main() {
  final track = Track(providerId: 'fixture', id: 42, title: 'Song');
  testWidgets(
    'failed quality load retries fresh without a header refresh button',
    (tester) async {
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackQualityPicker(
              title: 'Quality',
              load: () async => throw StateError('transient failure'),
              refresh: () async {
                refreshes++;
                return (track, const [TrackQualityChoice('flac', '24 MB')]);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('24 MB'), findsOneWidget);
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'title refresh retains rows, blocks duplicates and recovers after failure',
    (tester) async {
      final initial = Completer<(Track, List<TrackQualityChoice>)>();
      final pending = Completer<(Track, List<TrackQualityChoice>)>();
      var refreshes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackQualityPicker(
              title: 'Quality',
              load: () => initial.future,
              refresh: () {
                refreshes++;
                return refreshes == 1
                    ? pending.future
                    : Future.value((
                        track,
                        const [TrackQualityChoice('master', '48 MB')],
                      ));
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Quality'));
      expect(refreshes, 0);
      initial.complete((track, const [TrackQualityChoice('flac', '24 MB')]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quality'));
      await tester.pump();
      expect(find.text('24 MB'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Quality'));
      expect(refreshes, 1);
      pending.completeError(StateError('transient failure'));
      await tester.pumpAndSettle();
      expect(find.text('24 MB'), findsOneWidget);
      await tester.tap(find.text('Quality'));
      await tester.pumpAndSettle();
      expect(refreshes, 2);
      expect(find.text('48 MB'), findsOneWidget);
      expect(find.text('24 MB'), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'only title text refreshes and pressing it paints no grey block',
    (tester) async {
      var refreshes = 0;
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: boundaryKey,
              child: TrackQualityPicker(
                title: 'Quality',
                load: () async =>
                    (track, const [TrackQualityChoice('flac', '24 MB')]),
                refresh: () async {
                  refreshes++;
                  return (track, const [TrackQualityChoice('flac', '24 MB')]);
                },
                playbackDetails: const Text('details'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final title = find.text('Quality');
      final textBounds = tester.getRect(title);
      await tester.tapAt(Offset(textBounds.right + 20, textBounds.center.dy));
      await tester.pumpAndSettle();
      expect(refreshes, 0);
      Future<List<int>> pixels() async => (await tester.runAsync(() async {
        final boundary =
            boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final result = bytes!.buffer.asUint8List().toList();
        image.dispose();
        return result;
      }))!;
      final before = await pixels();
      final gesture = await tester.startGesture(textBounds.center);
      await tester.pump(const Duration(milliseconds: 100));
      expect(await pixels(), before);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    },
  );
  for (final size in [const Size(320, 640), const Size(720, 360)]) {
    testWidgets('secondary actions remain in title bar at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TrackQualityPicker(
              title: '播放音质',
              load: () async => (
                track,
                const [
                  TrackQualityChoice('flac', '24 MB'),
                  TrackQualityChoice('320k', '8 MB'),
                ],
              ),
              refresh: () async =>
                  (track, const [TrackQualityChoice('flac', '24 MB')]),
              playbackDetails: const Text('details'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('刷新'), findsNothing);
      final details = find.byTooltip('播放详情');
      final titleY = tester.getCenter(find.text('播放音质')).dy;
      expect(tester.getCenter(details).dy, closeTo(titleY, .1));
      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsNothing);
      expect(
        tester.getTopRight(find.text('24 MB')).dx,
        closeTo(tester.getTopRight(find.text('8 MB')).dx, .1),
      );
      expect(tester.takeException(), isNull);
    });
  }
  for (final brightness in Brightness.values) {
    testWidgets(
      'quality and nested details use app colors under dark player: $brightness',
      (tester) async {
        final base = MiuixThemeData.of(brightness);
        final appTheme = base.copyWith(
          colors: base.colors.copy(
            surface: brightness == Brightness.light
                ? const Color(0xfff2e8df)
                : const Color(0xff29332e),
          ),
        );
        const detailKey = Key('detail-colors');
        await tester.pumpWidget(
          MiuixTheme(
            data: appTheme,
            child: MaterialApp(
              home: Theme(
                data: ThemeData.dark(),
                child: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      child: const Text('open themed'),
                      onPressed: () => showAppAdaptiveSheet<void>(
                        context,
                        builder: (_) => TrackQualityPicker(
                          title: '播放音质',
                          selected: 'flac',
                          load: () async => (
                            track,
                            const [TrackQualityChoice('flac', '24 MB')],
                          ),
                          playbackDetails: const SizedBox(
                            key: detailKey,
                            height: 80,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open themed'));
        await tester.pumpAndSettle();
        void verify(Finder target) {
          final context = tester.element(target);
          final theme = Theme.of(context);
          expect(theme.brightness, brightness);
          expect(theme.colorScheme.surface, appTheme.colors.surface);
          expect(theme.colorScheme.onSurface, appTheme.colors.onSurface);
          expect(
            theme.colorScheme.surfaceContainer,
            appTheme.colors.surfaceContainer,
          );
          final surfaces = tester.widgetList<Material>(
            find.ancestor(of: target, matching: find.byType(Material)),
          );
          expect(
            surfaces.any((m) => m.color == appTheme.colors.surface),
            isTrue,
          );
        }

        verify(find.byType(TrackQualityPicker));
        await tester.tap(find.byTooltip('播放详情'));
        await tester.pumpAndSettle();
        verify(find.byKey(detailKey));
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        verify(find.byType(TrackQualityPicker));
        expect(find.text('24 MB'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('playback details open on demand and preserve quality choices', (
    tester,
  ) async {
    var loads = 0;
    var builds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrackQualityPicker(
            title: '播放音质',
            selected: 'flac',
            load: () async {
              loads++;
              return (track, const [TrackQualityChoice('flac', '24 MB')]);
            },
            playbackDetails: Builder(
              builder: (_) {
                builds++;
                return const Text('detail fixture');
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(builds, 0);
    expect(find.text('detail fixture'), findsNothing);
    await tester.tap(find.byTooltip('播放详情'));
    await tester.pumpAndSettle();
    expect(find.text('detail fixture'), findsOneWidget);
    expect(builds, greaterThan(0));
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    expect(find.text('detail fixture'), findsNothing);
    expect(find.text('24 MB'), findsOneWidget);
    expect(loads, 1);
  });
  testWidgets(
    'quality sheet shows sizes without any icons and returns selection',
    (tester) async {
      (Track, String)? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('open'),
                onPressed: () async {
                  selected = await showModalBottomSheet<(Track, String)>(
                    context: context,
                    builder: (_) => TrackQualityPicker(
                      title: '下载音质',
                      selected: '320k',
                      load: () async => (
                        track,
                        const [
                          TrackQualityChoice('flac', '24.80 MB'),
                          TrackQualityChoice('320k', '8.40 MB'),
                          TrackQualityChoice('96k', '2.40 MB'),
                          TrackQualityChoice('128k', ''),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('24.80 MB'), findsOneWidget);
      expect(find.text('8.40 MB'), findsOneWidget);
      expect(find.text('流畅音质 96K'), findsOneWidget);
      expect(find.text('大小未知'), findsOneWidget);
      expect(find.byType(Icon), findsNothing);
      await tester.tap(find.text('24.80 MB'));
      await tester.pumpAndSettle();
      expect(selected?.$2, 'flac');
      expect(selected?.$1, same(track));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('loading and error offer retry without invented sizes', (
    tester,
  ) async {
    var calls = 0;
    final pending = Completer<(Track, List<TrackQualityChoice>)>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TrackQualityPicker(
            title: '播放音质',
            load: () {
              calls++;
              return calls == 1
                  ? pending.future
                  : Future.value((track, <TrackQualityChoice>[]));
            },
          ),
        ),
      ),
    );
    expect(find.text('正在获取音质与大小…'), findsOneWidget);
    pending.completeError(StateError('fixture failure'));
    await tester.pumpAndSettle();
    expect(find.text('音质信息获取失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('暂无可用音质'), findsOneWidget);
    expect(calls, 2);
  });
  test('download quality survives persistence and retry copies; legacy stays automatic', () {
    final task = DownloadTask(
      id: 'fixture',
      track: track,
      url: '',
      quality: 'flac',
      requestedQuality: 'flac',
      filePath: 'song',
      state: DownloadTaskState.queued,
      receivedBytes: 0,
      totalBytes: 0,
      generation: '3',
    );
    final restored = DownloadTask.fromJson(task.toJson())
        .copyWith(state: DownloadTaskState.failed);
    expect(restored.requestedQuality, 'flac');
    expect(restored.quality, 'flac');
    expect(restored.generation, '3');
    final legacy = task.toJson()..remove('requestedQuality');
    expect(DownloadTask.fromJson(legacy).requestedQuality, isNull);
    expect(DownloadTask.fromJson(legacy).generation, '3');
  });

  test('download ledger persists native phase and normalizes legacy state', () {
    final task = DownloadTask(
      id: 'fixture',
      track: track,
      url: 'https://example.test/song.mp3',
      quality: 'flac',
      filePath: 'song.mp3',
      state: DownloadTaskState.downloading,
      receivedBytes: 4,
      totalBytes: 8,
      nativePhase: DownloadNativePhase.resolving,
    );
    final restored = DownloadTask.fromJson(task.toJson());
    expect(restored.nativePhase, DownloadNativePhase.resolving);
    expect(
      task.copyWith(state: DownloadTaskState.failed).nativePhase,
      DownloadNativePhase.failed,
    );

    final legacy = task.toJson()..remove('nativePhase');
    expect(
      DownloadTask.fromJson(legacy).nativePhase,
      DownloadNativePhase.transferring,
    );

    final mismatchedTerminal = task.toJson()
      ..['state'] = DownloadTaskState.completed.name
      ..['nativePhase'] = DownloadNativePhase.transferring.name;
    expect(
      DownloadTask.fromJson(mismatchedTerminal).nativePhase,
      DownloadNativePhase.completed,
    );
  });
}
