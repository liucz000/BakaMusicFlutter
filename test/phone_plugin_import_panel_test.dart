import 'dart:async';

import 'package:baka_music/features/plugins/phone_plugin_import_panel.dart';
import 'package:baka_music/plugins/phone_plugin_import.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

const _waiting = PhoneImportStatus(
  sessionId: 'session',
  state: 'waiting',
  addresses: [
    PhoneImportAddress(
      name: 'Wi-Fi',
      url: 'http://192.168.1.2:4000/?token=SECRET',
    ),
    PhoneImportAddress(
      name: 'Ethernet',
      url: 'http://192.168.2.2:4000/?token=SECRET',
    ),
  ],
  expiresInSeconds: 120,
);
const _pending = PhoneImportStatus(
  sessionId: 'session',
  state: 'pending',
  addresses: [],
  expiresInSeconds: 100,
  submissionId: 'submission',
  sourceHost: 'plugins.example',
);
const _preview = PhoneImportPreview(
  id: 'preview',
  items: [
    PhoneImportPreviewItem(
      name: 'Test plugin',
      author: 'Author',
      version: '1.0.0',
      kind: 'resolver',
    ),
  ],
);

class _Client implements PhonePluginImportClient {
  PhoneImportStatus status = _waiting;
  Completer<PhoneImportStatus>? starting;
  Completer<PhoneImportStatus>? polling;
  Completer<PhoneImportPreview>? reviewing;
  Completer<void>? installing;
  int starts = 0;
  int polls = 0;
  int stops = 0;
  int reviews = 0;
  int rejects = 0;
  PhoneImportPreview? installed;
  String? requestedKind;
  Object? error;

  @override
  Future<PhoneImportStatus> start() async {
    starts++;
    if (error != null) throw error!;
    return starting == null ? status : starting!.future;
  }

  @override
  Future<PhoneImportStatus> poll() async {
    polls++;
    return polling == null ? status : polling!.future;
  }

  @override
  Future<PhoneImportPreview> preview(
    String submissionId, {
    String kind = 'auto',
  }) async {
    expect(submissionId, 'submission');
    reviews++;
    requestedKind = kind;
    return reviewing == null ? _preview : reviewing!.future;
  }

  @override
  Future<void> install(PhoneImportPreview preview) async {
    installed = preview;
    await installing?.future;
  }

