import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/player/flowing_artwork_surface.dart';
import 'package:baka_music/player/flowing_background.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Use the running SDK's compiler and test asset directory so the frozen shader
// is never added to production assets or tied to a developer's SDK path.
Future<ui.FragmentProgram> _loadReference() async {
  final engine = File(Platform.resolvedExecutable).parent;
  final compiler = File.fromUri(
    engine.uri.resolve(Platform.isWindows ? 'impellerc.exe' : 'impellerc'),
  );
  final assets = Platform.environment['UNIT_TEST_ASSETS'];
  expect(
    assets,
    isNotNull,
    reason: 'Run with flutter test on a host platform.',
  );
  const key = 'test_shaders/player_flowing_reference.frag';
  final output = File.fromUri(Directory(assets!).uri.resolve(key));
  await output.parent.create(recursive: true);
  final result = await Process.run(compiler.path, [
    '--sksl',
    '--runtime-stage-vulkan',
    '--iplr',
    '--input=${File('test/fixtures/shaders/player_flowing_reference.frag').absolute.path}',
    '--sl=${output.path}',
    '--spirv=${output.path}.spirv',
    '--include=${Directory.fromUri(engine.uri.resolve('shader_lib/')).path}',
  ]);
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  return ui.FragmentProgram.fromAsset(key);
}

Future<ui.Image> _artwork({bool detailed = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const bounds = Rect.fromLTWH(0, 0, 64, 64);
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(64, 49),
        [
          const Color(0xffedb385),
          const Color(0xff405275),
          const Color(0xff8cad98),
        ],
        [0, .46, 1],
      ),
  );
  if (detailed) {
    canvas.drawCircle(const Offset(17, 39), 12, Paint()..color = Colors.red);
    canvas.drawRect(
      const Rect.fromLTWH(37, 11, 9, 32),
      Paint()..color = Colors.blue,
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(64, 64);
  picture.dispose();
  final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
  image.dispose();
  // The surface always receives the full 600x600 preprocessed background, not
  // a sharp cover. Keep that pipeline in the comparison: nearest texel sampling
  // at an artificial sharp edge amplifies even subpixel rounding differences.
  final prepared = await Isolate.run(() => processFlowingBackground(png));
  final decoded = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    prepared.pixels,
    prepared.width,
    prepared.height,
    ui.PixelFormat.rgba8888,
    decoded.complete,
  );
  final background = await decoded.future;
  if (const bool.fromEnvironment('BAKA_FLOW_SHADER_ARTIFACTS')) {
    final file = File(
      'artifacts/flowing-shader/background-${detailed ? 'shapes' : 'gradient'}.png',
    );
    await file.parent.create(recursive: true);
    final png = await background.toByteData(format: ui.ImageByteFormat.png);
    await file.writeAsBytes(png!.buffer.asUint8List());
  }
  return background;
}

ui.Picture _record({
  required ui.FragmentShader shader,
  required ui.Image artwork,
  required Size size,
  required double ratio,
  required double seconds,
  required bool reference,
}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(ratio);
  if (reference) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, seconds)
      ..setFloat(3, ratio)
      ..setImageSampler(0, artwork);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  } else {
    FlowingArtworkPainter(
      shader,
      artwork,
      AlwaysStoppedAnimation(seconds),
      pixelRatio: ratio,
    ).paint(canvas, size);
  }
  return recorder.endRecording();
}

