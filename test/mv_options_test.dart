import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_video.dart';
import 'package:baka_music/features/mv/mv_labels.dart';
import 'package:baka_music/features/mv/mv_player_page.dart';
import 'package:baka_music/services/mv_playback_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('MV labels follow the mainstream player naming', () {
    expect(formatMvQualityLabel('4k', key: '4k'), '4K');
    expect(formatMvQualityLabel('720p60'), '720P 60');
    expect(formatMvQualityLabel('1080p+'), '1080P+');
    expect(formatMvQualityLabel('8k'), '8K');
    expect(formatMvQualityLabel('hdr'), 'HDR');
    expect(formatMvQualityLabel('dolby_vision'), 'Dolby Vision');
    expect(formatMvQualityLabel('2160p', key: '2160p'), '4K');
    expect(formatMvQualityLabel('1080p 60fps', key: '1080p60'), '1080P 60');
    expect(formatMvQualityLabel('1080p HDR', key: '1080p'), '1080P HDR');
    expect(formatMvQualityLabel('720p', key: '720p'), '720P');
    expect(formatMvQualityLabel('480p', key: '480p'), '480P');
    expect(formatMvQualityLabel('360p', key: '360p'), '360P');
    expect(formatMvQualityLabel('自动', key: 'auto'), 'AUTO');
    expect(formatMvQualityLabel('1080P 高帧率', key: '1080p_hfr'), '1080P 60');
    expect(formatMvQualityLabel('臻品视听', key: '4k_hfr'), '臻品视听');
    expect(
      formatMvQualityLabel('杜比视界&杜比全景声', key: 'dolby_vision'),
      '杜比视界&杜比全景声',
    );
    expect(formatMvSpeedLabel(1), '1x');
  });

  test(
    'selected quality display keeps premium names rather than internal keys',
    () {
      final source = VideoSource.fromJson({
        'url': 'https://video.test/mv',
        'headers': <String, String>{},
        'backupUrls': <String>[],
        'videoQuality': '4k_hfr',
        'availableVideoQualities': [
          {'key': '4k_hfr', 'label': '臻品视听'},
        ],
      });
      expect(source.quality, '4k_hfr');
      expect(source.qualityLabel, '臻品视听');
      expect(formatMvQualityLabel(source.qualityLabel), '臻品视听');
    },
  );

  Widget view(Widget child) => MaterialApp(
    home: Scaffold(
      body: Material(
        // The dialog's Material is outside its dark Theme in the actual route.
        child: DefaultTextStyle(
          style: const TextStyle(color: Colors.black),
          child: Theme(
            data: ThemeData.dark(useMaterial3: true).copyWith(
              colorScheme: const ColorScheme.dark(
                primary: Colors.white,
                onSurface: Colors.white,
              ),
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(width: 320, child: child),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('speed and quality titles override inherited black text', (
    tester,
  ) async {
    final source = VideoSource.fromJson({
      'url': 'https://video.test/mv.mp4',
      'headers': <String, String>{},
      'backupUrls': <String>[],
      'videoQuality': '720p',
      'availableVideoQualities': [
        {'key': '720p', 'label': '720p', 'sizeText': '12.6 MB'},
      ],
    });
    for (final entry in <String, Widget>{
      '播放速度': const MvSpeedSheet(speed: 1),
      '清晰度': MvQualitySheet(
        track: Track(providerId: 'fixture', id: 1, title: 'MV'),
        source: source,
      ),
    }.entries) {
      await tester.pumpWidget(view(entry.value));
      expect(
        tester.widget<Text>(find.text(entry.key)).style!.color,
        Colors.white,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('MV quality and speed labels use uppercase suffixes', (
    tester,
  ) async {
    final source = VideoSource.fromJson({
      'url': 'https://video.test/mv.mp4',
      'headers': <String, String>{},
      'backupUrls': <String>[],
      'videoQuality': '720p',
      'availableVideoQualities': [
        {'key': '720p', 'label': '720p 高清', 'sizeText': '12.6 MB'},
      ],
    });

    await tester.pumpWidget(view(MvSpeedSheet(speed: 1)));
    expect(find.text('1x'), findsOneWidget);
    expect(find.text('1X'), findsNothing);

    await tester.pumpWidget(
      view(
        MvQualitySheet(
          track: Track(providerId: 'fixture', id: 1, title: 'MV'),
          source: source,
        ),
      ),
    );
    expect(find.text('720P'), findsOneWidget);
    expect(find.text('720p 高清'), findsNothing);
  });

  testWidgets(
    'download picker defaults to playback quality but returns an independent key',
    (tester) async {
      final source = VideoSource.fromJson({
        'url': 'https://video.test/mv.mp4',
        'headers': <String, String>{},
        'backupUrls': <String>[],
        'videoQuality': '1080p',
        'availableVideoQualities': [
          {'key': '1080p', 'label': '1080p', 'sizeText': '80 MB'},
          {'key': '4k', 'label': '4K', 'sizeText': '120 MB'},
        ],
      });
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  chosen = await showModalBottomSheet<String>(
                    context: context,
                    builder: (_) => MvQualitySheet(
                      track: Track(providerId: 'fixture', id: 1, title: 'MV'),
                      source: source,
                      forDownload: true,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('下载 MV · 选择画质'), findsOneWidget);
      expect(find.text('120 MB'), findsOneWidget);
      await tester.tap(find.text('4K'));
      await tester.pumpAndSettle();
      expect(chosen, '4k');
      expect(source.quality, '1080p');
    },
  );

  testWidgets(
    'volume slider updates continuously and mute restores chosen level',
    (tester) async {
      final playback = MvPlaybackController(
        resolve: (_) => throw StateError('unused'),
      );
      await tester.pumpWidget(view(MvVolumeSheet(playback: playback)));
      expect(tester.widget<Text>(find.text('音量')).style!.color, Colors.white);
      final slider = find.byKey(const ValueKey('mv-volume-slider'));
      final rect = tester.getRect(slider);
      await tester.tapAt(Offset(rect.left + rect.width * .35, rect.center.dy));
      await tester.pumpAndSettle();
      final selected = playback.volume;
      expect(selected, inExclusiveRange(.2, .5));
      expect(find.text('${(selected * 100).round()}%'), findsOneWidget);
      await tester.tap(find.byTooltip('静音'));
      await tester.pumpAndSettle();
      expect(playback.volume, 0);
      expect(find.text('0%'), findsOneWidget);
      await tester.tap(find.byTooltip('取消静音'));
      await tester.pumpAndSettle();
      expect(playback.volume, selected);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      playback.dispose();
    },
  );
}
