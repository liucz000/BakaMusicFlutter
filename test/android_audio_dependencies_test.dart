import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android audio plugins share the host build plugin version', () {
    final settings = File('android/settings.gradle.kts').readAsStringSync();
    final hostVersion = RegExp(
      r'id\("com.android.application"\) version "([^"]+)"',
    ).firstMatch(settings)!.group(1)!;

    for (final plugin in ['just_audio', 'audio_service']) {
      final build = File('third_party/$plugin/android/build.gradle.kts')
          .readAsStringSync();
      expect(build, contains('val agpVersion = "$hostVersion"'));
      expect(build, contains('compileSdk = 37'));
    }
  });

  test('all playback Media3 modules use the verified stable version', () {
    final build = File('third_party/just_audio/android/build.gradle.kts')
        .readAsStringSync();
    expect(build, contains('val exoplayerVersion = "1.11.1"'));
    final modules = RegExp(
      r'implementation\("androidx.media3:([^:]+):([^\"]+)"\)',
    ).allMatches(build).toList();
    expect(
      modules.map((module) => module.group(1)),
      unorderedEquals([
        'media3-exoplayer',
        'media3-exoplayer-dash',
        'media3-exoplayer-hls',
        'media3-exoplayer-smoothstreaming',
      ]),
    );
    for (final module in modules) {
      expect(module.group(2), r'$exoplayerVersion');
    }
  });
}
