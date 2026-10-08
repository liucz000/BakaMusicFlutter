import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> tapLocalFavorite(
  WidgetTester tester,
  String label, {
  String? trackId,
}) async {
  final element = tester.element(
    trackId == null
        ? find.byTooltip('歌曲选项').last
        : find.byKey(ValueKey('local-favorite-$trackId')),
  );
  final more = find.byElementPredicate((e) => identical(e, element));
  await Scrollable.ensureVisible(element, alignment: .6);
  await tester.pumpAndSettle();
  await tester.tap(more);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}
