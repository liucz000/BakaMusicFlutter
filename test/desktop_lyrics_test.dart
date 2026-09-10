import 'dart:async';

import 'package:baka_music/data/lyric/lyric_line.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_settings.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_overlay.dart';
import 'package:baka_music/desktop_lyrics/desktop_lyric_colors.dart';
import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:baka_music/lyric/karaoke_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('settings clamp corrupt values and preserve unrelated options', () {
    final s = DesktopLyricSettings.fromMap({
      'fontSize': 999,
      'opacity': -1,
      'width': double.nan,
      'locked': true,
      'romanization': true,
    });
    expect(s.fontSize, 44);
    expect(s.wordByWord, true);
    expect(s.unsungColor, 0xFFFFFFFF);
    final colors = s.patch({'color': 0xFFFFD54F, 'unsungColor': 0xFF90CAF9});
    expect(
      DesktopLyricSettings.fromMap(colors.toMap()).unsungColor,
      0xFF90CAF9,
    );
    expect(colors.patch({'fontSize': 18}).unsungColor, 0xFF90CAF9);
    expect(s.patch({'fontSize': 1}).fontSize, 8);
    expect(s.patch({'fontSize': 8}).fontSize, 8);
    expect(s.patch({'wordByWord': false}).wordByWord, false);
    expect(s.opacity, 0);
    expect(s.width, .9);
    expect(s.patch({'color': 0xFFAAFFAA}).romanization, true);
    expect(s.patch({'enabled': false}).locked, true);
    expect(DesktopLyricSettings.fromMap(s.toMap()).toMap(), s.toMap());
  });
  test('wire codec preserves duet, BG, ruby, translations and word timing', () {
    final line = LyricLine(
      startTime: const Duration(seconds: 1),
      text: '君',
      isBG: true,
      isDuet: true,
      translation: '你',
      romanization: 'kimi',
      lineDuration: const Duration(seconds: 2),
      words: [
        LyricWord(
          startTime: const Duration(seconds: 1),
          duration: const Duration(milliseconds: 1234),
          text: '君',
          romanWord: 'kimi',
          ruby: [
            LyricWord(
              startTime: const Duration(seconds: 1),
              duration: const Duration(seconds: 1),
              text: 'きみ',
            ),
          ],
        ),
      ],
    );
    final restored = LyricLine.fromAmll(desktopLyricLine(line));
    expect(restored.isBG && restored.isDuet, true);
    expect(restored.translation, '你');
    expect(restored.romanization, 'kimi');
    expect(restored.words!.first.duration, const Duration(milliseconds: 1234));
    expect(restored.words!.first.ruby.first.text, 'きみ');
    expect(restored.lineDuration, line.lineDuration);
  });
  test('Rust clock clamps stale samples, duration and follows seek/pause', () {
    expect(NativeLyricMath.desktopClock(1000, 100, 2, 10000), 1200);
    expect(NativeLyricMath.desktopClock(1000, 9000, 1, 10000), 1600);
    expect(NativeLyricMath.desktopClock(200, 0, 1, 10000), 200);
    expect(NativeLyricMath.desktopClock(200, 400, 0, 10000), 200);
    expect(NativeLyricMath.desktopClock(9900, 400, 1, 10000), 10000);
  });

  testWidgets(
    'overlay taps adjust and concurrent voices survive narrow layout',
    (tester) async {
      tester.view.physicalSize = const Size(250, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('cc.baka.music/desktop_lyrics');
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      Future<void> send(String method, Map<String, dynamic> data) async {
        final done = Completer<void>();
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, data),
          ),
          (_) => done.complete(),
        );
        await done.future;
        await tester.pump();
      }

      await tester.pumpWidget(const DesktopLyricOverlay());
      await tester.pump();
      expect(calls.any((c) => c.method == 'ready'), true);
      await send('viewport', {'width': 400.0});
      await send('settings', const DesktopLyricSettings().toMap());
      await send('document', {
        'title': '测试歌曲',
        'status': '',
        'lines': [
          {
            'time': 1.0,
            'duration': 5.0,
            'lrc': '主唱歌词',
            'translation': '翻译',
            'romanization': 'roman',
            'hasRomanizationWordTimeline': true,
            'romanizationWords': [
              {'text': 'roman', 'startTime': 1.0, 'endTime': 6.0},
            ],
            'hasWordTimeline': true,
            'words': [
              {'text': '主唱歌词', 'startTime': 1.0, 'endTime': 6.0},
            ],
          },
          {'time': 1.0, 'duration': 5.0, 'lrc': '对唱歌词', 'isDuet': true},
          {'time': 1.0, 'duration': 5.0, 'lrc': '背景人声', 'isBG': true},
          {'time': 6.0, 'duration': 4.0, 'lrc': '下一句'},
        ],
      });
      await send('snapshot', {
        'position': 2000.0,
        'duration': 10000.0,
        'speed': 0.0,
        'playing': false,
      });
      for (final text in ['主唱歌词', '对唱歌词', '背景人声']) {
        expect(
          find.byWidgetPredicate(
            (w) => w is KaraokeText && w.line.text == text,
          ),
          findsOneWidget,
        );
      }
      for (final karaoke in tester.widgetList<KaraokeText>(
        find.byType(KaraokeText),
      )) {
        expect(karaoke.textAlign, TextAlign.center);
        expect(karaoke.activity, 1);
        expect(
          karaoke.dimColor,
          karaoke.line.hasWordByWord ? Colors.white : const Color(0xFF8CE9FF),
        );
        expect(karaoke.brightColor, const Color(0xFF8CE9FF));
      }
      final compactWidth =
          (calls.lastWhere((c) => c.method == 'resize').arguments
                  as Map)['width']
              as double;
      expect(compactWidth, lessThan(360));
      final window = find.byWidgetPredicate(
        (w) => w is Container && w.decoration is BoxDecoration,
      );
      final decoration =
          tester.widget<Container>(window.first).decoration! as BoxDecoration;
      expect(decoration.color, Colors.black.withValues(alpha: .35));
      final resizeBeforeSwitch = calls
          .where((c) => c.method == 'resize')
          .length;
      await send('snapshot', {
        'position': 7000.0,
        'duration': 10000.0,
        'speed': 0.0,
        'playing': false,
      });
      await tester.pump();
      expect(
        find.byWidgetPredicate((w) => w is KaraokeText && w.line.text == '下一句'),
        findsOneWidget,
      );
      expect(
        calls.where((c) => c.method == 'resize').length,
        resizeBeforeSwitch,
      );
      await send('snapshot', {
        'position': 2000.0,
        'duration': 10000.0,
        'speed': 0.0,
        'playing': false,
      });
      expect(
        tester
            .widget<NativePlainLyric>(
              find.byWidgetPredicate(
                (w) => w is NativePlainLyric && w.text == '翻译',
              ),
            )
            .style
            .color,
        const Color(0xFF8CE9FF),
      );
      await send(
        'settings',
        const DesktopLyricSettings(romanization: true).toMap(),
      );
      final roman = tester.widget<KaraokeText>(
        find.byWidgetPredicate(
          (w) => w is KaraokeText && w.line.text == 'roman',
        ),
      );
      expect(roman.line.hasWordByWord, true);
      expect(roman.dimColor, Colors.white);
      expect(roman.brightColor, const Color(0xFF8CE9FF));
      expect(roman.activity, 1);
      await send(
        'settings',
        const DesktopLyricSettings(
          romanization: true,
          unsungColor: 0xFF90CAF9,
        ).toMap(),
      );
      for (final karaoke in tester.widgetList<KaraokeText>(
        find.byType(KaraokeText),
      )) {
        expect(
          karaoke.dimColor,
          karaoke.line.hasWordByWord
              ? const Color(0xFF90CAF9)
              : karaoke.brightColor,
        );
      }
      await send(
        'settings',
        const DesktopLyricSettings(
          wordByWord: false,
          romanization: true,
        ).toMap(),
      );
      for (final karaoke in tester.widgetList<KaraokeText>(
        find.byType(KaraokeText),
      )) {
        expect(karaoke.dimColor, karaoke.brightColor);
        expect(karaoke.activity, 0);
      }
      await tester.tapAt(
        tester.getCenter(
          find.byWidgetPredicate(
            (w) => w is NativePlainLyric && w.text == '翻译',
          ),
        ),
      );
      await tester.pump();
      // Native surface is still 250 wide on this first frame; the panel
      // must already use its requested 360 width, avoiding a second reflow.
      expect(tester.getSize(window.first).width, 360);
      tester.view.physicalSize = const Size(360, 650);
      await tester.pump();
      expect(tester.getSize(window.first).width, 360);
      expect(find.byType(Slider), findsNWidgets(3));
      final slider = tester.widget<Slider>(find.byType(Slider).first);
      expect(slider.min, 8);
      final patchCount = calls.where((c) => c.method == 'patch').length;
      final sliderPosition = tester.getTopLeft(find.byType(Slider).first);
      final resizeCount = calls.where((c) => c.method == 'resize').length;
      slider.onChangeStart!(24);
      slider.onChanged!(8);
      await tester.pump();
      expect(calls.where((c) => c.method == 'patch').length, patchCount);
      expect(calls.where((c) => c.method == 'resize').length, resizeCount);
      expect(tester.getTopLeft(find.byType(Slider).first), sliderPosition);
      slider.onChangeEnd!(8);
      await tester.pump();
      expect(
        (calls.lastWhere((c) => c.method == 'patch').arguments
            as Map)['fontSize'],
        8,
      );
      expect(
        (calls.lastWhere((c) => c.method == 'resize').arguments
            as Map)['width'],
        360,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('锁定穿透（在设置页解锁）'));
      await tester.pump();
      expect(
        calls.any(
          (c) => c.method == 'patch' && (c.arguments as Map)['locked'] == true,
        ),
        true,
      );
      await send('settings', const DesktopLyricSettings(locked: true).toMap());
      expect(find.byType(Slider), findsNothing);
      expect(
        (calls.lastWhere((c) => c.method == 'resize').arguments
            as Map)['width'],
        compactWidth,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('contrast preset updates both colors together', (tester) async {
    Map<String, dynamic>? patch;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: DesktopLyricColors(
            settings: const DesktopLyricSettings(),
            onChanged: (value) => patch = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('已播放 / 未播放：金黄 / 淡蓝'));
    expect(patch, {
      'color': 0xFFFFD54F,
      'unsungColor': 0xFF90CAF9,
      'backgroundColor': 0xFF000000,
    });
    for (final preset in desktopLyricColorPresets) {
      expect(preset.sung, isNot(preset.unsung));
    }
  });
}
