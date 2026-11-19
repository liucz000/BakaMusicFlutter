// Temporary Android entrypoint for physical-device regression, not production.
// Run scripts/surround_fixture_server.py then adb reverse tcp:18764 tcp:18764.
// Build with flutter build apk --release --target-platform android-arm64
// --split-per-abi -t tool/surround_device_probe.dart. Restore normal APK afterward.
// Add --dart-define=BAKA_SURROUND_PROBE_CASES=vorbis16 for only the 16-channel case.
// No app preferences/plugin registry/queue are touched. App-local volume 0.03.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/native_library.dart';
import 'package:baka_music/services/audio_compatibility.dart';

const base = 'http://127.0.0.1:18764';
const probeCases = String.fromEnvironment(
  'BAKA_SURROUND_PROBE_CASES',
  defaultValue: 'small51,large51,vorbis12',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final status = ValueNotifier('Device probe running…');
  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: ValueListenableBuilder(
            valueListenable: status,
            builder: (_, value, _) => Text(value),
          ),
        ),
      ),
    ),
  );
  final player = AudioPlayer();
  player.errorStream.listen((_) {});
  await player.setVolume(0.03);
  final reports = <Map<String, dynamic>>[];
  for (final name in probeCases.split(',')) {
    final report = <String, dynamic>{'case': name};
    int? engine;
    try {
      final result = await prepareAsync(name);
      engine = result.$1;
      final source = MediaSource.fromJson(result.$2);
      report['prepared'] = source.audioInfo;
      final loaded = await loadWithAudioCompatibility(
        source: source,
        isCurrent: () => true,
        onAttempt: (s, reason) {
          report['selected'] = s.audioInfo;
          report['fallbackCode'] = reason;
        },
        load: (s) async {
          await player
              .setUrl(s.url, headers: s.headers)
              .timeout(const Duration(seconds: 30));
        },
      );
      if (loaded == null) throw StateError('No source');
      unawaited(player.play());
      await Future<void>.delayed(const Duration(seconds: 4));
      report['positionMs'] = player.position.inMilliseconds;
      report['native'] = await player.audioDiagnostics();
      await player.pause();
      final paused = player.position;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      report['pauseStable'] =
          (player.position - paused).abs() < const Duration(milliseconds: 100);
      final target = name == 'small51'
          ? const Duration(seconds: 2)
          : name == 'vorbis16'
          ? const Duration(seconds: 3)
          : const Duration(seconds: 120);
      await player.seek(target).timeout(const Duration(seconds: 30));
      unawaited(player.play());
      await Future<void>.delayed(const Duration(seconds: 4));
      report['seekPositionMs'] = player.position.inMilliseconds;
      report['seekAdvanced'] =
          player.position > target + const Duration(seconds: 1);
      report['result'] = 'completed';
    } catch (error) {
      report['result'] = 'failed';
      report['error'] = error.toString();
    } finally {
      await player.stop();
      if (engine != null) {
        bakaNativeLibrary.lookupFunction<EngineFreeNative, EngineFreeDart>(
          'baka_engine_free',
        )(Pointer<Void>.fromAddress(engine));
      }
      reports.add(report);
      final client = HttpClient();
      try {
        final request = await client.postUrl(Uri.parse('$base/report'));
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(jsonEncode(reports));
        request.contentLength = bytes.length;
        request.add(bytes);
        await (await request.close()).drain<void>();
      } finally {
        client.close();
      }
    }
  }
  await player.dispose();
  status.value =
      'Probe complete. Restore production APK.\n${jsonEncode(reports)}';
}

(int, Map<String, dynamic>) prepare(String name) {
  final library = bakaNativeLibrary;
  final create = library.lookupFunction<EngineNewNative, EngineNewDart>(
    'baka_engine_new',
  );
  final call = library.lookupFunction<CallNative, CallDart>('baka_call');
  final free = library.lookupFunction<StringFreeNative, StringFreeDart>(
    'baka_string_free',
  );
  final script =
      "module.exports={platform:'probe',supportedQualities:['master'],getMediaSource:async()=>({url:'$base/$name'})};";
  final config = jsonEncode({'probe': script}).toNativeUtf8();
  final engine = create(config);
  malloc.free(config);
  if (engine == nullptr) throw StateError('Engine creation failed');
  final platform = ''.toNativeUtf8();
  final entry = '__playbackResolve'.toNativeUtf8();
  final args = jsonEncode([
    {
      'track': {'id': name, 'title': name},
      'platform': 'probe',
      'preferred': 'master',
      'fallback': false,
      'softwareFlac': name != 'vorbis16',
    },
  ]).toNativeUtf8();
  try {
    final result = call(engine, platform, entry, args);
    if (result == nullptr) {
      final error = library.lookupFunction<LastErrorNative, LastErrorDart>(
        'baka_last_error',
      )();
      final message = error == nullptr
          ? 'Native resolution failed'
          : error.toDartString();
      if (error != nullptr) free(error);
      throw StateError(message);
    }
    final text = result.toDartString();
    free(result);
    return (
      engine.address,
      (jsonDecode(text)['source'] as Map).cast<String, dynamic>(),
    );
  } catch (_) {
    library.lookupFunction<EngineFreeNative, EngineFreeDart>(
      'baka_engine_free',
    )(engine);
    rethrow;
  } finally {
    malloc.free(platform);
    malloc.free(entry);
    malloc.free(args);
  }
}

Future<(int, Map<String, dynamic>)> prepareAsync(String name) =>
    Isolate.run(() => prepare(name));
