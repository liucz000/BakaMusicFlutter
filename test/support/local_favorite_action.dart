import 'package:flutter_test/flutter_test.dart';

Future<void> tapLocalFavorite(WidgetTester tester, String label) async {
  final more = find.byTooltip('歌曲选项').first;
  await tester.ensureVisible(more);
  await tester.tap(more);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}
