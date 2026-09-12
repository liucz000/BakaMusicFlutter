import 'package:baka_music/ui/branding/app_icon_desktop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/app_icon');
  tearDown(
    () =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
  );

  test(
    'Android sends only PNG bytes and distinguishes requests from updates',
    () async {
      final calls = <MethodCall>[];
      var response = 'requested';
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        return response;
      });
      final desktop = AppIconDesktop(platform: TargetPlatform.android);
      final png = Uint8List.fromList([1, 2, 3]);
      expect(await desktop.apply(png), DesktopIconResult.requested);
      expect(calls.single.method, 'pinShortcut');
      expect(calls.single.arguments, {'png': png});
      response = 'updated';
      expect(await desktop.apply(png), DesktopIconResult.updated);
      response = 'rate_limited';
      expect(await desktop.apply(png), DesktopIconResult.rateLimited);
      response = 'permission_denied';
      expect(await desktop.apply(png), DesktopIconResult.permissionDenied);
      response = 'unavailable';
      expect(await desktop.apply(png), DesktopIconResult.unavailable);
    },
  );

  test(
    'iOS exports to Files and treats cancellation separately from saved',
    () async {
      var response = 'cancelled';
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        expect(call.method, 'exportIcon');
        return response;
      });
      final desktop = AppIconDesktop(platform: TargetPlatform.iOS);
      expect(await desktop.apply(Uint8List(0)), DesktopIconResult.cancelled);
      response = 'saved';
      expect(await desktop.apply(Uint8List(0)), DesktopIconResult.saved);
    },
  );

  test(
    'unavailable platforms, missing channels and errors never report applied',
    () async {
      final png = Uint8List(0);
      expect(
        await AppIconDesktop(platform: TargetPlatform.windows).apply(png),
        DesktopIconResult.unavailable,
      );
      expect(
        await AppIconDesktop(platform: TargetPlatform.iOS).apply(png),
        DesktopIconResult.unavailable,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => 'unknown',
      );
      await expectLater(
        AppIconDesktop(platform: TargetPlatform.android).apply(png),
        throwsA(isA<PlatformException>()),
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'native_error'),
      );
      await expectLater(
        AppIconDesktop(platform: TargetPlatform.iOS).apply(png),
        throwsA(isA<PlatformException>()),
      );
    },
  );
}
