import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File('lib/player/player_page.dart').readAsStringSync();

  test('lyric taps seek immediately without a floating confirmation', () {
    expect(source, contains('onTap: () => _seekToLyricLine(index)'));
    expect(source, contains('NativeLyricFollowTimeline()'));
    expect(source, contains('itemCount: _groups.length'));
    expect(source, contains('child: LyricGroupEffect('));
    expect(source, contains('opacity: NativeLyricMath.groupOpacity('));
    expect(source, contains('nonDynamic: _nativeTimeline.isNonDynamic'));
    expect(source, contains('presentationActive: groupActive'));
    expect(source, contains('browsing: false'));
    expect(source, contains('LyricBrowseScrollController()'));
    expect(
      source,
      contains('followOffset: _manualMode ? _followOffset : null'),
    );
    expect(source, contains('NativeLyricMath.groupBlur('));
    expect(source, contains('child: LyricViewportEdgeBlur('));
    expect(source, contains('blurEnabled: !mobileLyrics'));
    expect(source, contains('shortestSide < 600'));
    expect(source, contains('latestBufferedGroup'));
    expect(source, contains('MediaQuery.sizeOf(context).width <= 1024'));
    expect(source, contains('itemExtentBuilder:'));
    expect(source, contains('valueListenable: _lyricGeometry'));
    expect(source, contains('_groupBeforeHeights'));
    expect(source, contains('bool reportedActive'));
    expect(source, contains('onHeightChanged:'));
    expect(source, isNot(contains('_MeasureSize(')));
    expect(source, contains('index: groupIndex'));
    expect(source, contains('parameters: _lyricSpringParameters'));
    expect(source, contains('alignmentOverride: _lines[group.main].isDuet'));
    for (final path in [
      'lib/services/bluetooth_lyric_service.dart',
      'lib/desktop_lyrics/desktop_lyric_overlay.dart',
    ]) {
      final consumer = File(path).readAsStringSync();
      expect(consumer, contains('NativeLyricTimeline()'));
      // The desktop overlay also uses a follow timeline for intro/interlude
      // dots. Its active lyric lines still come from the non-latching timeline.
      expect(consumer, contains('final _timeline = NativeLyricTimeline();'));
      if (path.endsWith('bluetooth_lyric_service.dart')) {
        expect(consumer, isNot(contains('NativeLyricFollowTimeline()')));
      } else {
        expect(
          consumer,
          contains('final _waitingTimeline = NativeLyricFollowTimeline();'),
        );
      }
    }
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
    expect(seek, contains('_player.handler'));
    expect(seek, contains('.seek(_clock.audioPositionForLyric'));
    expect(seek, contains('_needsLyricTimelineSeek = true'));
    expect(seek, contains('.then((_)'));
    expect(seek, contains('_manualExitTimer?.cancel()'));
    expect(seek, contains('_autoScrollRevision++'));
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
