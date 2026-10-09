import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/player/player_page.dart').readAsStringSync();

  test('lyric taps seek immediately without a floating confirmation', () {
    expect(source, contains('onTap: () => _seekToLyricLine(index)'));
    expect(source, isNot(contains('_manualTargetLine')));
    expect(source, isNot(contains('_manualTargetTime')));
    expect(source, isNot(contains('_enterManualModeAt')));
    final seek = source
        .split('void _seekToLyricLine(int index) {')[1]
        .split('void _enterManualDrag()')[0];
    expect(
      seek,
      contains('_clock.audioPositionForLyric(_lines[index].startTime)'),
    );
    expect(seek, contains('_player.handler.seek('));
    expect(seek, contains('_manualExitTimer?.cancel()'));
    expect(seek, contains('_autoScrollDebounce?.cancel()'));
    expect(seek, contains('_measurementCorrection?.cancel()'));
    expect(seek, contains('_manualMode = false'));
    expect(seek, contains('_lastAutoScrollIndex = -1'));
    expect(seek, isNot(contains('_scrollToLine(')));
    expect(seek, isNot(contains('.play(')));
  });

  test('manual dragging still resumes lyric following after inactivity', () {
    final drag = source
        .split('void _enterManualDrag() {')[1]
        .split('class LyricLineTile')[0];
    expect(drag, contains('_manualMode = true'));
    expect(drag, contains('Timer(const Duration(seconds: 5)'));
    expect(drag, contains('_manualMode = false'));
    expect(drag, contains('_lastAutoScrollIndex = -1'));
  });
}
