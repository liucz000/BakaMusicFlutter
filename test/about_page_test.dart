import 'dart:io';
import 'dart:ui' as ui;

import 'package:baka_music/features/settings/about_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'wallpaper_visual_test_support.dart';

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
  var launchResult = true;
  setUp(() {
    activeLanguage = 'zh-Hans';
    opened.clear();
    launchResult = true;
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
        await reveal(tester, '支付宝支持');
        await capture(tester, '${brightness.name}-${size.width.toInt()}-cards');
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('支付宝支持'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.byType(SponsorCodePage), findsOneWidget);
        final image = tester.widget<Image>(
          find.byWidgetPredicate(
            (w) => w is Image && w.semanticLabel == '支付宝收款码',
          ),
        );
        expect(
          (image.image as AssetImage).assetName,
          'assets/about/alipay.jpg',
        );
        expect(
          ModalRoute.of(tester.element(find.byType(SponsorCodePage))),
          isA<AdaptivePageRoute<void>>(),
        );
        Navigator.of(tester.element(find.byType(SponsorCodePage))).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(find.text('支付宝支持'), findsOneWidget);
      });
    }
  }

  testWidgets('author and community links match supplied sources', (
    tester,
  ) async {
    await mount(tester);
    for (final title in ['@Zencok', '@Toskysun', 'Telegram 群组', 'QQ 群组']) {
      await reveal(tester, title);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    expect(opened, [
      'https://github.com/Zencok',
      'https://github.com/Toskysun',
      'https://t.me/mvscute',
      'https://qm.qq.com/q/VNyG9RoygE',
    ]);
  });

  testWidgets('failed external launch keeps a copyable address', (
    tester,
  ) async {
    launchResult = false;
    await mount(tester);
    await reveal(tester, '@Zencok');
    await tester.tap(find.text('@Zencok'));
    await tester.pumpAndSettle();
    expect(opened, ['https://github.com/Zencok']);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('链接未打开'), findsOneWidget);
    expect(find.text('https://github.com/Zencok'), findsOneWidget);
    await tester.tap(find.text('复制链接'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text fits and WeChat original is bundled', (tester) async {
    await mount(tester, size: const Size(320, 640), textScale: 2);
    await reveal(tester, '微信支持');
    await tester.tap(find.text('微信支持'));
    await tester.pumpAndSettle();
    expect(find.byType(SponsorCodePage), findsOneWidget);
    final image = tester.widget<Image>(
      find.byWidgetPredicate((w) => w is Image && w.semanticLabel == '微信收款码'),
    );
    expect((image.image as AssetImage).assetName, 'assets/about/wechat.jpg');
    expect(
      (await rootBundle.load('assets/about/wechat.jpg')).lengthInBytes,
      greaterThan(1000),
    );
    expect(
      (await rootBundle.load('assets/about/alipay.jpg')).lengthInBytes,
      greaterThan(1000),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('save exports original QR bytes and reports failure', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('baka-about-test-');
    addTearDown(() => directory.deleteSync(recursive: true));
    var fail = false;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          if (fail) throw PlatformException(code: 'save_failed');
          return directory.path;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await mount(tester);
    await reveal(tester, '微信支持');
    await tester.tap(find.text('微信支持'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('保存收款码'), 200);
    await tester.runAsync(() async {
      await tester.tap(find.text('保存收款码'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('收款码已保存'), findsOneWidget);
    final original = await rootBundle.load('assets/about/wechat.jpg');
    expect(
      File('${directory.path}/BakaMusic-wechat.jpg').readAsBytesSync(),
      original.buffer.asUint8List(
        original.offsetInBytes,
        original.lengthInBytes,
      ),
    );
    fail = true;
    await tester.tap(find.text('保存收款码'));
    await tester.pumpAndSettle();
    expect(find.text('保存失败，请重试'), findsOneWidget);
  });
}
