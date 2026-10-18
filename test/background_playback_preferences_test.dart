import 'dart:async';

import 'package:baka_music/features/local_music/local_settings_page.dart';
import 'package:baka_music/features/settings/background_playback_preferences.dart';
import 'package:baka_music/features/settings/audio_mixing_preference.dart';
import 'package:baka_music/features/settings/player_screen_awake_preference.dart';
import 'package:baka_music/features/settings/player_status_bar_preference.dart';
import 'package:baka_music/services/audio_mixing_settings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('cc.baka.music/background');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'system actions are explicit, serialized and ignore late errors',
    (tester) async {
      final calls = <String>[];
      final errors = <String>[];
      var opened = 0;
      var result = Completer<bool>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) {
        calls.add(call.method);
        return result.future;
      });
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: BakaCard(
                child: BackgroundPlaybackPreferences(
                  onError: errors.add,
                  onOpened: () => opened++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.text('播放通知设置'));
      await tester.pump();
      await tester.tap(find.text('后台播放电池设置'));
      expect(calls, ['openNotificationSettings']);
      result.complete(false);
      await tester.pumpAndSettle();
      expect(errors, ['无法打开通知设置']);
      result = Completer<bool>();
      await tester.tap(find.text('后台播放电池设置'));
      await tester.pump();
      result.complete(true);
      await tester.pumpAndSettle();
      expect(calls.last, 'openBatterySettings');
      expect(opened, 1);
      result = Completer<bool>();
      await tester.tap(find.text('播放通知设置'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      result.completeError(PlatformException(code: 'private-details'));
      await tester.pumpAndSettle();
      expect(errors.length, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'local playback settings stay in the shared card at large text $brightness',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var succeeds = false;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            if (succeeds) return true;
            throw PlatformException(code: 'private/path');
          },
        );
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: const LocalSettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cards = <String, BakaCard>{};
        for (final title in [
          '播放通知设置',
          '后台播放电池设置',
          '蓝牙歌词',
          '与其他应用同时播放',
          '播放页保持亮屏',
          '播放页隐藏状态栏',
          '定时停止',
        ]) {
          await tester.scrollUntilVisible(
            find.text(title),
            150,
            scrollable: find.byType(Scrollable).first,
          );
          expect(
            find.ancestor(
              of: find.text(title),
              matching: find.byType(BakaCard),
            ),
            findsOneWidget,
          );
          cards[title] = tester.widget<BakaCard>(
            find.ancestor(
              of: find.text(title),
              matching: find.byType(BakaCard),
            ),
          );
        }
        expect(cards['定时停止'], isNot(same(cards['播放通知设置'])));
        expect(cards['播放页保持亮屏'], same(cards['与其他应用同时播放']));
        expect(cards['播放页隐藏状态栏'], same(cards['与其他应用同时播放']));
        final playbackRows = (cards['播放页隐藏状态栏']!.child! as Column).children;
        final mixingIndex = playbackRows.indexWhere(
          (row) => row is AudioMixingPreference,
        );
        expect(
          playbackRows[mixingIndex + 1],
          isA<PlayerScreenAwakePreference>(),
        );
        expect(playbackRows[mixingIndex + 2], isA<PlayerStatusBarPreference>());
        expect(playbackRows.last, isA<PlayerStatusBarPreference>());
        final mixing = tester.widget<AudioMixingPreference>(
          find.byType(AudioMixingPreference),
        );
        expect(
          identical(mixing.enabled, AudioMixingSettings.instance.enabled),
          isTrue,
        );
        mixing.onError();
        await tester.pumpAndSettle();
        expect(find.text('设置未保存，请重试'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text('设置未保存，请重试'),
            matching: find.byType(BakaCard),
          ),
          findsOneWidget,
        );
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('后台播放电池设置'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('后台播放电池设置').hitTestable(), findsOneWidget);
        await tester.tap(find.text('后台播放电池设置'));
        await tester.pumpAndSettle();
        expect(find.text('无法打开系统电池设置'), findsOneWidget);
        expect(find.textContaining('private/path'), findsNothing);
        succeeds = true;
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('后台播放电池设置'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('后台播放电池设置').hitTestable(), findsOneWidget);
        await tester.tap(find.text('后台播放电池设置'));
        await tester.pumpAndSettle();
        expect(find.text('无法打开系统电池设置'), findsNothing);
        expect(find.text('插件'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
