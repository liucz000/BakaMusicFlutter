import 'support/v2_fixture.dart';

import 'dart:async';
import 'dart:io';

import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/features/library/library_page.dart';
import 'package:baka_music/features/library/library_stat_card.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() => runWorkspaceCollectionTests('collections');

// Each scenario owns an engine for its entire lifetime; close is irreversible.
void runWorkspaceCollectionTests(String scenario) {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LibraryDb db;
  late LibraryService library;
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    final directory = await Directory.systemTemp.createTemp(
      'baka-workspace-detail-',
    );
    await databaseFactory.setDatabasesPath(directory.path);
    library = await LibraryService.open();
    db = await LibraryDb.open();
    bridge = await RustBridge.ensureCore();
    PlayerService.init(BakaAudioHandler(), bridge);
    addTearDown(() async {
      await db.database.close();
      await directory.delete(recursive: true);
    });
  });

  if (scenario == 'collections') {
    testWidgets(
      'remote detail waits expire, local detail continues and library refresh stays online',
      (tester) async {
        final fixture = await _WorkspaceFixture.open(tester, bridge);
        await fixture.run(() async {
          final app = fixture.app;
          await fixture.drive(
            bridge.importPlugin(
              'details.js',
              v2Fixture(
                id: 'fixture.details',
                capabilities: ['collections.members', 'auth.status'],
                prelude: 'let n=0;',
                handlers: """auth:{status:async()=>n},collections:{members:async({kind})=>{n++;return {items:kind==='album'?[{id:10,title:'Remote album',artist:'Fixture'}]:[{id:1,title:'Remote song',artist:'Fixture'}],nextCursor:null};}}""",
              ),
            ),
          );
          var release = fixture.holdPermits();
          final localRevision = fixture.own(ValueNotifier(0));
          final tab = fixture.own(ValueNotifier(2));
          final localTracks = <Track>[
            Track(providerId: 'local-fixture', id: 1, title: 'Local one'),
          ];
          Widget view(int index) => MiuixSystemTheme(
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: IndexedStack(
                  index: index,
                  children: [
                    const CollectionPage(
                      entity: MusicEntity(
                        providerId: 'fixture.details',
                        kind: SearchKind.artist,
                        raw: {'id': 1, 'title': 'Remote artist'},
                      ),
                    ),
                    CollectionPage(
                      entity: const MusicEntity(
                        providerId: 'local-fixture',
                        kind: SearchKind.sheet,
                        raw: {'id': 2, 'title': 'Local list'},
                      ),
                      localLoader: () async => List.of(localTracks),
                      localRevision: localRevision,
                    ),
                    LibraryPage(
                      padding: EdgeInsets.zero,
                      tabNotifier: tab,
                      snackbarHost: MiuixSnackbarHostState(),
                    ),
                  ],
                ),
              ),
            ),
          );
          final settle = fixture.settle;
          Future<T> drive<T>(Future<T> work) => fixture.drive(work);

          CollectionView collection(String title) => tester
              .widgetList<CollectionView>(
                find.byType(CollectionView, skipOffstage: false),
              )
              .singleWhere((v) => v.title == title);
          String? favorites() => tester
              .widgetList<LibraryStatCard>(
                find.byType(LibraryStatCard, skipOffstage: false),
              )
              .singleWhere((v) => v.label == '我喜欢')
              .value;
          await tester.pumpWidget(view(0));
          await settle();
          expect(
            fixture.captures,
            1,
            reason: 'local list and database reading require no plugin permit',
          );
          expect(collection('Local list').tracks.single.title, 'Local one');
          expect(favorites(), '0 首');
          await drive(app.runtime.switchMode(WorkspaceMode.local));
          localTracks.add(
            Track(providerId: 'local-fixture', id: 2, title: 'Local two'),
          );
          localRevision.value++;
          await settle();
          expect(collection('Local list').tracks.length, 2);
          await drive(
            library.toggleFavorite(
              Track(
                providerId: 'fixture.details',
                id: 3,
                title: 'Favorite fixture',
              ),
            ),
          );
          tab.value = 1;
          tab.value = 2;
          await settle();
          expect(favorites(), '0 首');
          expect(fixture.captures, 1);
          fixture.restorePermits();
          await drive(app.runtime.switchMode(WorkspaceMode.online));
          await settle();
          expect(favorites(), '1 首');
          expect(
            collection('Remote artist').tracks.single.title,
            'Remote song',
          );
          var count = await drive(
            bridge.callEntry('fixture.details', 'auth.status', [{}]),
          );
          release.complete();
          await settle();
          expect(
            await drive(
              bridge.callEntry('fixture.details', 'auth.status', [{}]),
            ),
            count,
          );
          collection('Remote artist').onSearch!();
          await tester.pump();
          await tester.enterText(find.byType(TextField), 'retained filter');
          await tester.pump(const Duration(milliseconds: 200));
          release = fixture.holdPermits();
          tester
              .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
              .onSelectionChanged!({true});
          await settle();
          await drive(app.runtime.switchMode(WorkspaceMode.local));
          fixture.restorePermits();
          await drive(app.runtime.switchMode(WorkspaceMode.online));
          await settle();
          expect(find.text('Remote album'), findsOneWidget);
          count = await drive(
            bridge.callEntry('fixture.details', 'auth.status', [{}]),
          );
          release.complete();
          await settle();
          expect(
            await drive(
              bridge.callEntry('fixture.details', 'auth.status', [{}]),
            ),
            count,
          );
          tester
              .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
              .onSelectionChanged!({false});
          await tester.pump();
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            'retained filter',
          );
          expect(
            collection('Remote artist').tracks,
            isEmpty,
            reason: 'retained filter still applies',
          );
        });
        expect(tester.takeException(), isNull);
      },
    );
  }

  if (scenario == 'metadata') {
    testWidgets(
      'supported artist metadata owns admission and retires old workspace waits',
      (tester) async {
        final fixture = await _WorkspaceFixture.open(tester, bridge);
        await fixture.run(() async {
          const providerId = 'fixture.artist-details';
          await fixture.drive(
            bridge.importPlugin('artist-details.js', _artistSource(providerId)),
          );
          final release = fixture.holdPermits();
          await tester.pumpWidget(_artistPage(providerId));
          await fixture.settle();
          expect(
            fixture.captures,
            2,
            reason:
                'members and supported metadata each retain their own permit',
          );
          CollectionView view() =>
              tester.widget<CollectionView>(find.byType(CollectionView));
          expect(view().title, 'Remote artist');
          expect(view().tracks, isEmpty);

          await fixture.drive(
            fixture.app.runtime.switchMode(WorkspaceMode.local),
          );
          await fixture.settle();
          expect(fixture.captures, 2);
          fixture.restorePermits();
          await fixture.drive(
            fixture.app.runtime.switchMode(WorkspaceMode.online),
          );
          await fixture.waitUntil(
            () => view().tracks.isNotEmpty,
            reason: 'current workspace members load independently of old waits',
          );
          expect(view().tracks.single.title, 'Remote song');
          expect(view().title, 'Remote artist');
          expect(
            await fixture.drive(
              bridge.callEntry(providerId, 'auth.status', [{}]),
            ),
            {'members': 1, 'details': 0},
          );

          fixture.trackPermits();
          release.complete();
          await fixture.waitUntil(
            () => view().title == 'Hydrated artist',
            reason: 'expired metadata resumes with exactly one fresh admission',
          );
          expect(
            fixture.captures,
            3,
            reason:
                'checking whether work can resume must not capture a permit',
          );
          fixture.restorePermits();
          expect(
            await fixture.drive(
              bridge.callEntry(providerId, 'auth.status', [{}]),
            ),
            {'members': 1, 'details': 1},
            reason: 'neither old-epoch wait may execute a provider handler',
          );
          expect(view().tracks.single.title, 'Remote song');
        });
        expect(tester.takeException(), isNull);
      },
    );
  }

  if (scenario == 'cleanup') {
    testWidgets('workspace fixture drains held work after its body fails', (
      tester,
    ) async {
      final fixture = await _WorkspaceFixture.open(tester, bridge);
      final failure = StateError('fixture body failed');
      await expectLater(
        fixture.run(() async {
          const providerId = 'fixture.cleanup-details';
          await fixture.drive(
            bridge.importPlugin(
              'cleanup-details.js',
              _artistSource(providerId),
            ),
          );
          fixture.holdPermits();
          await tester.pumpWidget(_artistPage(providerId));
          await fixture.waitUntil(
            () => fixture.captures == 2,
            reason: 'both artist admissions are held before failing the body',
          );
          throw failure;
        }),
        throwsA(same(failure)),
      );
      expect(fixture.pendingAdmissions, 0);
      expect(WorkspaceApplication.current, isNull);
      expect(bridge.pluginPermitProvider, isNull);
      expect(find.byType(CollectionPage), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}

String _artistSource(String providerId) => v2Fixture(
  id: providerId,
  capabilities: ['collections.members', 'entities.get', 'auth.status'],
  prelude: 'let members=0,details=0;',
  handlers: """
auth:{status:async()=>({members,details})},
entities:{get:async({entity})=>{details++;return {...entity,title:'Hydrated artist'};}},
collections:{members:async()=>{members++;return {items:[{id:1,title:'Remote song',artist:'Fixture'}],nextCursor:null};}}
""",
);

Widget _artistPage(String providerId) => MiuixSystemTheme(
  child: MaterialApp(
    home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: CollectionPage(
        entity: MusicEntity(
          providerId: providerId,
          kind: SearchKind.artist,
          raw: const {'id': 1, 'title': 'Remote artist'},
        ),
      ),
    ),
  ),
);

class _WorkspaceFixture {
  _WorkspaceFixture(this.tester, this.bridge, this.policy, this.app)
    : _provider = bridge.pluginPermitProvider!;

  static Future<_WorkspaceFixture> open(
    WidgetTester tester,
    RustBridge bridge,
  ) async {
    late _WorkspaceFixture fixture;
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      final policy = WorkspaceService.native(bridge);
      await policy.restore();
      final app = WorkspaceApplication.attach(
        policy: policy,
        bridge: bridge,
        downloads: WorkspaceStartupStep(
          WorkspaceNetworkCapability.download,
          (_, _) async {},
          stop: () async {},
        ),
      );
      fixture = _WorkspaceFixture(tester, bridge, policy, app);
      await app.runtime.unlock(confirmed: true);
      await app.runtime.switchMode(WorkspaceMode.online);
    });
    return fixture;
  }

  final WidgetTester tester;
  final RustBridge bridge;
  final WorkspaceService policy;
  final WorkspaceApplication app;
  final Future<Map<String, dynamic>> Function() _provider;
  final _releases = <Completer<void>>[];
  final _admissions = <Future<void>>[];
  final _notifiers = <ChangeNotifier>[];
  int captures = 0, pendingAdmissions = 0;

  T own<T extends ChangeNotifier>(T notifier) {
    _notifiers.add(notifier);
    return notifier;
  }

  Future<Map<String, dynamic>> _capture([Completer<void>? release]) {
    pendingAdmissions++;
    final result = () async {
      final token = (await policy.acquire(WorkspaceNetworkCapability.plugin))
          .toNativeToken();
      captures++;
      if (release != null) await release.future;
      return token;
    }();
    _admissions.add(
      result.then<void>(
        (_) => pendingAdmissions--,
        onError: (Object _, StackTrace _) => pendingAdmissions--,
      ),
    );
    return result;
  }

  Completer<void> holdPermits() {
    final release = Completer<void>();
    _releases.add(release);
    bridge.pluginPermitProvider = () => _capture(release);
    return release;
  }

  void trackPermits() => bridge.pluginPermitProvider = _capture;

  void restorePermits() => bridge.pluginPermitProvider = _provider;

  Future<void> _tick() async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await _tick();
    }
  }

  Future<void> waitUntil(
    bool Function() ready, {
    required String reason,
  }) async {
    for (var i = 0; i < 150 && !ready(); i++) {
      await _tick();
    }
    expect(ready(), isTrue, reason: reason);
  }

  Future<T> drive<T>(Future<T> work) async {
    var done = false;
    final Future<({T? value, Object? error, StackTrace? stack})> result = work
        .then<({T? value, Object? error, StackTrace? stack})>(
          (value) => (value: value, error: null, stack: null),
          onError: (Object error, StackTrace stack) =>
              (value: null, error: error, stack: stack),
        )
        .whenComplete(() => done = true);
    await waitUntil(() => done, reason: 'workspace action must complete');
    final outcome = await result;
    if (outcome.error != null) {
      Error.throwWithStackTrace(outcome.error!, outcome.stack!);
    }
    return outcome.value as T;
  }

  Future<void> run(Future<void> Function() body) async {
    Object? bodyError;
    StackTrace? bodyStack;
    final cleanupErrors = <String>[];
    Future<void> cleanup(String stage, FutureOr<void> Function() action) async {
      try {
        await action();
      } catch (error, stack) {
        cleanupErrors.add('$stage: $error\n$stack');
      }
    }

    try {
      await body();
    } catch (error, stack) {
      bodyError = error;
      bodyStack = stack;
    } finally {
      // Failed widget tests leave their tree mounted. Retire consumers before
      // releasing waits, then drive real I/O while their fake zone still runs.
      try {
        await cleanup(
          'unmount',
          () => tester.pumpWidget(const SizedBox.shrink()),
        );
      } finally {
        restorePermits();
        for (final release in _releases) {
          if (!release.isCompleted) release.complete();
        }
        try {
          await cleanup('admissions', () => drive(Future.wait(_admissions)));
          await cleanup('pump', tester.pump);
        } finally {
          try {
            await cleanup('close', () => drive(app.close()));
          } finally {
            try {
              await cleanup('application dispose', app.dispose);
            } finally {
              try {
                await cleanup('policy dispose', policy.dispose);
              } finally {
                for (final notifier in _notifiers) {
                  await cleanup('notifier dispose', notifier.dispose);
                }
              }
            }
          }
        }
      }
    }
    if (cleanupErrors.isNotEmpty) {
      throw TestFailure(
        [
          if (bodyError != null) 'Test body: $bodyError\n$bodyStack',
          ...cleanupErrors,
        ].join('\n\n'),
      );
    }
    if (bodyError != null) {
      Error.throwWithStackTrace(bodyError, bodyStack!);
    }
  }
}
