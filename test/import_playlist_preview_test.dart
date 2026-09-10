import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/library/import_playlist_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in [
    const Size(320, 568),
    const Size(390, 844),
    const Size(844, 390),
  ]) {
    for (final scale in [1.0, 2.0]) {
      for (final dark in [false, true]) {
        testWidgets(
          'import actions stay separate $size scale=$scale dark=$dark',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            tester.platformDispatcher.platformBrightnessTestValue = dark
                ? Brightness.dark
                : Brightness.light;
            addTearDown(
              tester.platformDispatcher.clearPlatformBrightnessTestValue,
            );
            final boundary = GlobalKey();
            var saved = 0, opened = 0, continued = 0;
            await tester.pumpWidget(
              MiuixSystemTheme(
                child: MaterialApp(
                  theme: ThemeData(
                    brightness: dark ? Brightness.dark : Brightness.light,
                  ),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  ),
                  home: RepaintBoundary(
                    key: boundary,
                    child: MiuixScaffold(
                      topBar: const MiuixSmallTopAppBar(title: '导入歌单'),
                      content: (padding) => ListView(
                        padding: padding.add(const EdgeInsets.all(16)),
                        children: [
                          ImportPlaylistPreview(
                            sheet: {
                              'title': '我喜欢的音乐与那些值得珍藏的时刻',
                              'artist': '歌单创建者',
                              'description': '收藏每一个值得反复聆听的声音。',
                              'worksNum': 1930,
                              'musicList': List.filled(1928, null),
                            },
                            busy: false,
                            saved: false,
                            onSave: () => saved++,
                            onOpen: () => opened++,
                            onContinue: () => continued++,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            final save = find.byKey(const ValueKey('import-save'));
            final open = find.byKey(const ValueKey('import-open'));
            final next = find.byKey(const ValueKey('import-continue'));
            expect(
              tester.getRect(save).bottom + 12,
              lessThanOrEqualTo(tester.getRect(open).top + .01),
            );
            expect(
              tester.getRect(open).bottom + 12,
              lessThanOrEqualTo(tester.getRect(next).top + .01),
            );
            expect(find.text('1928 首歌曲'), findsOneWidget);
            expect(find.textContaining('来源标注 1930 首'), findsOneWidget);
            if (size == const Size(390, 844) &&
                scale == 1 &&
                Platform.environment['BAKA_CAPTURE_IMPORT'] == '1') {
              await tester.runAsync(() async {
                final image =
                    await (boundary.currentContext!.findRenderObject()
                            as RenderRepaintBoundary)
                        .toImage();
                final bytes = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                final dir = Directory('artifacts/import-playlist')
                  ..createSync(recursive: true);
                await File('${dir.path}/preview-${dark ? 'dark' : 'light'}.png')
                    .writeAsBytes(bytes!.buffer.asUint8List());
                image.dispose();
              });
            }
            for (final finder in [save, open, next]) {
              await tester.ensureVisible(finder);
              await tester.pumpAndSettle();
              await tester.tap(finder);
              await tester.pumpAndSettle();
            }
            expect([saved, opened, continued], [1, 1, 1]);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('busy and saved states disable only appropriate actions', (
    tester,
  ) async {
    Future<void> mount({required bool busy, required bool saved}) async {
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: ImportPlaylistPreview(
                sheet: {
                  'title': '我喜欢',
                  'musicList': [1],
                },
                busy: busy,
                saved: saved,
                onSave: () {},
                onOpen: () {},
                onContinue: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount(busy: true, saved: false);
    expect(find.text('正在保存…'), findsOneWidget);
    expect(
      tester
          .widgetList<MiuixButton>(find.byType(MiuixButton))
          .every((b) => b.onPressed == null),
      isTrue,
    );
    await mount(busy: false, saved: true);
    expect(find.text('已保存到音乐库'), findsOneWidget);
    expect(
      tester
          .widget<MiuixButton>(find.byKey(const ValueKey('import-save')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<MiuixButton>(find.byKey(const ValueKey('import-open')))
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });
}
