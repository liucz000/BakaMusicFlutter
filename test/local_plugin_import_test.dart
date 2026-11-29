import 'package:baka_music/features/plugins/local_plugin_import.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cc.baka.music/documents');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  for (final count in [0, 1, 3]) {
    test('imports $count selected files sequentially', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'pickPlugin');
        return List.generate(
          count,
          (i) => {'name': '$i.js', 'payload': 'source$i'},
        );
      });
      final imported = <String>[];
      var importing = false;
      await importLocalPlugins(
        importPlugin: (name, source) async {
          expect(importing, isFalse);
          importing = true;
          await Future<void>.delayed(Duration.zero);
          expect(source, 'source${imported.length}');
          imported.add(name);
          importing = false;
        },
      );
      expect(imported, List.generate(count, (i) => '$i.js'));
    });
  }

  test('cancelled picker does not import', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    await importLocalPlugins(
      importPlugin: (_, _) async => fail('unexpected import'),
    );
  });

  test('read and validation failures do not stop later imports', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {'name': 'first.js', 'payload': 'first'},
        {'name': 'large.js', 'error': '插件超过 10 MB'},
        {'name': 'invalid.js', 'payload': 'invalid'},
        {'name': 'last.js', 'payload': 'last'},
      ],
    );
    final imported = <String>[];
    await expectLater(
      importLocalPlugins(
        importPlugin: (name, source) async {
          if (source == 'invalid') {
            throw const FormatException('invalid script');
          }
          imported.add(name);
        },
      ),
      throwsA(
        isA<LocalPluginImportException>()
            .having((e) => e.imported, 'imported', 2)
            .having((e) => e.failures.length, 'failures', 2)
            .having(
              (e) => e.toString(),
              'file names',
              allOf(contains('large.js'), contains('invalid.js')),
            ),
      ),
    );
    expect(imported, ['first.js', 'last.js']);
  });

  test('picker errors propagate', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'document_io'),
    );
    await expectLater(
      importLocalPlugins(importPlugin: (_, _) async {}),
      throwsA(isA<PlatformException>()),
    );
  });

  test(
    'unsupported format failures retain the filename and allow later imports',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => [
          {'name': 'unknown.js', 'payload': 'unknown'},
          {'name': 'valid.js', 'payload': 'valid'},
        ],
      );
      await expectLater(
        importLocalPlugins(
          importPlugin: (name, source) async {
            if (source == 'unknown') {
              throw const FormatException('Unsupported plugin format');
            }
          },
        ),
        throwsA(
          isA<LocalPluginImportException>()
              .having((e) => e.imported, 'imported', 1)
              .having(
                (e) => e.failures.single,
                'failure',
                contains('unknown.js'),
              ),
        ),
      );
    },
  );
}
