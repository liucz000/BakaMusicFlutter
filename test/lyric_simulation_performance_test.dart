import 'package:baka_music/lyric/native_lyric_timeline.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';

// Frozen wrappers from before per-simulation sample reuse. Formulas stay Rust.
class _OriginalFollow extends Simulation {
  _OriginalFollow(
    this.start,
    this.target,
    this.velocity,
    this.delay,
    this.parameters,
  );
  final double start, target, velocity, delay;
  final NativeLyricSpringParameters parameters;
  @override
  double x(double time) => time < delay
      ? start
      : NativeLyricMath.followSpring(
          time - delay,
          start,
          target,
          velocity,
          parameters.stiffness,
          parameters.damping,
          0,
        );
  @override
  double dx(double time) => time < delay
      ? 0
      : NativeLyricMath.followSpring(
          time - delay,
          start,
          target,
          velocity,
          parameters.stiffness,
          parameters.damping,
          1,
        );
  @override
  bool isDone(double time) =>
      time >= delay && (x(time) - target).abs() < .25 && dx(time).abs() < .25;
}

class _OriginalScale extends Simulation {
  _OriginalScale(
    this.start,
    this.velocity,
    this.active,
    this.playing,
    this.background,
  );
  final double start, velocity;
  final bool active, playing, background;
  double get target => NativeLyricMath.lineScale(
    0,
    start,
    velocity,
    active,
    playing,
    background,
    2,
  );
  @override
  double x(double time) => NativeLyricMath.lineScale(
    time,
    start,
    velocity,
    active,
    playing,
    background,
    0,
  );
  @override
  double dx(double time) => NativeLyricMath.lineScale(
    time,
    start,
    velocity,
    active,
    playing,
    background,
    1,
  );
  @override
  bool isDone(double time) =>
      (x(time) - target).abs() < .0001 && dx(time).abs() < .0001;
}

class _OriginalSubline extends Simulation {
  _OriginalSubline(this.start, this.target);
  final double start, target;
  @override
  double x(double time) =>
      NativeLyricMath.sublineMotion(time, start, target, 0);
  @override
  double dx(double time) =>
      NativeLyricMath.sublineMotion(time, start, target, 1);
  @override
  bool isDone(double time) =>
      time >= NativeLyricMath.sublineMotion(0, start, target, 2);
}

typedef _Factory = Simulation Function();

