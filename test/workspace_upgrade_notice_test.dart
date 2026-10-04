import 'dart:async';

import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/services/workspace_upgrade_notice.dart';
import 'package:baka_music/widgets/workspace_upgrade_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  WorkspaceUpgradeNoticeStore store, {
  double scale = 1,
  Brightness brightness = Brightness.light,
}) => MiuixSystemTheme(
  child: MaterialApp(
    theme: ThemeData(brightness: brightness),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        child: Column(
          children: [
            WorkspaceUpgradeNotice(store: store),
            const Text('Listen content'),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  test(
    'fresh acknowledgement prevents future additions from becoming an upgrade',
    () async {
      var acknowledged = false, probes = 0;
      final store = WorkspaceUpgradeNoticeStore(
        isAcknowledged: () async => acknowledged,
        probe: () async {
          probes++;
          return false;
        },
        acknowledge: () async => acknowledged = true,
      );
      expect(await store.shouldShow(), false);
      expect(acknowledged, true);
      expect(await store.shouldShow(), false);
      expect(probes, 1);
    },
  );
  test(
    'unavailable reads and failed writes do not acknowledge preservation',
    () async {
      var writes = 0;
      final unreadable = WorkspaceUpgradeNoticeStore(
        isAcknowledged: () async => false,
        probe: () async => throw StateError('private/path'),
        acknowledge: () async {
          writes++;
        },
      );
      await expectLater(unreadable.shouldShow(), throwsStateError);
      expect(writes, 0);
      final unsaved = WorkspaceUpgradeNoticeStore(
        isAcknowledged: () async => false,
        probe: () async => false,
        acknowledge: () async => throw StateError('failed write'),
      );
      await expectLater(unsaved.shouldShow(), throwsStateError);
    },
  );
  for (final language in ['zh-Hans', 'en', 'zh-Hant']) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'upgrade card dismisses once and fits large text $language/$brightness',
        (tester) async {
          activeLanguage = language;
          addTearDown(() => activeLanguage = 'zh-Hans');
          tester.view.physicalSize = const Size(320, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          var writes = 0;
          final save = Completer<void>();
          final store = WorkspaceUpgradeNoticeStore(
            isAcknowledged: () async => false,
            probe: () async => true,
            acknowledge: () async {
              writes++;
              await save.future;
            },
          );
          await tester.pumpWidget(
            host(store, scale: 2, brightness: brightness),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('workspace-upgrade-notice')),
            findsOneWidget,
          );
          expect(find.text(tr('原有数据已保留')), findsOneWidget);
          final cardBounds = tester.getRect(
            find.byKey(const ValueKey('workspace-upgrade-notice')),
          );
          final titleBounds = tester.getRect(find.text(tr('原有数据已保留')));
          expect(titleBounds.left - cardBounds.left, greaterThanOrEqualTo(12));
          expect(titleBounds.top - cardBounds.top, greaterThanOrEqualTo(12));
          expect(find.text('Listen content'), findsOneWidget);
          final action = find.text(tr('知道了'));
          await tester.ensureVisible(action);
          await tester.tap(action);
          await tester.pump();
          await tester.tap(action);
          await tester.pump();
          expect(writes, 1);
          save.complete();
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('workspace-upgrade-notice')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  testWidgets(
    'failed dismissal keeps the card and retries without exposing errors',
    (tester) async {
      var failing = true, writes = 0;
      final store = WorkspaceUpgradeNoticeStore(
        isAcknowledged: () async => false,
        probe: () async => true,
        acknowledge: () async {
          writes++;
          if (failing) throw StateError('private/path');
        },
      );
      await tester.pumpWidget(host(store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.text('操作失败，请重试。'), findsOneWidget);
      expect(find.textContaining('private/path'), findsNothing);
      failing = false;
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(writes, 2);
      expect(
        find.byKey(const ValueKey('workspace-upgrade-notice')),
        findsNothing,
      );
    },
  );
  testWidgets(
    'late read or dismissal after leaving does not affect another page',
    (tester) async {
      final ready = Completer<bool>(), save = Completer<void>();
      final store = WorkspaceUpgradeNoticeStore(
        isAcknowledged: () async => false,
        probe: () => ready.future,
        acknowledge: () => save.future,
      );
      await tester.pumpWidget(host(store));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      ready.complete(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(host(store));
      await tester.pumpAndSettle();
      await tester.tap(find.text('知道了'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      save.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
