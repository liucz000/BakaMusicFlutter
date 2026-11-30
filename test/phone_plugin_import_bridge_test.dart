import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/plugins/phone_plugin_import.dart';
import 'package:baka_music/plugins/plugin_contract.dart'
    show pluginSourceByteLimit;
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/v2_fixture.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _HeldPreferencesStore extends InMemorySharedPreferencesStore {
  _HeldPreferencesStore(super.data) : super.withData();
  Completer<void>? entered;
  Completer<void>? release;

  @override
  Future<bool> setValue(String type, String key, Object value) async {
    if (key == 'flutter.plugins.registry.v2' && entered != null) {
      final waiting = release!;
      entered!.complete();
      entered = null;
      await waiting.future;
    }
    return super.setValue(type, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'phone handoff previews immutable content and cancels revoked work',
    () async {
      SharedPreferences.setMockInitialValues({});
      final previousStore = SharedPreferencesStorePlatform.instance;
      final preferenceStore = _HeldPreferencesStore(
        await previousStore.getAll(),
      );
      SharedPreferencesStorePlatform.instance = preferenceStore;
      addTearDown(
        () => SharedPreferencesStorePlatform.instance = previousStore,
      );
      final bridge = await RustBridge.ensureCore();
      final policy = WorkspaceService.native(bridge);
      await policy.restore();
      final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
      final client = bridge.createPhonePluginImportClient();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final responses = <String, String>{};
      final paths = <String>[];
      final held = <HttpResponse>[];
      Completer<void>? stalled;
      server.listen((request) async {
        paths.add(request.uri.path);
        try {
          if (request.uri.path == '/stall.js') {
            request.response.write('module.exports={');
            await request.response.flush();
            held.add(request.response);
            stalled!.complete();
            return;
          }
          request.response.write(responses[request.uri.path] ?? 'invalid');
          await request.response.close();
        } catch (_) {
          // A cancelled native reader may close before the fixture response.
        }
      });
      final root = 'http://127.0.0.1:${server.port}';
      String script(String id, String name) => v2Fixture(
        id: id,
        name: name,
        capabilities: ['search'],
        handlers: 'search:()=>({items:[],nextCursor:null})',
      );
      Future<PhoneImportStatus> submit(String path) async {
        final status = await client.start();
        expect(status.state, 'waiting');
        expect(status.addresses, isNotEmpty);
        final address = Uri.parse(status.addresses.first.url);
        // The widget binding's default client returns a synthetic 400. This
        // integration fixture must exercise the real native LAN receiver.
        final http = HttpOverrides.runWithHttpOverrides(
          HttpClient.new,
          _RealHttpOverrides(),
        )..findProxy = (_) => 'DIRECT';
        try {
          final request = await http.postUrl(
            address.replace(path: '/submit', fragment: ''),
          );
          request.headers.contentType = ContentType.json;
          request.headers.set(
            'Origin',
            '${address.scheme}://${address.authority}',
          );
          request.headers.set('X-Baka-Token', address.fragment);
          final body = jsonEncode({
            'url': '$root$path?credential=fixture-secret',
          });
          request.contentLength = utf8.encode(body).length;
          request.write(body);
          final response = await request.close();
          await response.drain<void>();
          expect(response.statusCode, HttpStatus.ok);
        } finally {
          http.close(force: true);
        }
        final pending = await client.poll();
        expect(pending.state, 'pending');
        expect(pending.sourceHost, '127.0.0.1');
        return pending;
      }

      addTearDown(() async {
        await client.stop();
        if (policy.snapshot!.activeMode != WorkspaceMode.online) {
          await policy.switchMode(WorkspaceMode.online);
        }
        await bridge.removePlugins(
          bridge.installedPlugins.map((row) => row['id']!).toList(),
        );
        await policy.restoreLocalOnly();
        binding.dispose();
        policy.dispose();
        await server.close(force: true);
        for (final response in held) {
          try {
            await response.close();
          } catch (_) {}
        }
      });

      await expectLater(client.start(), throwsStateError);
      await policy.unlock(confirmed: true);
      await policy.switchMode(WorkspaceMode.online);
      final prefs = await SharedPreferences.getInstance();
      responses['/one.js'] = script('test.phone.one', 'Previewed version');
      var pending = await submit('/one.js');
      final before = prefs.getString('plugins.registry.v2');
      expect(
        paths,
        isEmpty,
        reason: 'Phone submission must not download automatically',
      );
      final preview = await client.preview(pending.submissionId!);
      expect(preview.items.single.name, 'Previewed version');
      expect(bridge.installedPlugins, isEmpty);
      expect(prefs.getString('plugins.registry.v2'), before);
      responses['/one.js'] = script(
        'test.phone.one',
        'Unconfirmed replacement',
      );
      await client.install(preview);
      expect(bridge.pluginCatalog.single.displayName, 'Previewed version');
      expect(paths, [
        '/one.js',
      ], reason: 'Install must use the previewed bytes');
      await expectLater(client.poll(), throwsStateError);

      // A same-ID replacement preserves disabled state and private settings.
      await bridge.setPluginVariables('test.phone.one', {
        'token': 'keep-setting',
      });
      await bridge.setPluginEnabled('test.phone.one', false);
      pending = await submit('/one.js');
      final replacement = await client.preview(pending.submissionId!);
      await client.install(replacement);
      expect(bridge.pluginFor('test.phone.one'), isNull);
      expect(
        bridge.installedPluginInfo('test.phone.one')!.displayName,
        'Unconfirmed replacement',
      );
      expect(
        bridge.installedPlugins.single['variables'],
        contains('keep-setting'),
      );

      // Relative subscription children publish together; an invalid member
      // cannot leave the first child installed.
      responses['/subscription.json'] = jsonEncode({
        'plugins': ['two.js', 'bad.js'],
      });
      responses['/two.js'] = script('test.phone.two', 'Second');
      pending = await submit('/subscription.json');
      final saved = prefs.getString('plugins.registry.v2');
      await expectLater(
        client.preview(pending.submissionId!),
        throwsStateError,
      );
      expect(prefs.getString('plugins.registry.v2'), saved);
      expect(bridge.installedPlugins, hasLength(1));
      responses['/bad.js'] = script('test.phone.three', 'Third');
      final subscription = await client.preview(pending.submissionId!);
      expect(subscription.items.map((item) => item.name), ['Second', 'Third']);
      await client.install(subscription);
      expect(bridge.installedPlugins, hasLength(3));

      // A registry mutation invalidates an already displayed preview.
      pending = await submit('/two.js');
      final stale = await client.preview(pending.submissionId!);
      await bridge.setPluginVariables('test.phone.two', {
        'changed': 'after-preview',
      });
      await expectLater(client.install(stale), throwsStateError);
      await client.reject(pending.submissionId!);
      expect((await client.poll()).state, 'waiting');
      await expectLater(client.install(stale), throwsStateError);

      responses['/dynamic.js'] = script('test.phone.two', 'Second')
          .replaceFirst(
            '"name":"Second"',
            '"name":(env.changed ? "Changed after confirmation" : "Second")',
          );
      pending = await submit('/dynamic.js');
      final dynamicPreview = await client.preview(pending.submissionId!);
      expect(dynamicPreview.items.single.name, 'Second');
      final beforeMismatch = prefs.getString('plugins.registry.v2');
      await expectLater(client.install(dynamicPreview), throwsStateError);
      expect(prefs.getString('plugins.registry.v2'), beforeMismatch);
      expect(bridge.pluginFor('test.phone.two')!.displayName, 'Second');

      // Cancellation while the platform write is suspended compensates the
      // durable registry and restores the original native installation.
      pending = await submit('/two.js');
      final writingPreview = await client.preview(pending.submissionId!);
      final beforeCancelledWrite = prefs.getString('plugins.registry.v2');
      final writeEntered = Completer<void>();
      final writeRelease = Completer<void>();
      preferenceStore.entered = writeEntered;
      preferenceStore.release = writeRelease;
      final writing = expectLater(
        client.install(writingPreview),
        throwsStateError,
      );
      try {
        await writeEntered.future.timeout(const Duration(seconds: 5));
        await client.stop();
      } finally {
        writeRelease.complete();
        await writing;
      }
      expect(prefs.getString('plugins.registry.v2'), beforeCancelledWrite);
      expect(bridge.pluginMutationInProgress, isFalse);

      // Dismissal aborts an actual stalled body promptly and never follows the
      // next subscription child; a fresh workspace permit cannot revive it.
      responses['/cancel.json'] = jsonEncode({
        'plugins': ['stall.js', 'never.js'],
      });
      for (final revoke in [false, true]) {
        pending = await submit('/cancel.json');
        stalled = Completer<void>();
        final completion = expectLater(
          client.preview(pending.submissionId!),
          throwsStateError,
        );
        await stalled.future.timeout(const Duration(seconds: 5));
        if (revoke) {
          await policy.switchMode(WorkspaceMode.local);
          await policy.switchMode(WorkspaceMode.online);
        } else {
          await client.stop();
        }
        await completion.timeout(const Duration(seconds: 3));
        expect(paths, isNot(contains('/never.js')));
        expect(bridge.installedPlugins, hasLength(3));
      }

      // Each source is admitted separately: a subscription may exceed the
      // source limit in aggregate without any member exceeding it.
      String paddedScript(String id, String name, int bytes) {
        final source = script(id, name);
        return '$source\n/*${'x' * (bytes - utf8.encode(source).length - 5)}*/';
      }

      responses['/large.json'] = jsonEncode({
        'plugins': ['large-two.js', 'large-three.js'],
      });
      responses['/large-two.js'] = paddedScript(
        'test.phone.two',
        'Large second',
        6 * 1024 * 1024,
      );
      responses['/large-three.js'] = paddedScript(
        'test.phone.three',
        'Large third',
        6 * 1024 * 1024,
      );
      pending = await submit('/large.json');
      final large = await client.preview(pending.submissionId!);
      expect(large.items.map((item) => item.name), [
        'Large second',
        'Large third',
      ]);
      await client.install(large);
      expect(bridge.installedPlugins, hasLength(3));
      expect(bridge.pluginFor('test.phone.two')!.displayName, 'Large second');
      expect(bridge.pluginFor('test.phone.three')!.displayName, 'Large third');

      // An oversized child still fails the preview atomically.
      responses['/large-three.js'] = paddedScript(
        'test.phone.three',
        'Oversized',
        pluginSourceByteLimit + 1,
      );
      final beforeOversized = prefs.getString('plugins.registry.v2');
      pending = await submit('/large.json');
      await expectLater(
        client.preview(pending.submissionId!),
        throwsStateError,
      );
      expect(prefs.getString('plugins.registry.v2'), beforeOversized);
      expect(bridge.pluginFor('test.phone.three')!.displayName, 'Large third');
      await client.stop();
      responses.remove('/large-two.js');
      responses.remove('/large-three.js');

      responses['/lx.js'] = '''/**
 * @name Phone LX
 * @author Phone fixture
 * @version 2026 beta
 */
lx.on(lx.EVENT_NAMES.request,()=> 'https://example.test/audio');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{type:'music',actions:['musicUrl'],qualitys:['128k']}}});
''';
      pending = await submit('/lx.js');
      final lx = await client.preview(pending.submissionId!);
      expect(lx.items.single.name, 'Phone LX');
      expect(lx.items.single.kind, 'resolver');
      expect(lx.items.single.format, 'lx');
      expect(lx.items.single.version, '2026 beta');
      await client.install(lx);
      expect(
        bridge.pluginCatalog.any((item) => item.displayName == 'Phone LX'),
        isTrue,
      );
    },
  );
}
