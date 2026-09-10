import 'package:baka_music/ui/system_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('system bars stay transparent with readable light/dark icons', () {
    for (final brightness in Brightness.values) {
      final style = bakaSystemBarStyle(brightness);
      expect(style.statusBarColor, Colors.transparent);
      expect(style.systemStatusBarContrastEnforced, isFalse);
      expect(
        style.statusBarIconBrightness,
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
      expect(style.systemNavigationBarContrastEnforced, isFalse);
      expect(style.systemNavigationBarColor, Colors.transparent);
      expect(style.systemNavigationBarDividerColor, Colors.transparent);
      expect(
        style.systemNavigationBarIconBrightness,
        brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
    }
  });

  testWidgets('edge-to-edge is explicit and restored on resume', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await enableBakaEdgeToEdge();
    await tester.pumpWidget(
      const BakaSystemBars(
        brightness: Brightness.light,
        child: SizedBox.expand(),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final modes = calls.where(
      (call) => call.method == 'SystemChrome.setEnabledSystemUIMode',
    );
    expect(modes.length, 2);
    expect(
      modes.map((call) => call.arguments),
      everyElement('SystemUiMode.edgeToEdge'),
    );
  });
}
