import 'dart:async';

import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/android_original_music.dart';
import 'package:baka_music/ui/app.dart';
import 'package:baka_music/widgets/android_music_open_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart' as miuix;
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('open-host-test');
  const uri = 'content://fixture/song';
  late AndroidOriginalMusicInbox inbox;
  var pending = <Map<String, String>>[];
  setUp(() {
    inbox = AndroidOriginalMusicInbox(channel: channel, supported: true);
    pending = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final result = pending;
          pending = [];
          return result;
        });
    activeLanguage = 'zh-Hans';
  });
  tearDown(() {
    inbox.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Future<void> deliver(WidgetTester tester) async {
    pending = [
      {'uri': uri},
    ];
    await tester.runAsync(inbox.drain);
    await tester.pumpAndSettle();
  }

  for (final play in [false, true]) {
    testWidgets(
      'incoming file requires explicit ${play ? 'play' : 'library'} choice',
      (tester) async {
        final accepted = <bool>[];
        await tester.pumpWidget(
          BakaApp(
            home: AndroidMusicOpenHost(
              inbox: inbox,
              describe: (_) async => '原曲.wav',
              accept: (_, play) async => accepted.add(play),
              child: const Scaffold(body: Text('Existing listening page')),
            ),
          ),
        );
        await deliver(tester);
        expect(accepted, isEmpty);
        expect(find.text('Existing listening page'), findsOneWidget);
        expect(find.text('原曲.wav'), findsOneWidget);
        await tester.tap(find.text(play ? '立即播放' : '加入曲库'));
        await tester.pumpAndSettle();
        expect(accepted, [play]);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final fails in [false, true]) {
    testWidgets(
      'Miuix page shows ${fails ? 'failure' : 'success'} without Material Scaffold',
      (tester) async {
        await tester.pumpWidget(
          BakaApp(
            home: AndroidMusicOpenHost(
              inbox: inbox,
              describe: (_) async => 'Original.wav',
              accept: (_, _) async {
                if (fails) throw StateError('unavailable');
              },
              child: miuix.MiuixScaffold(
                content: (_) => const Text('Listening'),
              ),
            ),
          ),
        );
        await deliver(tester);
        // A repeated delivery while the confirmation is open must not reopen it.
        await deliver(tester);
        await tester.tap(find.text('加入曲库'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.text(fails ? '无法打开这首音乐。请从原文件位置重新打开并允许访问。' : '已加入曲库'),
          findsOneWidget,
        );
        await tester.pumpAndSettle();
        expect(find.text('Original.wav'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
    );
  }
  testWidgets('dismissal and late callback never accept the file', (
    tester,
  ) async {
    final name = Completer<String>();
    var accepted = 0;
    await tester.pumpWidget(
      BakaApp(
        home: AndroidMusicOpenHost(
          inbox: inbox,
          describe: (_) => name.future,
          accept: (_, _) async => accepted++,
          child: const Scaffold(body: Text('Page')),
        ),
      ),
    );
    pending = [
      {'uri': uri},
    ];
    await tester.runAsync(inbox.drain);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    name.complete('Late song');
    await tester.pumpAndSettle();
    expect(accepted, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('cancelled sheet leaves existing listening context intact', (
    tester,
  ) async {
    var accepted = 0;
    await tester.pumpWidget(
      BakaApp(
        home: AndroidMusicOpenHost(
          inbox: inbox,
          describe: (_) async => 'Song',
          accept: (_, _) async => accepted++,
          child: const Scaffold(body: Text('Current queue')),
        ),
      ),
    );
    await deliver(tester);
    await tester.tapAt(const Offset(15, 15));
    await tester.pumpAndSettle();
    expect(accepted, 0);
    expect(find.text('Current queue'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('English large text uses the original action sheet', (
    tester,
  ) async {
    activeLanguage = 'en';
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      BakaApp(
        home: AndroidMusicOpenHost(
          inbox: inbox,
          describe: (_) async =>
              'Long song name with original file and extended edition.wav',
          accept: (_, _) async {},
          child: const Scaffold(body: Text('Page')),
        ),
      ),
    );
    await deliver(tester);
    expect(find.text('Add to library'), findsOneWidget);
    expect(find.text('Play now'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
