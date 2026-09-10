import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/widgets/baka_menu.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native FFI preserves raw singer fallback without a loaded plugin',
    () async {
      SharedPreferences.setMockInitialValues({});
      await RustBridge.ensure({});
      final menu = await TrackIdentityMenu.load(
        Track.fromJson({
          'id': 42,
          'title': 'Song',
          'ar': [
            {'id': 1, 'name': 'A'},
            {'id': 2, 'name': 'B'},
          ],
          'album': {'id': 3, 'name': 'Album'},
        }, platform: 'missing-plugin'),
      );
      expect(menu.data['artist']['title'], '作者: A, B (id: 1)');
      expect(menu.artists.length, 2);
      expect(jsonDecode(menu.data['song']['copy'] as String), {
        'platform': 'missing-plugin',
        'name': 'Song',
        'id': '42',
      });
      expect(menu.items.length, 3);
    },
  );

  for (final gesture in ['tap', 'long', 'right']) {
    testWidgets('identity sheet $gesture chooses correct action', (
      tester,
    ) async {
      String? chosen;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  child: const Text('Open'),
                  onPressed: () async {
                    chosen = await showBakaChoices<String>(
                      context,
                      title: 'Song',
                      items: const [
                        BakaMenuItem(
                          'open',
                          '作者: A (id: 1)',
                          copyValue: 'copy',
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      switch (gesture) {
        case 'tap':
          await tester.tap(find.text('作者: A (id: 1)'));
        case 'long':
          await tester.longPress(find.text('作者: A (id: 1)'));
        case 'right':
          await tester.tap(find.text('作者: A (id: 1)'), buttons: 2);
      }
      await tester.pumpAndSettle();
      expect(chosen, gesture == 'tap' ? 'open' : 'copy');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('copy sends exact JSON and reports empty/failure', (
    tester,
  ) async {
    String? clipboard;
    var fail = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (fail) throw PlatformException(code: 'clipboard');
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    final menu = TrackIdentityMenu({}, 'p');
    await menu.copy(context, '{"platform":"p","id":"42"}');
    await tester.pump();
    expect(clipboard, '{"platform":"p","id":"42"}');
    expect(find.text('已复制到剪贴板'), findsOneWidget);
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    fail = true;
    await menu.copy(context, 'failure');
    await tester.pumpAndSettle();
    expect(find.text('复制到剪贴板失败'), findsOneWidget);
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    await menu.copy(context, '');
    await tester.pumpAndSettle();
    expect(clipboard, '{"platform":"p","id":"42"}');
    expect(find.text('复制到剪贴板失败'), findsOneWidget);
  });
}