  @override
  Future<void> reject(String submissionId) async {
    rejects++;
    status = _waiting;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

Future<void> _mount(
  WidgetTester tester,
  _Client client, {
  VoidCallback? onImported,
  Size size = const Size(320, 640),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: PhonePluginImportPanel(
            client: client,
            kind: 'lx',
            onImported: onImported ?? () {},
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final button = find.byKey(ValueKey(key));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump();
}

void main() {
  testWidgets(
    'QR and manual address keep tokens out of visible text at narrow and landscape sizes',
    (tester) async {
      final client = _Client();
      await _mount(tester, client);
      expect(find.byType(QrImageView), findsOneWidget);
      expect(find.textContaining('SECRET'), findsNothing);
      expect(find.text('http://192.168.1.2:4000'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone-import-address')),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(568, 320);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      expect(client.stops, 1);
    },
  );

  testWidgets(
    'two explicit confirmations install the exact preview and selected kind',
    (tester) async {
      final client = _Client();
      var imported = 0;
      await _mount(tester, client, onImported: () => imported++);
      client.status = _pending;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(client.reviews, 0);
      expect(client.installed, isNull);
      expect(find.textContaining('plugins.example'), findsOneWidget);
      await _tap(tester, 'phone-import-review');
      expect(client.reviews, 1);
      expect(client.requestedKind, 'lx');
      expect(client.installed, isNull);
      expect(find.textContaining('Test plugin'), findsOneWidget);
      await _tap(tester, 'phone-import-install');
      expect(identical(client.installed, _preview), isTrue);
      expect(imported, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reject keeps receiver running and download requires confirmation again',
    (tester) async {
      final client = _Client()..status = _pending;
      await _mount(tester, client);
      await _tap(tester, 'phone-import-review');
      await tester.ensureVisible(find.text('取消'));
      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(client.rejects, 1);
      expect(client.stops, 0);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  ]) {
    testWidgets(
      '$state stops immediately and resumed requires explicit restart',
      (tester) async {
        final client = _Client();
        await _mount(tester, client);
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
        expect(client.stops, 1);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump(const Duration(seconds: 2));
        expect(client.starts, 1);
        expect(client.polls, 0);
        await _tap(tester, 'phone-import-start');
        expect(client.starts, 2);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('late start is cleaned up after dismissal', (tester) async {
    final client = _Client()..starting = Completer<PhoneImportStatus>();
    await _mount(tester, client);
    await tester.pumpWidget(const SizedBox());
    expect(client.stops, 1);
    client.starting!.complete(_waiting);
    await tester.pump();
    expect(client.stops, 2);
    await tester.pump(const Duration(seconds: 2));
    expect(client.polls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('polling never overlaps and stops after expiry until retry', (
    tester,
  ) async {
    final client = _Client()..polling = Completer<PhoneImportStatus>();
    await _mount(tester, client);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    expect(client.polls, 1);
    expect(client.stops, 0);
    client.polling!.complete(
      const PhoneImportStatus(
        sessionId: 'session',
        state: 'expired',
        addresses: [],
        expiresInSeconds: 0,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(client.polls, 1);
    expect(client.stops, 1);
    client.polling = null;
    await _tap(tester, 'phone-import-start');
    expect(client.starts, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('review waits for in-flight polling before downloading', (
    tester,
  ) async {
    final client = _Client()..status = _pending;
    await _mount(tester, client);
    client.polling = Completer<PhoneImportStatus>();
    await tester.pump(const Duration(seconds: 1));
    expect(client.polls, 1);
    await _tap(tester, 'phone-import-review');
    expect(client.reviews, 0);
    client.polling!.complete(_pending);
    await tester.pump();
    expect(client.reviews, 1);
    expect(find.byKey(const ValueKey('phone-import-install')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('installation waits for polling and suspends further polls', (
    tester,
  ) async {
    final client = _Client()..status = _pending;
    var imported = 0;
    await _mount(tester, client, onImported: () => imported++);
    await _tap(tester, 'phone-import-review');
    client.polling = Completer<PhoneImportStatus>();
    client.installing = Completer<void>();
    await tester.pump(const Duration(seconds: 1));
    await _tap(tester, 'phone-import-install');
    expect(client.installed, isNull);
    client.polling!.complete(_pending);
    await tester.pump();
    expect(identical(client.installed, _preview), isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(client.polls, 1);
    client.installing!.complete();
    await tester.pump();
    expect(imported, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('background cancels a pending preview before installation', (
    tester,
  ) async {
    final client = _Client()
      ..status = _pending
      ..reviewing = Completer<PhoneImportPreview>();
    await _mount(tester, client);
    await _tap(tester, 'phone-import-review');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(client.stops, 1);
    client.reviewing!.complete(_preview);
    await tester.pump();
    expect(find.byKey(const ValueKey('phone-import-install')), findsNothing);
    expect(client.installed, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('expiry clears a downloaded preview and closes the receiver', (
    tester,
  ) async {
    final client = _Client()..status = _pending;
    await _mount(tester, client);
    await _tap(tester, 'phone-import-review');
    client.status = const PhoneImportStatus(
      sessionId: 'session',
      state: 'expired',
      addresses: [],
      expiresInSeconds: 0,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(client.stops, 1);
    expect(find.byKey(const ValueKey('phone-import-install')), findsNothing);
    expect(find.byKey(const ValueKey('phone-import-start')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'keyboard activation confirms download and installation separately',
    (tester) async {
      final client = _Client()..status = _pending;
      await _mount(tester, client);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(client.reviews, 1);
      expect(client.installed, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(identical(client.installed, _preview), isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'native errors show useful copy and retry is keyboard reachable',
    (tester) async {
      final client = _Client()
        ..error = StateError('http://secret.example/?token=SECRET');
      await _mount(tester, client);
      expect(find.textContaining('SECRET'), findsNothing);
      expect(find.textContaining('检查局域网'), findsOneWidget);
      client.error = null;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(client.starts, 2);
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
