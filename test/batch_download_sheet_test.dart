import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/widgets/batch_download_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

Track track(int i, {String platform = 'test'}) =>
    Track(providerId: platform, id: i, title: 'Song $i');

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('header follows $brightness theme without list divider', (
      tester,
    ) async {
      final theme = MiuixThemeData.of(brightness);
      await tester.pumpWidget(
        MiuixTheme(
          data: theme,
          child: MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showBatchDownloadSheet(
                    context,
                    load: (_) async => [track(1), track(2)],
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final title = tester.widget<Text>(find.text('批量下载'));
      expect(title.style?.color, theme.colors.onSurface);
      final selectAll = tester.widget<Text>(find.text('全选'));
      expect(selectAll.style?.color, theme.colors.onSurface);
      expect(find.text('已选 2 / 2 首'), findsOneWidget);
      expect(find.text('Song 1'), findsOneWidget);
      expect(find.byType(MiuixHorizontalDivider), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(BatchDownloadSheet), findsNothing);
    });
  }

  testWidgets(
    'filters local songs, selects all and disables empty submission',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BatchDownloadSheet(
              load: (_) async => [track(1), track(2), track(3, platform: '本地')],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Song 3'), findsNothing);
      expect(find.text('下载 2 首'), findsOneWidget);
      await tester.tap(find.text('已选 2 / 2 首'));
      await tester.pump();
      expect(
        tester.widget<MiuixButton>(find.byType(MiuixButton)).onPressed,
        isNull,
      );
      await tester.tap(find.text('Song 2'));
      await tester.pump();
      expect(find.text('下载 1 首'), findsOneWidget);
    },
  );

  testWidgets('returns selected songs and exact chosen quality', (
    tester,
  ) async {
    (List<Track>, String)? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showModalBottomSheet<(List<Track>, String)>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => BatchDownloadSheet(
                    load: (_) async => [track(1), track(2)],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Song 1'));
    await tester.tap(find.text('下载音质'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('高清音质 FLAC').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载 1 首'));
    await tester.pumpAndSettle();
    expect(result!.$1.single.id, 2);
    expect(result!.$2, 'flac');
  });

  testWidgets('loading failure is retryable and never submits partial data', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BatchDownloadSheet(
            load: (_) async {
              if (attempts++ == 0) throw StateError('page failed');
              return [track(1)];
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载 1 首'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('下载 1 首'), findsOneWidget);
  });

  testWidgets('disposal cancels loading and ignores late results', (
    tester,
  ) async {
    final completer = Completer<List<Track>>();
    late bool Function() cancelled;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BatchDownloadSheet(
            load: (check) {
              cancelled = check;
              return completer.future;
            },
          ),
        ),
      ),
    );
    expect(cancelled(), isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(cancelled(), isTrue);
    completer.complete([track(1)]);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large selection is lazily rendered', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BatchDownloadSheet(
            load: (_) async => List.generate(10000, track),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载 10000 首'), findsOneWidget);
    expect(
      find.byType(MiuixCheckbox).evaluate().length,
      inExclusiveRange(1, 30),
    );
    expect(tester.takeException(), isNull);
  });
}
