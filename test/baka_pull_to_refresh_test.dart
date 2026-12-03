import 'dart:async';

import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/widgets/baka_pull_to_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> mount(
    WidgetTester tester, {
    required Future<void> Function() onRefresh,
    bool busy = false,
    bool dark = false,
    EdgeInsets padding = EdgeInsets.zero,
  }) => tester.pumpWidget(
    MiuixSystemTheme(
      child: MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: Scaffold(
          body: BakaPullToRefresh(
            onRefresh: onRefresh,
            isRefreshing: busy,
            contentPadding: padding,
            child: ListView(
              key: const ValueKey('feed'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: padding,
              children: const [SizedBox(height: 40, child: Text('Music'))],
            ),
          ),
        ),
      ),
    ),
  );

  MiuixPullToRefresh refresh(WidgetTester tester) =>
      tester.widget<MiuixPullToRefresh>(find.byType(MiuixPullToRefresh));

  for (final dark in [false, true]) {
    for (final size in [const Size(390, 844), const Size(844, 390)]) {
      testWidgets('short list pull awaits completion at $size dark=$dark', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final previousLanguage = activeLanguage;
        activeLanguage = 'zh-Hans';
        addTearDown(() => activeLanguage = previousLanguage);
        final done = Completer<void>();
        var calls = 0;
        await mount(
          tester,
          dark: dark,
          padding: const EdgeInsets.only(top: 72),
          onRefresh: () {
            calls++;
            return done.future;
          },
        );
        await tester.drag(
          find.byKey(const ValueKey('feed')),
          const Offset(0, 20),
        );
        await tester.pumpAndSettle();
        expect(calls, 0);
        await tester.drag(
          find.byKey(const ValueKey('feed')),
          const Offset(0, 250),
        );
        for (var i = 0; i < 90 && calls == 0; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(calls, 1);
        await tester.pump();
        expect(refresh(tester).isRefreshing, isTrue);
        expect(
          MiuixTheme.of(tester.element(find.byType(MiuixPullToRefresh)))
              .brightness,
          dark ? Brightness.dark : Brightness.light,
        );
        expect(refresh(tester).contentPadding, const EdgeInsets.only(top: 72));
        expect(find.byType(RefreshIndicator), findsNothing);
        expect(refresh(tester).refreshTexts, ['下拉刷新', '松开刷新', '正在刷新', '刷新结束']);
        // A second release must not start another operation while one is held.
        refresh(tester).onRefresh();
        expect(calls, 1);
        done.complete();
        await tester.pumpAndSettle();
        expect(refresh(tester).isRefreshing, isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('page loading blocks pulls and remains authoritative', (
    tester,
  ) async {
    var calls = 0;
    Future<void> load() async => calls++;
    await mount(tester, onRefresh: load, busy: true);
    refresh(tester).onRefresh();
    await tester.pump();
    expect(calls, 0);
    expect(refresh(tester).isRefreshing, isTrue);
    await mount(tester, onRefresh: load);
    await tester.pumpAndSettle();
    refresh(tester).onRefresh();
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(refresh(tester).isRefreshing, isFalse);
  });

  testWidgets('a failed refresh clears busy state and permits retry', (
    tester,
  ) async {
    final errors = <Object>[];
    final failure = StateError('refresh failed');
    var calls = 0;
    await mount(
      tester,
      onRefresh: () {
        calls++;
        return calls == 1 ? Future<void>.error(failure) : Future<void>.value();
      },
    );
    runZonedGuarded(
      () => refresh(tester).onRefresh(),
      (error, _) => errors.add(error),
    );
    await tester.pumpAndSettle();
    expect(errors, [failure]);
    expect(refresh(tester).isRefreshing, isFalse);
    refresh(tester).onRefresh();
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(refresh(tester).isRefreshing, isFalse);
  });

  testWidgets('completing after disposal does not update the retired page', (
    tester,
  ) async {
    final done = Completer<void>();
    await mount(tester, onRefresh: () => done.future);
    refresh(tester).onRefresh();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    done.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
