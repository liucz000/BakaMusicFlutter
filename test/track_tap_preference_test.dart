import 'package:baka_music/features/settings/track_tap_preference.dart';
import 'package:baka_music/features/settings/compact_dropdown_preference.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final fail in [false, true]) {
    testWidgets('Miuix selection persists only on success (fail=$fail)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final behavior = ValueNotifier(TrackTapBehavior.playList);
      addTearDown(behavior.dispose);
      var errors = 0;
      await tester.pumpWidget(
        MiuixSystemTheme(
          child: MaterialApp(
            home: MiuixScaffold(
              content: (padding) => Padding(
                padding: padding,
                child: BakaCard(
                  child: TrackTapPreference(
                    behavior: behavior,
                    onChanged: (value) async {
                      if (fail) throw StateError('fixture save failure');
                      behavior.value = value;
                    },
                    onError: (_) => errors++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(CompactDropdownPreference), findsOneWidget);
      expect(find.text('整个列表'), findsOneWidget);
      expect(find.text('替换当前播放队列'), findsOneWidget);
      expect(find.text('播放整个列表'), findsNothing);
      await tester.tap(find.text('点击歌曲时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅加入并播放该歌曲').last);
      await tester.pumpAndSettle();
      expect(
        behavior.value,
        fail ? TrackTapBehavior.playList : TrackTapBehavior.playSingle,
      );
      expect(errors, fail ? 1 : 0);
      expect(find.text(fail ? '整个列表' : '仅此歌曲'), findsOneWidget);
      expect(find.text(fail ? '替换当前播放队列' : '保留队列，加入并播放'), findsOneWidget);
      expect(find.text('仅加入并播放该歌曲'), findsNothing);
      final preference = tester.widget<CompactDropdownPreference>(
        find.byType(CompactDropdownPreference),
      );
      expect(preference.enabled, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
