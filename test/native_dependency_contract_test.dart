import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('QuickJS Android bindings use the upgraded LP64 API', () {
    final manifest = File('rust/vendor/rquickjs-sys/Cargo.toml')
        .readAsStringSync();
    expect(manifest, contains('version = "0.14.0"'));
    for (final architecture in ['aarch64', 'x86_64']) {
      final base = 'rust/vendor/rquickjs-sys/src/bindings';
      final upstream = File('$base/$architecture-unknown-linux-musl.rs')
          .readAsBytesSync();
      expect(
        File('$base/$architecture-linux-android.rs').readAsBytesSync(),
        upstream,
      );
      expect(
        File('$base/$architecture-unknown-linux-gnu.rs').readAsBytesSync(),
        upstream,
      );
    }
  });

  test('QuickJS retains matched Apple SDK binding generation', () {
    final build = File('rust/vendor/rquickjs-sys/build.rs').readAsStringSync();
    expect(build, contains('if target_os == "ios"'));
    expect(build, contains('let compiler = builder.get_compiler();'));
    expect(build, contains('.detect_include_paths(!ios)'));
    expect(build, contains('if target == host'));
  });
}
