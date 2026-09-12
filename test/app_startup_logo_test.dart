import 'dart:io';

import 'package:baka_music/main.dart';
import 'package:baka_music/ui/branding/app_icon_settings.dart';
import 'package:baka_music/ui/branding/app_startup_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    AppIconSettings.instance.value = const AppIconState();
    AppIconSettings.desktopInstance.value = const AppIconState();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  bool hasBundledLogo(WidgetTester tester) => tester
      .widgetList<Image>(find.byType(Image))
      .any((image) => image.image is AssetImage);

  testWidgets(
    'real bootstrap uses only the restored startup image, never desktop preference',
    (tester) async {
      AppIconSettings.desktopInstance.value = const AppIconState(
        imagePath: 'desktop-only.png',
      );
      await tester.pumpWidget(const BootstrapApp());
      expect(find.byType(AppStartupLogo), findsOneWidget);
      expect(hasBundledLogo(tester), isTrue);
      AppIconSettings.instance.value = AppIconState(
        imagePath: File(defaultAppLogoAsset).absolute.path,
      );
      await tester.pump();
      expect(
        hasBundledLogo(tester),
        isFalse,
        reason: 'no default image flashes before custom decode',
      );
      await settle(tester);
      expect(tester.takeException(), isNull);
      AppIconSettings.desktopInstance.value = const AppIconState();
      await tester.pump();
      expect(hasBundledLogo(tester), isFalse);
      AppIconSettings.instance.value = const AppIconState();
      await settle(tester);
      expect(hasBundledLogo(tester), isTrue);
    },
  );

  testWidgets(
    'damaged logo falls back; repaired same-path content gets a fresh image stream',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('baka-logo-widget-'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/logo.png');
      await tester.runAsync(() => file.writeAsString('corrupt'));
      AppIconSettings.instance.value = AppIconState(
        imagePath: file.path,
        revision: 1,
      );
      await tester.pumpWidget(
        const MaterialApp(home: Center(child: AppStartupLogo())),
      );
      await settle(tester);
      expect(hasBundledLogo(tester), isTrue);
      expect(tester.takeException(), isNull);
      await tester.runAsync(
        () => file.writeAsBytes(img.encodePng(img.Image(width: 8, height: 8))),
      );
      AppIconSettings.instance.value = AppIconState(
        imagePath: file.path,
        revision: 2,
      );
      await settle(tester);
      expect(hasBundledLogo(tester), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