int _bits(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

void _compare(Simulation actual, Simulation original) {
  final times = [
    0.0,
    -0.0,
    -1.0,
    .049,
    .05,
    .1,
    .249,
    .25,
    .35,
    .45,
    1.0,
    5.0,
    .15,
    .15,
    .35,
    .35,
    0.0,
    -0.0,
    double.infinity,
    double.negativeInfinity,
    double.nan,
    double.nan,
  ];
  for (var round = 0; round < 3; round++) {
    for (final time in times) {
      // Change query order; isDone must also work before x/dx have been read.
      if (round == 0) expect(actual.isDone(time), original.isDone(time));
      if (round == 1) expect(_bits(actual.dx(time)), _bits(original.dx(time)));
      expect(
        _bits(actual.x(time)),
        _bits(original.x(time)),
        reason: 'x($time)',
      );
      expect(
        _bits(actual.dx(time)),
        _bits(original.dx(time)),
        reason: 'dx($time)',
      );
      expect(actual.isDone(time), original.isDone(time), reason: 'done($time)');
    }
  }
  // A velocity read at another time must not invalidate/reuse the position key.
  for (final time in [.15, .3, .15]) {
    expect(_bits(actual.x(time)), _bits(original.x(time)));
    expect(_bits(actual.dx(time + .1)), _bits(original.dx(time + .1)));
    expect(_bits(actual.x(time)), _bits(original.x(time)));
    expect(actual.isDone(time), original.isDone(time));
  }
}

void main() {
  test('follow samples preserve values and completion across query orders and seeks', () {
    for (final parameters in [
      const NativeLyricSpringParameters(),
      const NativeLyricSpringParameters(stiffness: 220, damping: 32),
      const NativeLyricSpringParameters(stiffness: 100, damping: 0),
    ]) {
      for (final delay in [0.0, .05, .25]) {
        _compare(
          NativeLyricSpring(10, 200, -30, delay: delay, parameters: parameters),
          _OriginalFollow(10, 200, -30, delay, parameters),
        );
      }
    }
  });

  test('scale samples preserve every target and interrupted velocity', () {
    for (final active in [false, true]) {
      for (final playing in [false, true]) {
        for (final background in [false, true]) {
          for (final start in [0.75, .97, 1.0]) {
            final actual = NativeLyricScaleSpring(
              start,
              -.2,
              active: active,
              playing: playing,
              background: background,
            );
            final original = _OriginalScale(
              start,
              -.2,
              active,
              playing,
              background,
            );
            _compare(actual, original);
            expect(_bits(actual.target), _bits(original.target));
          }
        }
      }
    }
  });

  test(
    'separate simulations and invalid immutable inputs never share results',
    () {
      for (final start in [0.0, -0.0, double.nan, double.infinity]) {
        for (final velocity in [-.2, double.nan]) {
          _compare(
            NativeLyricScaleSpring(
              start,
              velocity,
              active: false,
              playing: true,
              background: false,
            ),
            _OriginalScale(start, velocity, false, true, false),
          );
          for (final parameters in [
            const NativeLyricSpringParameters(stiffness: 0),
            const NativeLyricSpringParameters(damping: -1),
          ]) {
            _compare(
              NativeLyricSpring(start, 200, velocity, parameters: parameters),
              _OriginalFollow(start, 200, velocity, 0, parameters),
            );
          }
        }
      }
      final first = NativeLyricSpring(10, 200, -30);
      final second = NativeLyricSpring(30, 10, 50);
      for (final time in [.15, .3, .15]) {
        expect(
          _bits(first.x(time)),
          _bits(
            _OriginalFollow(
              10,
              200,
              -30,
              0,
              const NativeLyricSpringParameters(),
            ).x(time),
          ),
        );
        expect(
          _bits(second.x(time)),
          _bits(
            _OriginalFollow(
              30,
              10,
              50,
              0,
              const NativeLyricSpringParameters(),
            ).x(time),
          ),
        );
      }
    },
  );

  test('manual simulation query benchmark against original wrappers', () {
    const parameters = NativeLyricSpringParameters();
    final cases = <String, (_Factory, _Factory)>{
      'follow': (
        () => _OriginalFollow(10, 200, -30, 0, parameters),
        () => NativeLyricSpring(10, 200, -30),
      ),
      'follow-delayed': (
        () => _OriginalFollow(10, 200, -30, .25, parameters),
        () => NativeLyricSpring(10, 200, -30, delay: .25),
      ),
      'scale-main': (
        () => _OriginalScale(1, -.2, false, true, false),
        () => NativeLyricScaleSpring(
          1,
          -.2,
          active: false,
          playing: true,
          background: false,
        ),
      ),
      'scale-bg': (
        () => _OriginalScale(1, -.2, false, true, true),
        () => NativeLyricScaleSpring(
          1,
          -.2,
          active: false,
          playing: true,
          background: true,
        ),
      ),
      'subline': (
        () => _OriginalSubline(.3, .618),
        () => NativeLyricSublineSimulation(.3, .618),
      ),
    };
    double run(_Factory make, bool velocity) {
      var checksum = 0.0;
      for (var round = 0; round < 1000; round++) {
        final simulation = make();
        for (var frame = 0; frame < 240; frame++) {
          final time = frame / 120;
          checksum += simulation.x(time);
          if (velocity) checksum += simulation.dx(time);
          if (simulation.isDone(time)) break;
        }
      }
      return checksum;
    }

    for (final entry in cases.entries) {
      final factories = [entry.value.$1, entry.value.$2];
      final velocity = entry.key.startsWith('scale-');
      final expected = run(factories[0], velocity);
      expect(run(factories[1], velocity), expected);
      for (var warmup = 0; warmup < 3; warmup++) {
        for (final make in factories) {
          run(make, velocity);
        }
      }
      final samples = [<int>[], <int>[]];
      for (var sample = 0; sample < 7; sample++) {
        for (final index in sample.isEven ? [0, 1] : [1, 0]) {
          final watch = Stopwatch()..start();
          final result = run(factories[index], velocity);
          watch.stop();
          expect(result, expected);
          samples[index].add(watch.elapsedMicroseconds);
        }
      }
      for (final sample in samples) {
        sample.sort();
      }
      debugPrint(
        '${entry.key}: simulations=1000 original=${samples[0][3] / 1000}ms production=${samples[1][3] / 1000}ms',
      );
    }
  }, skip: !const bool.fromEnvironment('BAKA_LYRIC_SIMULATION_BENCHMARK'));
}
