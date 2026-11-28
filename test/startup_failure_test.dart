import 'package:baka_music/core/app_log.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/main.dart' as app;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets('pre-frame preference failure replaces the native splash', (
    tester,
  ) async {
    final previousPrint = debugPrint;
    final previousError = FlutterError.onError;
    final dispatcher = tester.binding.platformDispatcher;
    final previousPlatformError = dispatcher.onError;
    addTearDown(() {
      debugPrint = previousPrint;
      FlutterError.onError = previousError;
      dispatcher.onError = previousPlatformError;
    });
    // Exercise the real main(), including preparation before BootstrapApp.
    // Native diagnostics are optional; avoid writing to the host app directory.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('cc.baka.music/originalMusic/events'),
      (_) async => null,
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('cc.baka.music/originalMusic'),
      (_) async => <Object>[],
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => throw PlatformException(code: 'storage_unavailable'),
    );
    PackageInfo.setMockInitialValues(
      appName: 'BakaMusic',
      packageName: 'cc.baka.music',
      version: '0.3.0',
      buildNumber: '1',
      buildSignature: '',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/shared_preferences'),
      (_) async => throw PlatformException(
        code: 'PlatformException',
        message: 'NoSuchMethodError: SharedPreferencesApiRegistrar.getAll',
      ),
    );

    await tester.runAsync(app.main);
    await tester.pumpAndSettle();
    expect(find.byType(app.BootstrapErrorApp), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('SharedPreferencesApiRegistrar.getAll'),
    );
    await tester.ensureVisible(find.text(tr('查看错误详情')));
    await tester.tap(find.text(tr('查看错误详情')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SelectableText>(
            find.byKey(const PageStorageKey('startup-error-details')),
          )
          .data,
      contains('package:baka_music/main.dart'),
    );
    expect(tester.binding.sendFramesToEngine, isTrue);
    expect(tester.takeException(), isNull);
    await tester.runAsync(AppLog.instance.dispose);
    // Widget binding verifies debugPrint before addTearDown callbacks run.
    debugPrint = previousPrint;
  });
}
