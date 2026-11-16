import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/about_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/shell/workspace_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'wallpaper_visual_test_support.dart';
import 'workspace_shell_test.dart' show Harness;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadWallpaperQaFonts);
  testWidgets('OS3 shader loads on the host raster backend', (tester) async {
    final program = await tester.runAsync(
      () => ui.FragmentProgram.fromAsset('shaders/about_os3.frag'),
    );
    expect(program, isNotNull);
    program!.fragmentShader().dispose();
  });
  final opened = <String>[];
  final copied = <String>[];
  final platformCalls = <String>[];
  var launchResult = true;
  var failClipboard = false;
  setUp(() {
    activeLanguage = 'zh-Hans';
    opened.clear();
    copied.clear();
    platformCalls.clear();
    launchResult = true;
    failClipboard = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call.method);
          if (call.method == 'Clipboard.setData') {
            if (failClipboard) throw PlatformException(code: 'copy_failed');
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    PackageInfo.setMockInitialValues(
      appName: 'BakaMusic',
      packageName: 'cc.baka.music',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          (call) async {
            opened.add((call.arguments as Map)['url'] as String);
            expect((call.arguments as Map)['useWebView'], false);
            expect((call.arguments as Map)['useSafariVC'], false);
            return launchResult;
          },
        );
  });

  Future<void> mount(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixTheme(
        data: brightness == Brightness.dark
            ? MiuixThemeData.dark()
            : MiuixThemeData.light(),
        child: MaterialApp(
          theme: ThemeData(
            fontFamily: wallpaperQaFontFamily,
            brightness: brightness,
            pageTransitionsTheme: appPageTransitionsTheme,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: const RepaintBoundary(
            key: ValueKey('about-capture'),
            child: AboutPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      200,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('about-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text(text)),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!const bool.fromEnvironment('ABOUT_SCREENSHOTS')) return;
    final qr = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName.startsWith(
            'assets/about/usdt-',
          ),
    );
    if (qr.evaluate().isNotEmpty) {
      final context = tester.element(qr);
      final provider = tester.widget<Image>(qr).image;
      await tester.runAsync(() => precacheImage(provider, context));
      await tester.pump();
    }
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('about-capture')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('artifacts/about/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final brightness in Brightness.values) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('about layout $brightness $size', (tester) async {
        await mount(tester, brightness: brightness, size: size);
        expect(find.text('BakaMusic'), findsOneWidget);
        await capture(tester, '${brightness.name}-${size.width.toInt()}-hero');
        await reveal(tester, '版本 0.1.0');
        expect(find.text('版本 0.1.0'), findsOneWidget);
        expect(find.byKey(const ValueKey('workspace-version')), findsOneWidget);
        await reveal(tester, 'Telegram 频道');
        await capture(
          tester,
          '${brightness.name}-${size.width.toInt()}-channel',
        );
        expect(tester.takeException(), isNull);
        await reveal(tester, 'USDT 支持');
        await capture(tester, '${brightness.name}-${size.width.toInt()}-cards');
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('USDT 支持'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('usdt-address')), findsOneWidget);
        await capture(tester, '${brightness.name}-${size.width.toInt()}-usdt');
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('usdt-address')), findsNothing);
        expect(find.text('USDT 支持'), findsOneWidget);
      });
    }
  }

  testWidgets('author and community links match supplied sources', (
    tester,
  ) async {
    await mount(tester);
    for (final title in [
      '@Zencok',
      '@Toskysun',
      'Telegram 频道',
      'Telegram 群组',
      'QQ 群组',
      '爱发电',
    ]) {
      await reveal(tester, title);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    expect(opened, [
      'https://github.com/Zencok',
      'https://github.com/Toskysun',
      'https://t.me/bakaisu',
      'https://t.me/mvscute',
      'https://qm.qq.com/q/VNyG9RoygE',
      'https://afdian.com/a/zencok',
    ]);
  });

  for (final language in ['en', 'zh-Hant']) {
    testWidgets('channel stays usable with large $language text', (
      tester,
    ) async {
      activeLanguage = language;
      await mount(tester, size: const Size(320, 640), textScale: 2);
      final title = tr('Telegram 频道');
      await reveal(tester, title);
      await capture(tester, '$language-large-channel');
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(opened, ['https://t.me/bakaisu']);
      await reveal(tester, tr('USDT 支持'));
      await tester.tap(find.text(tr('USDT 支持')));
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const ValueKey('usdt-network-TRC20'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('usdt-network-TRC20')));
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const ValueKey('usdt-qr-TRC20'))),
        alignment: 0.4,
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pumpAndSettle();
      await capture(tester, '$language-large-usdt');
      await Scrollable.ensureVisible(
        tester.element(find.text(tr('复制收款地址'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('复制收款地址')));
      await tester.pumpAndSettle();
      expect(copied, ['TPnm9KKrcS7u1v8AZxnxC2CZSPRtwWqFrK']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('failed external launch keeps a copyable address', (
    tester,
  ) async {
    launchResult = false;
    await mount(tester);
    await reveal(tester, 'Telegram 频道');
    await tester.tap(find.text('Telegram 频道'));
    await tester.pumpAndSettle();
    expect(opened, ['https://t.me/bakaisu']);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('链接未打开'), findsOneWidget);
    expect(find.text('https://t.me/bakaisu'), findsOneWidget);
    await tester.tap(find.text('复制链接'));
    await tester.pumpAndSettle();
    expect(copied, ['https://t.me/bakaisu']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('network selection binds the QR and copied address', (
    tester,
  ) async {
    await mount(tester);
    await reveal(tester, 'USDT 支持');
    await tester.tap(find.text('USDT 支持'));
    await tester.pumpAndSettle();
    for (final (standard, address, asset) in [
      ('BEP20', '0xf8514927a34eac13ff7807a6428e20b7afd49e84', 'usdt-evm.png'),
      ('TRC20', 'TPnm9KKrcS7u1v8AZxnxC2CZSPRtwWqFrK', 'usdt-tron.png'),
      ('ERC20', '0xf8514927a34eac13ff7807a6428e20b7afd49e84', 'usdt-evm.png'),
    ]) {
      await tester.tap(find.byKey(ValueKey('usdt-network-$standard')));
      await tester.pumpAndSettle();
      final addressWidget = tester.widget<SelectableText>(
        find.byKey(const ValueKey('usdt-address')),
      );
      expect(addressWidget.data, address);
      final qr = tester.widget<Image>(
        find.byKey(ValueKey('usdt-qr-$standard')),
      );
      expect((qr.image as AssetImage).assetName, 'assets/about/$asset');
      expect(find.text('地址已复制'), findsNothing);
      await tester.tap(find.text('复制收款地址'));
      await tester.pumpAndSettle();
      expect(copied.last, address);
      expect(find.text('地址已复制'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    final manifest = await tester.runAsync(
      () => AssetManifest.loadFromAssetBundle(rootBundle),
    );
    final assets = manifest!.listAssets();
    expect(
      assets,
      containsAll(['assets/about/usdt-evm.png', 'assets/about/usdt-tron.png']),
    );
    expect(assets, isNot(contains('assets/about/wechat.jpg')));
    expect(assets, isNot(contains('assets/about/alipay.jpg')));
  });

  testWidgets('copy failure retains a selectable address and allows retry', (
    tester,
  ) async {
    failClipboard = true;
    await mount(tester);
    await reveal(tester, 'USDT 支持');
    await tester.tap(find.text('USDT 支持'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制收款地址'));
    await tester.pumpAndSettle();
    expect(copied, isEmpty);
    expect(find.text('地址已复制'), findsNothing);
    expect(find.text('复制失败，请长按地址手动复制。'), findsOneWidget);
    expect(find.byKey(const ValueKey('usdt-address')), findsOneWidget);
    failClipboard = false;
    await tester.tap(find.text('复制收款地址'));
    await tester.pumpAndSettle();
    expect(copied, ['0xf8514927a34eac13ff7807a6428e20b7afd49e84']);
    expect(find.text('地址已复制'), findsOneWidget);
    expect(find.text('复制失败，请长按地址手动复制。'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('USDT popup consumes back before the workspace base route', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final owner = Harness();
    await owner.mount(
      tester,
      localBuilder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: const AboutPage(),
      ),
      wrap: (app) => MiuixTheme(data: MiuixThemeData.light(), child: app),
    );
    expect(find.byType(WorkspaceShell), findsOneWidget);
    final navigator = Navigator.of(tester.element(find.byType(AboutPage)));
    expect(navigator.canPop(), false);
    await reveal(tester, 'USDT 支持');
    await tester.tap(find.text('USDT 支持'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('usdt-address')), findsNothing);
    expect(find.byType(AboutPage), findsOneWidget);
    expect(
      platformCalls.where((method) => method == 'SystemNavigator.pop'),
      isEmpty,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      platformCalls.where((method) => method == 'SystemNavigator.pop'),
      hasLength(1),
    );
    expect(find.byType(AboutPage), findsOneWidget);
    expect(navigator.canPop(), false);
    await owner.finish(tester);
  });
}
