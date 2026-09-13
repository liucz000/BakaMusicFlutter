import 'package:baka_music/features/settings/bluetooth_lyric_preference.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/widgets/baka_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final language in ['zh-Hans', 'zh-Hant', 'en']) {
    for (final size in [const Size(320, 640), const Size(840, 400)]) {
      testWidgets('$language accessible preference at $size', (tester) async {
        final previous = activeLanguage;
        activeLanguage = language;
        addTearDown(() => activeLanguage = previous);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final enabled = ValueNotifier(true);
        addTearDown(enabled.dispose);
        final errors = <Object>[];
        var fail = false;
        await tester.pumpWidget(
          MaterialApp(
            home: MiuixSystemTheme(
              child: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  textScaler: const TextScaler.linear(2),
                ),
                child: MiuixScaffold(
                  content: (padding) => SingleChildScrollView(
                    padding: padding,
                    child: BakaCard(
                      insideMargin: EdgeInsets.zero,
                      child: BluetoothLyricPreference(
                        enabled: enabled,
                        onChanged: (value) async {
                          if (fail) throw StateError('storage');
                          enabled.value = value;
                        },
                        onError: errors.add,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(tr('蓝牙歌词')), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(BluetoothLyricPreference),
            matching: find.byType(BakaCard),
          ),
          findsOneWidget,
        );
        expect(find.text(tr('在支持的车载屏幕上显示逐行歌词，同时更新手机锁屏标题')), findsOneWidget);
        final row = tester.widget<MiuixSwitchPreference>(
          find.byType(MiuixSwitchPreference),
        );
        expect(row.value, isTrue);
        row.onChanged(false);
        await tester.pumpAndSettle();
        expect(enabled.value, isFalse);
        fail = true;
        tester
            .widget<MiuixSwitchPreference>(find.byType(MiuixSwitchPreference))
            .onChanged(true);
        await tester.pumpAndSettle();
        expect(enabled.value, isFalse);
        expect(errors, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }
  }
}
