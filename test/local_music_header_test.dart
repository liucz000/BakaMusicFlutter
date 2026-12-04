import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:baka_music/ui/shell/workspace_page_scaffold.dart';
import 'package:baka_music/ui/shell/workspace_top_app_bar.dart';
import 'package:baka_music/ui/wallpaper/theme_wallpaper.dart';
import 'package:baka_music/features/local_music/local_track_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_track_list_test.dart' show IndexedArtworkLibrary;

class _ScaffoldCalls extends RecursiveAstVisitor<void> {
  final calls = <ArgumentList>[];

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'WorkspacePageScaffold') {
      calls.add(node.argumentList);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (node.constructorName.type.toSource() == 'WorkspacePageScaffold') {
      calls.add(node.argumentList);
    }
    super.visitInstanceCreationExpression(node);
  }
}

void main() {
  testWidgets(
    'external search reveals the editor after a long catalog scroll',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final library = IndexedArtworkLibrary();
      Widget host(int request) => MiuixTheme(
        data: MiuixThemeData.light(),
        child: MaterialApp(
          home: Scaffold(
            body: LocalTrackList(
              library: library,
              source: 's',
              pinnedSearch: true,
              collapsibleSearch: true,
              searchRequest: request,
              onPlay: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpWidget(host(0));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -2500));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('local-song-search-toggle')),
        findsOneWidget,
      );
      await tester.pumpWidget(host(1));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('local-library-search'));
      expect(search, findsOneWidget);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(
        tester.getRect(search).top,
        greaterThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('local-song-search-toggle')))
              .bottom,
        ),
      );
      expect(tester.getRect(search).bottom, lessThanOrEqualTo(600));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'tab lists collapse the root header and pin song search $brightness',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final library = IndexedArtworkLibrary();
        await tester.pumpWidget(
          MiuixTheme(
            data: brightness == Brightness.dark
                ? MiuixThemeData.dark()
                : MiuixThemeData.light(),
            child: MaterialApp(
              home: DefaultTabController(
                length: 2,
                child: Builder(
                  builder: (context) => WorkspacePageScaffold(
                    title: 'Music',
                    subtitle: 'Browse music',
                    content: (padding) => Padding(
                      padding: padding,
                      child: LocalTrackList(
                        library: library,
                        source: 's',
                        pinnedSearch: true,
                        collapsibleSearch: true,
                        onPlay: (_) async {},
                        browseController: DefaultTabController.of(context),
                        searchFooter: const TabBar(
                          tabs: [
                            Tab(text: 'Songs'),
                            Tab(text: 'Albums'),
                          ],
                        ),
                        browsePages: [
                          ListView.builder(
                            key: const ValueKey('album-list'),
                            itemCount: 100,
                            itemBuilder: (_, i) =>
                                SizedBox(height: 80, child: Text('Album $i')),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = find.byType(WorkspaceTopAppBar);
        final expanded = tester.getSize(bar).height;
        final behavior = tester.widget<WorkspaceTopAppBar>(bar).scrollBehavior!;
        await tester.drag(find.byType(ListView).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(behavior.state.collapsedFraction, 1);
        expect(tester.getSize(bar).height, lessThan(expanded));
        final toolbar = find.byKey(const ValueKey('local-song-search-toggle'));
        expect(toolbar, findsOneWidget);
        await tester.tap(toolbar);
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('local-library-search'));
        final searchTop = tester.getTopLeft(search).dy;
        await tester.drag(find.byType(ListView).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(search).dy, searchTop);
        expect(
          tester.getRect(toolbar).top,
          greaterThanOrEqualTo(tester.getRect(bar).bottom),
        );
        await tester.drag(find.byType(ListView).first, const Offset(0, 3000));
        await tester.pumpAndSettle();
        expect(behavior.state.collapsedFraction, 0);
        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        // Horizontal page movement must not collapse the large header.
        expect(behavior.state.collapsedFraction, 0);
        await tester.drag(
          find.byKey(const ValueKey('album-list')),
          const Offset(0, -500),
        );
        await tester.pumpAndSettle();
        expect(behavior.state.collapsedFraction, 1);
        await tester.drag(
          find.byKey(const ValueKey('album-list')),
          const Offset(0, 3000),
        );
        await tester.pumpAndSettle();
        expect(behavior.state.collapsedFraction, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  // LocalMusicRuntime.open uses dart:io Platform and rejects desktop hosts
  // synchronously. Check the real mobile entry's wiring with the parser, then
  // exercise that shared scaffold policy below without opening a music engine.
  test('mobile music entry delegates root header sizing to shared policy', () {
    final calls = _ScaffoldCalls();
    parseString(
      content: File('lib/features/local_music/android_local_music_page.dart')
          .readAsStringSync(),
    ).unit.accept(calls);
    expect(calls.calls, hasLength(1));
    final arguments = <String, Expression>{
      for (final argument
          in calls.calls.single.arguments.whereType<NamedArgument>())
        argument.name.lexeme: argument.argumentExpression,
    };
    expect(arguments.containsKey('compactHeader'), isFalse);
    expect(arguments['secondary']!.toSource(), '!widget.root');
    final topBar = arguments['topBar']! as ConditionalExpression;
    expect(topBar.condition.toSource(), 'widget.root');
    expect(topBar.thenExpression, isA<NullLiteral>());
    expect(
      topBar.elseExpression.toSource(),
      contains('WallpaperSmallTopAppBar('),
    );
    expect(topBar.elseExpression.toSource(), contains('Icons.arrow_back'));
  });

  for (final scenario in [
    (size: const Size(390, 844), large: true, small: false),
    (size: const Size(320, 568), large: false, small: true),
    (size: const Size(844, 390), large: false, small: false),
  ]) {
    testWidgets(
      'root music shared header follows window policy ${scenario.size}',
      (tester) async {
        tester.view.physicalSize = scenario.size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MiuixTheme(
            data: MiuixThemeData.light(),
            child: MaterialApp(
              home: WorkspacePageScaffold(
                title: 'Music',
                subtitle: 'Find music for the moment',
                content: (padding) =>
                    ListView(padding: padding, children: const [Text('Songs')]),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byType(WorkspaceTopAppBar),
          scenario.large ? findsOneWidget : findsNothing,
        );
        expect(
          find.byType(WallpaperSmallTopAppBar),
          scenario.small ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('secondary music keeps back toolbar in landscape', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MiuixTheme(
        data: MiuixThemeData.light(),
        child: MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: Text('Origin')),
        ),
      ),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) => WorkspacePageScaffold(
          title: 'Music',
          subtitle: '',
          secondary: true,
          topBar: WallpaperSmallTopAppBar(
            title: 'Local audio',
            navigationIcon: MiuixIconButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Icon(Icons.arrow_back),
            ),
          ),
          content: (padding) =>
              Padding(padding: padding, child: const Text('Songs')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(WorkspaceTopAppBar), findsNothing);
    expect(find.byType(WallpaperSmallTopAppBar), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('Origin'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
