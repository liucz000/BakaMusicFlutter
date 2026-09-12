import 'dart:convert';

import 'package:baka_music/desktop_lyrics/desktop_lyric_colors.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('custom colors survive JSON, unrelated patches and malformed data', () {
    final settings = DesktopLyricSettings.fromMap({
      'customPresets': {
        '0': {
          'color': 0xFF123456,
          'unsungColor': 0xFF654321,
          'backgroundColor': 0xFF112233,
        },
        '1': {'color': 'bad'},
        '99': {},
        'bad': {},
        '2': false,
      },
    });
    expect(settings.customPresets.length, 2);
    expect(settings.customPresets['1']!.sung, desktopLyricColorPresets[1].sung);
    final restored = DesktopLyricSettings.fromMap(
      jsonDecode(jsonEncode(settings.toMap())) as Map,
    ).patch({'fontSize': 18});
    expect(restored.customPresets['0']!.background, 0xFF112233);
    expect(restored.customPresets['0']!.sung, 0xFF123456);
    expect(restored.customPresets['0']!.unsung, 0xFF654321);
  });

  testWidgets('hex input, actual opacity and persistent tab selection', (
    tester,
  ) async {
    var settings = const DesktopLyricSettings(opacity: .2);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: Material(
            child: StatefulBuilder(
              builder: (context, setState) => DesktopLyricColors(
                settings: settings,
                editable: true,
                onChanged: (patch) =>
                    setState(() => settings = settings.patch(patch)),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.longPress(find.byTooltip('已播放 / 未播放：冰蓝 / 白色'));
      await tester.pumpAndSettle();
    }

    Future<void> tap(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    Color preview() =>
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('lyric-color-preview')),
                    )
                    .decoration
                as BoxDecoration)
            .color!;
    final hex = find.byKey(const ValueKey('lyric-color-hex'));
    await open();
    expect(preview().a, closeTo(.2, .001));
    final colorPanelHeight = tester.getSize(find.byType(Column).first).height;
    await tap('背景');
    expect(find.byType(MiuixSlider), findsNothing);
    expect(find.textContaining('背景不透明度'), findsNothing);
    expect(tester.getSize(find.byType(Column).first).height, colorPanelHeight);
    await tester.ensureVisible(hex);
    await tester.enterText(hex, '#123456');
    await tester.pumpAndSettle();
    expect(preview().toARGB32() & 0xFFFFFF, 0x123456);
    await tester.enterText(hex, 'GG0000');
    await tester.pumpAndSettle();
    expect(find.text('请输入 6 位十六进制颜色'), findsOneWidget);
    expect(
      tester
          .widget<MiuixButton>(find.widgetWithText(MiuixButton, '保存并应用'))
          .onPressed,
      isNull,
    );
    await tap('取消');
    expect(settings.backgroundColor, 0xFF000000);
    settings = DesktopLyricSettings.fromMap(
      jsonDecode(jsonEncode(settings.toMap())) as Map,
    );
    expect(settings.colorEditorTab, 2);
    await open();
    expect(tester.widget<TextField>(hex).controller!.text, '000000');
    expect(find.byType(MiuixSlider), findsNothing);
    await tester.ensureVisible(hex);
    await tester.enterText(hex, '0xabcdef');
    await tester.pumpAndSettle();
    expect(preview().a, closeTo(.2, .001));
    await tap('保存并应用');
    expect(settings.backgroundColor, 0xFFABCDEF);
    expect(settings.opacity, .2);
    expect(settings.customPresets['0']!.background, 0xFFABCDEF);
    await open();
    expect(preview().a, closeTo(.2, .001));
    expect(find.textContaining('背景不透明度'), findsNothing);
    await tap('未播放');
    expect(tester.widget<TextField>(hex).controller!.text, 'FFFFFF');
    await tap('取消');
    await open();
    final tabs = find.byKey(const ValueKey('lyric-color-tabs'));
    final selected = find.ancestor(
      of: find.descendant(of: tabs, matching: find.text('未播放')),
      matching: find.byType(Semantics),
    );
    expect(
      selected.evaluate().map(
        (e) => (e.widget as Semantics).properties.selected,
      ),
      contains(true),
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(800, 600),
    const Size(320, 740),
    const Size(740, 360),
  ]) {
    testWidgets(
      'long press drafts, cancel, save, reselect and reset one preset at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var settings = const DesktopLyricSettings();
        var writes = 0;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Material(
                child: StatefulBuilder(
                  builder: (context, setState) => DesktopLyricColors(
                    settings: settings,
                    editable: true,
                    onChanged: (patch) {
                      setState(() {
                        settings = settings.patch(patch);
                        writes++;
                      });
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        final preset = find.byTooltip('已播放 / 未播放：冰蓝 / 白色');
        Future<void> open() async {
          await tester.longPress(preset);
          await tester.pumpAndSettle();
          expect(find.text('自定义预设 1'), findsOneWidget);
          final tabs = find.byKey(const ValueKey('lyric-color-tabs'));
          final labels = ['已播放', '未播放', '背景'].map(
            (label) => find.descendant(of: tabs, matching: find.text(label)),
          );
          expect(
            labels.map((label) => tester.getCenter(label).dy).toSet().length,
            1,
          );
        }

        Future<void> chooseRed() async {
          await tester.ensureVisible(
            find.byKey(const ValueKey('lyric-color-hue')),
          );
          await tester.pumpAndSettle();
          final hue = tester.getRect(
            find.byKey(const ValueKey('lyric-color-hue')),
          );
          await tester.tapAt(Offset(hue.left + .01, hue.center.dy));
          await tester.pumpAndSettle();
          await tester.ensureVisible(
            find.byKey(const ValueKey('lyric-color-plane')),
          );
          await tester.pumpAndSettle();
          final plane = tester.getRect(
            find.byKey(const ValueKey('lyric-color-plane')),
          );
          await tester.tapAt(Offset(plane.right - .01, plane.center.dy));
          await tester.pumpAndSettle();
        }

        await open();
        await chooseRed();
        await tester.ensureVisible(find.text('取消'));
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(writes, 0);
        await open();
        await chooseRed();
        await tester.ensureVisible(find.text('背景'));
        await tester.tap(find.text('背景'));
        await tester.pumpAndSettle();
        await chooseRed();
        await tester.ensureVisible(find.text('保存并应用'));
        await tester.tap(find.text('保存并应用'));
        await tester.pumpAndSettle();
        expect(settings.color, 0xFFFF0000);
        expect(settings.unsungColor, 0xFFFFFFFF);
        expect(settings.backgroundColor, 0xFFFF0000);
        expect(settings.customPresets['0']!.background, 0xFFFF0000);
        await tester.tap(find.byTooltip('已播放 / 未播放：金黄 / 淡蓝'));
        await tester.pump();
        await tester.tap(preset);
        await tester.pump();
        expect(settings.color, 0xFFFF0000);
        await open();
        await tester.ensureVisible(find.byTooltip('恢复本组默认'));
        await tester.tap(find.byTooltip('恢复本组默认'));
        await tester.pumpAndSettle();
        expect(settings.customPresets, isEmpty);
        expect(settings.color, 0xFF8CE9FF);
        expect(settings.backgroundColor, 0xFF000000);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
