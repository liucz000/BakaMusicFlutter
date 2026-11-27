import 'support/v2_fixture.dart';

import 'dart:convert';
import 'dart:io';

import 'package:baka_music/features/plugins/plugins_page.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });

  test('Plugin network policy persists, rejects invalid proxy and reaches lazy host', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.headers.value('range'), 'bytes=0-1');
      request.response.statusCode = 206;
      await request.response.close();
    });
    final proxy = 'http://127.0.0.1:${server.port}';
    await bridge.configurePluginNetwork(proxyUrl: proxy, probeMedia: true);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('plugins.network.v2');
    expect(jsonDecode(saved!), {'proxyUrl': proxy, 'probeMedia': true});
    await expectLater(
      bridge.configurePluginNetwork(
        proxyUrl: 'file:///tmp/proxy',
        probeMedia: false,
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(bridge.pluginProbeMedia, true);
    expect(prefs.getString('plugins.network.v2'), saved);
    await bridge.importPlugin(
      'network-fixture.js',
      v2Fixture(
        id: 'fixture.network',
        capabilities: ['media.resolve'],
        handlers: """media: {resolve: async () => ({url:'http://fixture.invalid/audio'})}""",
      ),
    );
    final id = bridge.installedPlugins.single['id']!;
    await bridge.callProviderCapability(id, 'media.resolve', {
      'entity': {'id': 1},
      'quality': '128k',
    });
    expect(requests, 1);
    await bridge.configurePluginNetwork(proxyUrl: '', probeMedia: false);
    await bridge.callProviderCapability(id, 'media.resolve', {
      'entity': {'id': 1},
      'quality': '128k',
    });
    expect(requests, 1);
    await bridge.removePlugin(id);
  });

  for (final size in [const Size(320, 568), const Size(800, 480)]) {
    testWidgets('Plugin network controls stay grouped at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MiuixSystemTheme(child: MaterialApp(home: PluginsPage())),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byTooltip('插件网络设置')).dx,
        lessThan(tester.getCenter(find.byTooltip('批量管理')).dx),
      );
      expect(
        tester.getCenter(find.byTooltip('批量管理')).dx,
        lessThan(tester.getCenter(find.byTooltip('添加插件')).dx),
      );
      await tester.tap(find.byTooltip('插件网络设置'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('媒体地址探测'), findsOneWidget);
      expect(
        find.text('播放前验证媒体链接是否返回 HTTP 200/206；状态异常时会重新获取一次同音质链接，可能增加少量等待时间。'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BakaCard),
          matching: find.byType(MiuixTextField),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(BakaCard),
          matching: find.byType(MiuixSwitchPreference),
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), 'http://unsaved.test');
      tester.view.physicalSize = Size(size.height, size.width);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'http://unsaved.test',
      );
      expect(tester.takeException(), isNull);
      for (final inset in [150.0, 0.0, 180.0, 75.0, 0.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'IME $inset frame zero');
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            tester.takeException(),
            isNull,
            reason: 'IME $inset frame $frame',
          );
        }
      }
      await tester.ensureVisible(find.text('取消'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('插件网络设置'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        bridge.pluginProxyUrl,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
