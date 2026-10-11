import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Windows build SDK resolution', () {
    late Directory fixture;
    late Directory currentSdk;
    late Directory oldSdk;
    final resolver = File('scripts/resolve-flutter.ps1').absolute.path;

    Directory createSdk(String name, String flutter, String dart) {
      final sdk = Directory('${fixture.path}/$name');
      Directory('${sdk.path}/bin').createSync(recursive: true);
      final metadata = jsonEncode({
        'frameworkVersion': flutter,
        'dartSdkVersion': dart,
      });
      File('${sdk.path}/bin/flutter.bat')
          .writeAsStringSync('@echo off\r\necho $metadata\r\nexit /b 0\r\n');
      return sdk;
    }

    void configureSdk(Directory sdk) {
      File(
        '${fixture.path}/android/local.properties',
      ).writeAsStringSync('flutter.sdk=${sdk.path.replaceAll(r'\', r'\\')}\n');
    }

    Future<ProcessResult> resolve({String? explicit, String? environment}) {
      return Process.run(
        'powershell',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          resolver,
          '-ProjectRoot',
          fixture.path,
          if (explicit != null) ...['-FlutterSdk', explicit],
        ],
        environment: {
          'BAKA_FLUTTER_SDK': environment ?? '',
          'PATH': '${oldSdk.path}\\bin;${Platform.environment['PATH']}',
        },
      );
    }

    setUp(() {
      fixture = Directory.systemTemp.createTempSync('baka build sdk ');
      Directory('${fixture.path}/android').createSync();
      File('${fixture.path}/pubspec.yaml').writeAsStringSync(
        "environment:\n  sdk: ^3.13.5\n  flutter: '>=3.47.7'\n",
      );
      currentSdk = createSdk('current sdk', '3.47.7', '3.13.5');
      oldSdk = createSdk('old sdk', '3.47.2', '3.13.2');
    });

    tearDown(() => fixture.deleteSync(recursive: true));

    test(
      'configured SDK wins over outdated PATH, including spaced paths',
      () async {
        configureSdk(currentSdk);
        final result = await resolve();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          '${result.stdout}'.trim(),
          File('${currentSdk.path}/bin/flutter.bat').absolute.path
              .replaceAll('/', r'\'),
        );
      },
    );

    test('environment and explicit SDK overrides take precedence', () async {
      configureSdk(oldSdk);
      expect((await resolve(environment: currentSdk.path)).exitCode, 0);
      expect(
        (await resolve(
          explicit: currentSdk.path,
          environment: oldSdk.path,
        )).exitCode,
        0,
      );
    });

    test(
      'outdated PATH fails preflight with actionable version mismatch',
      () async {
        final result = await resolve();
        expect(result.exitCode, isNonZero);
        expect(result.stderr, contains('Flutter 3.47.2 / Dart 3.13.2'));
        expect(result.stderr, contains('BAKA_FLUTTER_SDK'));
        expect('${result.stdout}'.trim(), isEmpty);
      },
    );

    test(
      'incompatible Dart and nonexistent configured SDK cannot pass',
      () async {
        final wrongDart = createSdk('wrong dart', '3.47.7', '3.13.2');
        expect((await resolve(explicit: wrongDart.path)).exitCode, isNonZero);
        expect(
          (await resolve(explicit: '${fixture.path}/missing')).exitCode,
          isNonZero,
        );
      },
    );

    test(
      'prerelease SDK does not satisfy stable release requirements',
      () async {
        final prerelease = createSdk('preview', '3.48.0-0.1.pre', '3.14.0');
        final result = await resolve(explicit: prerelease.path);
        expect(result.exitCode, isNonZero);
        expect(result.stderr, contains('stable Flutter SDK'));
      },
    );
    test('ARM64 build rejects an old SDK before compiling Rust', () async {
      final ndk = Directory('${fixture.path}/ndk');
      final toolchain = Directory(
        '${ndk.path}/toolchains/llvm/prebuilt/windows-x86_64/bin',
      );
      toolchain.createSync(recursive: true);
      File('${toolchain.path}/llvm-ar.exe').writeAsStringSync('');
      final build = File('scripts/build-arm64-v8a.bat').absolute.path;
      final result = await Process.run(
        build,
        ['release', ndk.path],
        runInShell: true,
        environment: {'BAKA_FLUTTER_SDK': oldSdk.path},
      );
      expect(result.exitCode, 4, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stderr, contains('Flutter 3.47.2 / Dart 3.13.2'));
      expect(result.stdout, isNot(contains('[1/3]')));
    });
  }, skip: !Platform.isWindows);
}
