import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:baka_music/data/db/library_db.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/features/settings/settings_page.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/library_service.dart';
import 'package:baka_music/services/external_document_inbox.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_library_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_loading_test.dart' show ControlledAudioPlayer;
import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late HttpServer server;
  late ControlledAudioPlayer audio;
  late BakaAudioHandler handler;
  late RustBridge bridge;
  late WorkspaceService policy;
  late WorkspaceLibraryBinding binding;
  final uploads = <String>[];
  final requests = <String>[];

  setUp(() {
    uploads.clear();
    requests.clear();
    ExternalDocumentInbox.instance.takePending();
  });

  testWidgets('external confirmation excludes manual backup operations', (
    tester,
  ) async {
    final snackbar = MiuixSnackbarHostState();
    addTearDown(snackbar.dispose);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: SettingsPage(padding: EdgeInsets.zero, snackbarHost: snackbar),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(MiuixArrowPreference, tr('从 WebDAV 恢复')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    ExternalDocumentInbox.instance.requeue([
      const ExternalDocument(name: 'first.json', path: ''),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('first.json'), findsOneWidget);
    for (final label in ['导出备份', '导入备份', '备份到 WebDAV', '从 WebDAV 恢复']) {
      final action = find.widgetWithText(
        MiuixArrowPreference,
        tr(label),
        skipOffstage: false,
      );
      expect(tester.widget<MiuixArrowPreference>(action).enabled, false);
    }
    await tester.tap(find.widgetWithText(TextButton, tr('取消')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MiuixArrowPreference>(
            find.widgetWithText(MiuixArrowPreference, tr('从 WebDAV 恢复')),
          )
          .enabled,
      true,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('documents delivered during a confirmation are drained next', (
    tester,
  ) async {
    final snackbar = MiuixSnackbarHostState();
    addTearDown(snackbar.dispose);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          home: SettingsPage(padding: EdgeInsets.zero, snackbarHost: snackbar),
        ),
      ),
    );
    await tester.pumpAndSettle();
    ExternalDocumentInbox.instance.requeue([
      const ExternalDocument(name: 'first.json', path: ''),
    ]);
    await tester.pumpAndSettle();
    ExternalDocumentInbox.instance.requeue([
      const ExternalDocument(name: 'later.json', path: ''),
    ]);
    await tester.tap(find.widgetWithText(TextButton, tr('取消')));
    await tester.pumpAndSettle();
    expect(find.text('later.json'), findsOneWidget);
    expect(ExternalDocumentInbox.instance.pending, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, tr('取消')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('leaving Settings retains the complete unhandled inbox batch', (
    tester,
  ) async {
    final snackbar = MiuixSnackbarHostState();
    addTearDown(snackbar.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(
          navigatorKey: navigator,
          home: const SizedBox.shrink(),
        ),
      ),
    );
    final route = MaterialPageRoute<void>(
      builder: (_) =>
          SettingsPage(padding: EdgeInsets.zero, snackbarHost: snackbar),
    );
    unawaited(navigator.currentState!.push(route));
    await tester.pumpAndSettle();
    const documents = [
      ExternalDocument(name: 'first.json', path: ''),
      ExternalDocument(name: 'second.json', path: ''),
      ExternalDocument(name: 'third.json', path: ''),
    ];
    ExternalDocumentInbox.instance.requeue(documents);
    await tester.pumpAndSettle();
    expect(find.text('first.json'), findsOneWidget);
    navigator.currentState!.removeRoute(route);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, tr('取消')));
    await tester.pumpAndSettle();
    expect(ExternalDocumentInbox.instance.pending, documents);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('baka-settings-backup-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => directory.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (_) async => null,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add('${request.method} ${request.uri.path}');
      final body = await utf8.decoder.bind(request).join();
      if (request.method == 'PUT') {
        uploads.add(body);
        request.response.statusCode = HttpStatus.created;
      } else {
        request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({
      'download.directory': '${directory.path}/downloads',
      'backup.webdav.url': 'http://127.0.0.1:${server.port}/dav',
      'backup.webdav.username': 'fixture-user',
      'backup.webdav.password': 'fixture-password',
    });
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(directory.path);
    final library = await LibraryService.open();
    bridge = await RustBridge.ensure({});
    for (final (id, version, enabled, srcUrl) in [
      ('test.backup-active', '1.2.3', true, 'https://fixture.test/active.js'),
      (
        'test.backup-disabled',
        '2.3.4',
        false,
        'https://fixture.test/disabled.js',
      ),
      ('test.backup-local', '3.4.5', true, ''),
    ]) {
      await bridge.importPlugin(
        '$id.js',
        v2Fixture(
          id: id,
          capabilities: ['auth.status'],
          handlers: 'auth:{status:()=>({})}',
          metadata: {'version': version},
        ),
        srcUrl: srcUrl,
        initialEnabled: enabled,
      );
    }
    expect(
      bridge.installedPlugins.every((p) => !p.containsKey('platform')),
      true,
    );
    expect(bridge.pluginFor('test.backup-disabled'), isNull);
    final playlist = await library.createPlaylist('Backup fixture');
    await library.addTracksToPlaylist(playlist, [
      for (final id in <Object>[1, '1'])
        Track.fromJson({
          'id': id,
          'title': 'Song $id',
        }, providerId: 'test.backup-active'),
    ]);
    await library.toggleFavorite(
      Track.fromJson({
        'id': 'favorite',
        'title': 'Favorite',
      }, providerId: 'test.backup-active'),
    );
    audio = ControlledAudioPlayer()
      ..loaded.complete(const Duration(minutes: 3));
    handler = BakaAudioHandler(audioPlayer: audio);
    PlayerService.init(handler, bridge);
    await DownloadService.open(QualityResolver(bridge), bridge);
    policy = WorkspaceService.native(bridge);
    await policy.restore();
    binding = WorkspaceLibraryBinding(policy: policy, bridge: bridge);
  });

  tearDownAll(() async {
    await policy.fault();
    binding.dispose();
    policy.dispose();
    await server.close(force: true);
    await DownloadService.instance.closeForTesting();
    await handler.closeMediaArtwork();
    await audio.dispose();
    await (await LibraryDb.open()).database.close();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      null,
    );
    await directory.delete(recursive: true);
  });

  for (final webdav in [false, true]) {
    testWidgets(
      '${webdav ? 'WebDAV' : 'local'} Settings export preserves V2 plugin versions and music',
      (tester) async {
        await tester.runAsync(() async {
          if (webdav) {
            await policy.unlock(confirmed: true);
            await policy.switchMode(WorkspaceMode.online);
          } else {
            await policy.switchMode(WorkspaceMode.local);
          }
        });
        final snackbar = MiuixSnackbarHostState();
        addTearDown(snackbar.dispose);
        await tester.pumpWidget(
          MiuixSystemTheme(
            child: MaterialApp(
              home: MiuixScaffold(
                content: (padding) =>
                    SettingsPage(padding: padding, snackbarHost: snackbar),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final action = find.widgetWithText(
          MiuixArrowPreference,
          tr(webdav ? '备份到 WebDAV' : '导出备份'),
        );
        await tester.scrollUntilVisible(
          action,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.widget<MiuixArrowPreference>(action).enabled, true);
        // Native policy acquisition and transfer must run in the real I/O zone.
        await tester.runAsync(() => tester.tap(action));
        await tester.pump();
        // Observe completed native/file I/O and the restored interaction guard.
        MiuixSnackbarData? message;
        for (var i = 0; i < 250; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          message = await snackbar.newestSnackbarData();
          if (message != null &&
              tester.widget<MiuixArrowPreference>(action).enabled) {
            break;
          }
        }
        expect(message?.visuals.message, tr(webdav ? 'WebDAV 备份成功' : '备份已导出'));
        expect(tester.widget<MiuixArrowPreference>(action).enabled, true);
        final payload = await tester.runAsync(() async {
          if (webdav) {
            expect(requests, [
              'MKCOL /dav/BakaMusic',
              'PUT /dav/BakaMusic/BakaMusicBackup.json',
            ]);
            return uploads.single;
          }
          expect(requests, isEmpty);
          final file =
              (await directory
                          .list()
                          .where(
                            (entry) => entry.uri.pathSegments.last.startsWith(
                              'BakaMusicBackup-',
                            ),
                          )
                          .toList())
                      .single
                  as File;
          return file.readAsString();
        });
        final backup = parseBackupPayload(payload!);
        expect(
          {for (final p in backup.plugins) p.srcUrl: p.version},
          {
            'https://fixture.test/active.js': '1.2.3',
            'https://fixture.test/disabled.js': '2.3.4',
          },
        );
        expect(backup.musicSheets, hasLength(2));
        final playlist = backup.musicSheets.singleWhere(
          (sheet) => sheet['title'] == 'Backup fixture',
        );
        expect((playlist['musicList'] as List).map((track) => track['id']), [
          1,
          '1',
        ]);
        final favorites = backup.musicSheets.singleWhere(
          (sheet) => sheet['id'] == LibraryService.favoritePlaylistId,
        );
        expect(favorites['musicList'].single['id'], 'favorite');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}
