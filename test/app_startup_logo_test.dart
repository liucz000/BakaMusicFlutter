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

  for (final custom in [false, true]) {
    testWidgets(
      'cold bootstrap holds first frame until logo decode ($custom)',
      (tester) async {
        tester.binding.resetFirstFrameSent();
        tester.binding.imageCache.clear();
        tester.binding.imageCache.clearLiveImages();
        if (custom) {
          AppIconSettings.instance.value = AppIconState(
            imagePath: File(defaultAppLogoAsset).absolute.path,
          );
        }
        await tester.pumpWidget(const BootstrapApp());
        expect(tester.binding.sendFramesToEngine, isFalse);
        await settle(tester);
        expect(tester.binding.sendFramesToEngine, isTrue);
        final raw = tester.widget<RawImage>(find.byType(RawImage).first);
        expect(raw.image, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('early bootstrap replacement releases the first-frame hold', (
    tester,
  ) async {
    tester.binding.resetFirstFrameSent();
    tester.binding.imageCache.clear();
    tester.binding.imageCache.clearLiveImages();
    await tester.pumpWidget(const BootstrapApp());
    expect(tester.binding.sendFramesToEngine, isFalse);
    await tester.pumpWidget(const SizedBox());
    expect(tester.binding.sendFramesToEngine, isTrue);
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Android texture window retains the launch artwork in both modes',
    (tester) async {
      for (final mode in ['values', 'values-night']) {
        final xml = File('android/app/src/main/res/$mode/styles.xml')
            .readAsStringSync();
        final normal = xml.substring(xml.indexOf('<style name="NormalTheme"'));
        expect(normal, contains('@drawable/launch_background'));
        expect(normal, isNot(contains('?android:colorBackground')));
      }
    },
  );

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
      tester.binding.resetFirstFrameSent();
      tester.binding.imageCache.clear();
      tester.binding.imageCache.clearLiveImages();
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(child: AppStartupLogo(holdFirstFrame: true)),
        ),
      );
      expect(tester.binding.sendFramesToEngine, isFalse);
      await settle(tester);
      expect(tester.binding.sendFramesToEngine, isTrue);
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
