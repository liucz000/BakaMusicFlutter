import 'package:baka_music/rust/installed_app_version.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

PackageInfo package(String version, String build) => PackageInfo(
  appName: 'Fixture',
  packageName: 'org.example.fixture',
  version: version,
  buildNumber: build,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'reads installed platform metadata with its actual build number',
    () async {
      const channel = MethodChannel('dev.fluttercommunity.plus/package_info');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'getAll');
            return {
              'appName': 'Installed application',
              'packageName': 'org.example.installed',
              'version': '7.4.9',
              'buildNumber': '2051',
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      expect(await readInstalledAppVersion(), '7.4.9+2051');
    },
  );

  test(
    'preserves metadata and accepts a platform without a build number',
    () async {
      expect(
        await readInstalledAppVersion(
          loadPackageInfo: () async => package('2.3', ''),
        ),
        '2.3',
      );
      expect(
        await readInstalledAppVersion(
          loadPackageInfo: () async => package('2.3', '0042'),
        ),
        '2.3+0042',
      );
    },
  );

  test('missing or invalid package metadata has no fallback', () async {
    expect(
      await readInstalledAppVersion(
        loadPackageInfo: () async => throw MissingPluginException(),
      ),
      isNull,
    );
    for (final info in [
      package('', '12'),
      package(' 1.0', '2'),
      package('1.0\n', '2'),
      package('1.0|2', '3'),
      package('v' * 30, '42'),
    ]) {
      expect(
        await readInstalledAppVersion(loadPackageInfo: () async => info),
        isNull,
      );
    }
    expect(
      await readInstalledAppVersion(
        loadPackageInfo: () async => package('v' * 29, '42'),
      ),
      hasLength(32),
    );
  });
}