Future<Uint8List> _render({
  required ui.FragmentShader shader,
  required ui.Image artwork,
  required Size size,
  required double ratio,
  required double seconds,
  required bool reference,
  String? pngName,
}) async {
  final picture = _record(
    shader: shader,
    artwork: artwork,
    size: size,
    ratio: ratio,
    seconds: seconds,
    reference: reference,
  );
  final image = await picture.toImage(
    (size.width * ratio).ceil(),
    (size.height * ratio).ceil(),
  );
  try {
    if (pngName != null &&
        const bool.fromEnvironment('BAKA_FLOW_SHADER_ARTIFACTS')) {
      final file = File('artifacts/flowing-shader/$pngName.png');
      await file.parent.create(recursive: true);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(png!.buffer.asUint8List());
    }
    return (await image.toByteData())!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

({int maximum, double mean}) _expectClose(
  Uint8List expected,
  Uint8List actual,
  String context,
) {
  expect(actual.length, expected.length, reason: context);
  var maximum = 0;
  var total = 0;
  var opaque = true;
  for (var index = 0; index < actual.length; index++) {
    if (index % 4 == 3) {
      if (actual[index] != 255 || expected[index] != 255) opaque = false;
      continue;
    }
    final difference = (actual[index] - expected[index]).abs();
    total += difference;
    maximum = math.max(maximum, difference);
  }
  // CPU and raster-backend trig differ slightly; nearest texel boundaries can
  // amplify that into a few isolated color codes. Allow at most 4/255 locally
  // and .02/255 on average, with opaque alpha excluded from the RGB mean.
  final mean = total / (actual.length * .75);
  expect(opaque, isTrue, reason: context);
  expect(maximum, lessThanOrEqualTo(4), reason: context);
  expect(mean, lessThan(.02), reason: context);
  return (maximum: maximum, mean: mean);
}

void main() {
  Future<ui.FragmentProgram>? referenceProgram;
  for (final detailed in [false, true]) {
    testWidgets('flow matches original shader pixels: detailed=$detailed', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final reference = (await (referenceProgram ??= _loadReference()))
            .fragmentShader();
        final production = (await FlowingArtworkSurface.loadProgram())
            .fragmentShader();
        final artwork = await _artwork(detailed: detailed);
        var worstDifference = 0;
        var worstMean = 0.0;
        try {
          for (final size in [
            const Size(48, 104),
            const Size(104, 48),
            const Size(64, 64),
          ]) {
            for (final ratio in [1.0, 2.0, 3.0]) {
              for (final seconds in [
                0.0,
                1 / 120,
                1 / 60,
                12.345,
                3599.99,
                21600.123,
                86400.125,
              ]) {
                final expected = await _render(
                  shader: reference,
                  artwork: artwork,
                  size: size,
                  ratio: ratio,
                  seconds: seconds,
                  reference: true,
                );
                final actual = await _render(
                  shader: production,
                  artwork: artwork,
                  size: size,
                  ratio: ratio,
                  seconds: seconds,
                  reference: false,
                );
                final difference = _expectClose(
                  expected,
                  actual,
                  'size=$size ratio=$ratio seconds=$seconds',
                );
                worstDifference = math.max(worstDifference, difference.maximum);
                worstMean = math.max(worstMean, difference.mean);
              }
            }
          }
          debugPrint(
            'flow pixel comparison: maxChannelDelta=$worstDifference '
            'maxMeanRgbDelta=$worstMean',
          );
        } finally {
          reference.dispose();
          production.dispose();
          artwork.dispose();
        }
      });
    });
  }

  testWidgets('flow preserves full-resolution portrait and landscape frames', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final reference = (await (referenceProgram ??= _loadReference()))
          .fragmentShader();
      final production = (await FlowingArtworkSurface.loadProgram())
          .fragmentShader();
      final artwork = await _artwork(detailed: true);
      try {
        for (final size in [const Size(400, 869), const Size(869, 400)]) {
          final frames = <Uint8List>[];
          for (final original in [true, false]) {
            frames.add(
              await _render(
                shader: original ? reference : production,
                artwork: artwork,
                size: size,
                ratio: 3,
                seconds: 12.345,
                reference: original,
                pngName:
                    '${original ? 'original' : 'optimized'}-${size.width.toInt()}',
              ),
            );
          }
          final difference = _expectClose(frames[0], frames[1], '$size DPR 3');
          debugPrint('flow full-resolution $size: $difference');
        }
      } finally {
        reference.dispose();
        production.dispose();
        artwork.dispose();
      }
    });
  });

  testWidgets('manual paired shader raster benchmark', (tester) async {
    await tester.runAsync(() async {
      final reference = (await (referenceProgram ??= _loadReference()))
          .fragmentShader();
      final production = (await FlowingArtworkSurface.loadProgram())
          .fragmentShader();
      final artwork = await _artwork();
      try {
        for (final size in [const Size(400, 869), const Size(869, 400)]) {
          const ratio = 3.0;
          final samples = {true: <int>[], false: <int>[]};
          // Includes uniforms, recording, software raster and GPU-style readback;
          // this is host work, not a device GPU/frame-time measurement.
          for (var sample = -3; sample < 7; sample++) {
            for (final original
                in sample.isEven ? [true, false] : [false, true]) {
              final watch = Stopwatch()..start();
              final bytes = await _render(
                shader: original ? reference : production,
                artwork: artwork,
                size: size,
                ratio: ratio,
                seconds: 12.345 + math.max(sample, 0) / 120,
                reference: original,
              );
              watch.stop();
              expect(bytes[3], 255);
              if (sample >= 0) {
                samples[original]!.add(watch.elapsedMicroseconds);
              }
            }
          }
          for (final values in samples.values) {
            values.sort();
          }
          debugPrint(
            'flow host raster $size DPR $ratio: '
            'original=${samples[true]![3] / 1000}ms '
            'production=${samples[false]![3] / 1000}ms',
          );
        }
      } finally {
        reference.dispose();
        production.dispose();
        artwork.dispose();
      }
    });
  }, skip: !const bool.fromEnvironment('BAKA_FLOW_SHADER_BENCHMARK'));
}
