import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('QuickJS Android bindings use the upgraded LP64 API', () {
    final manifest = File('rust/vendor/rquickjs-sys/Cargo.toml')
        .readAsStringSync();
    expect(manifest, contains('version = "0.14.0"'));
    final engine = File('rust/vendor/rquickjs-sys/quickjs/quickjs.h')
        .readAsStringSync();
    expect(engine, contains('#define QJS_VERSION_MAJOR 0'));
    expect(engine, contains('#define QJS_VERSION_MINOR 16'));
    expect(engine, contains('#define QJS_VERSION_PATCH 2'));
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

  test('Symphonia uses matched source and explicit end-of-stream checks', () {
    final manifest = File('rust/crates/baka-proxy/Cargo.toml')
        .readAsStringSync();
    final vendor = File('rust/vendor/symphonia-bundle-flac/Cargo.toml')
        .readAsStringSync();
    expect(manifest, contains('version = "0.6.1"'));
    expect(vendor, contains('version = "0.6.1"'));
    for (final file in ['local_alac.rs', 'flac.rs']) {
      final source = File('rust/crates/baka-proxy/src/$file')
          .readAsStringSync();
      expect(source, contains('make_audio_decoder'));
      expect(source, contains('copy_to_vec_interleaved'));
      expect(source, contains('io::ErrorKind::UnexpectedEof'));
      expect(source, contains('u64::try_from(packet.pts.get())'));
      expect(source, isNot(contains('SampleBuffer')));
    }
  });
}
