import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/services/keychain_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('non-iOS platforms do not invoke the keychain channel', () async {
    var calls = 0;
    final channel = MethodChannel('test/keychain');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
      calls++;
      return 'unexpected';
    });
    final storage = KeychainStorage(
      platform: TargetPlatform.android,
      channel: channel,
    );

    expect(await storage.read('secret'), isNull);
    expect(await storage.write('secret', 'value'), isFalse);
    expect(await storage.delete('secret'), isFalse);
    expect(calls, 0);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('iOS storage forwards read/write/delete calls', () async {
    final calls = <String>[];
    final channel = MethodChannel('test/keychain-ios');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'read') return 'stored';
      return true;
    });
    final storage = KeychainStorage(
      platform: TargetPlatform.iOS,
      channel: channel,
    );

    expect(await storage.read('secret'), 'stored');
    expect(await storage.write('secret', 'value'), isTrue);
    expect(await storage.delete('secret'), isTrue);
    expect(calls, ['read', 'write', 'delete']);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
}
