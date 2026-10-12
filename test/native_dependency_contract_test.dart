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

  test(
    'JNI entry points acquire an owned environment without changing ABI',
    () {
      final manifest = File('rust/crates/baka-ffi/Cargo.toml')
          .readAsStringSync();
      final source = File('rust/crates/baka-ffi/src/local_alac_jni.rs')
          .readAsStringSync();
      expect(manifest, contains('jni = { version = "0.22.4" }'));
      expect(source, isNot(contains('JNIEnv')));
      expect(RegExp(r'mut env: EnvUnowned').allMatches(source).length, 4);
      expect(RegExp(r'env.with_env\(').allMatches(source).length, 4);
      for (final method in ['Open', 'Length', 'Read', 'Close']) {
        expect(source, contains('BakaAlacDataSource_native$method('));
      }
      expect(source, contains('jni::jni_str!("java/io/IOException")'));
      expect(source, contains('output.len(env)'));
      expect(
        RegExp(r'output\s*\.set_region\(env, offset, &signed\)')
            .hasMatch(source),
        isTrue,
      );
      expect(source, contains('min(256 * 1024)'));
      expect(source, contains('libc::F_DUPFD_CLOEXEC'));
      expect(source, isNot(contains('get_array_length')));
      expect(source, isNot(contains('set_byte_array_region')));
    },
  );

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
