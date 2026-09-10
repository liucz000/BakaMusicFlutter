import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

class RecordingMenu extends TrackIdentityMenu {
  RecordingMenu(Map<String, dynamic> data) : super(data, 'p');
  Map<String, dynamic>? destination;
  SearchKind? kind;
  String? copied;
  @override
  Future<void> open(
    BuildContext context,
    Map<String, dynamic> raw,
    SearchKind kind,
  ) async {
    destination = raw;
    this.kind = kind;
  }

  @override
  Future<void> copy(BuildContext context, String payload) async {
    copied = payload;
  }
}

void main() {
  for (final multiple in [false, true]) {
    testWidgets(
      'single tap navigates and long press copies (${multiple ? 'multiple' : 'single'} artist)',
      (tester) async {
        late BuildContext context;
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (c) {
                    context = c;
                    return const SizedBox();
                  },
                ),
              ),
            ),
          ),
        );
        final menu = RecordingMenu({
          'artist': {
            'title': '作者',
            'copy': 'all-artists',
            'children': [
              {
                'title': 'A',
                'copy': 'artist-A',
                'entity': {'id': '1', 'singerMID': 'mid-A'},
              },
              if (multiple)
                {
                  'title': 'B',
                  'copy': 'artist-B',
                  'entity': {'id': '2', 'singerMID': 'mid-B'},
                },
            ],
          },
          'album': {
            'entity': {'id': '3', 'albumMID': 'album-mid'},
            'copy': 'album-ids',
          },
        });
        var pending = menu.handle(context, 'identity:artist');
        if (multiple) {
          await tester.pumpAndSettle();
          await tester.tap(find.text('B'));
          await tester.pumpAndSettle();
        }
        await pending;
        expect(menu.kind, SearchKind.artist);
        expect(menu.destination!['id'], multiple ? '2' : '1');
        expect(menu.destination!['singerMID'], multiple ? 'mid-B' : 'mid-A');
        expect(menu.copied, isNull);
        if (multiple) {
          pending = menu.handle(context, 'identity:artist');
          await tester.pumpAndSettle();
          await tester.longPress(find.text('B'));
          await tester.pumpAndSettle();
          await pending;
          expect(menu.copied, 'artist-B');
        }
        await menu.handle(context, 'identity:copy:artist');
        expect(menu.copied, 'all-artists');
        await menu.handle(context, 'identity:album');
        expect(menu.kind, SearchKind.album);
        expect(menu.destination, {'id': '3', 'albumMID': 'album-mid'});
        await menu.handle(context, 'identity:copy:album');
        expect(menu.copied, 'album-ids');
      },
    );
  }
  testWidgets(
    'missing destination copies names instead of opening a broken page',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final menu = RecordingMenu({
        'artist': {'children': [], 'copy': 'A'},
        'album': {'entity': null, 'copy': 'Album'},
      });
      await menu.handle(context, 'identity:artist');
      expect(menu.copied, 'A');
      await menu.handle(context, 'identity:album');
      expect(menu.copied, 'Album');
      expect(menu.destination, isNull);
    },
  );
}
