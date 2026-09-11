import 'dart:ffi';
import 'dart:isolate';

import 'package:baka_music/rust/native_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final entry in {
    'android': 'libbaka_ffi.so',
    'linux': 'libbaka_ffi.so',
    'macos': 'libbaka_ffi.dylib',
    'windows': 'baka_ffi.dll',
  }.entries) {
    test('${entry.key} opens the expected library lazily, once', () {
      final calls = <String>[];
      final handle = DynamicLibrary.process();
      final loader = NativeLibraryLoader(
        entry.key,
        openLibrary: (name) {
          calls.add(name);
          return handle;
        },
        processLibrary: () => throw StateError('Unexpected process lookup'),
      );
      expect(calls, isEmpty);
      expect(loader.library, same(handle));
      expect(loader.library, same(handle));
      expect(calls, [entry.value]);
    });
  }

  test('iOS uses a cached process handle without opening a dynamic file', () {
    var calls = 0;
    final handle = DynamicLibrary.process();
    final loader = NativeLibraryLoader(
      'ios',
      openLibrary: (_) => throw StateError('Unexpected dynamic loading'),
      processLibrary: () {
        calls++;
        return handle;
      },
    );
    expect(calls, 0);
    expect(loader.library, same(handle));
    expect(loader.library, same(handle));
    expect(calls, 1);
  });

  test('unknown platforms fail explicitly, without a Windows fallback', () {
    final loader = NativeLibraryLoader(
      'unknown',
      openLibrary: (_) => throw StateError('Unexpected dynamic loading'),
      processLibrary: () => throw StateError('Unexpected process lookup'),
    );
    expect(() => loader.library, throwsUnsupportedError);
  });

  test('load failures propagate to the caller', () {
    final error = ArgumentError('missing library');
    final loader = NativeLibraryLoader(
      'windows',
      openLibrary: (_) => throw error,
    );
    expect(() => loader.library, throwsA(same(error)));
  });

  test(
    'process policy can initialize independently inside worker isolates',
    () async {
      // Host process handles exercise isolate initialization, not Apple ABI.
      Future<bool> initialize() => Isolate.run(() {
        final loader = NativeLibraryLoader('ios');
        return identical(loader.library, loader.library);
      });
      expect(await Future.wait([initialize(), initialize()]), [true, true]);
    },
  );
}
