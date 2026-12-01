import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

Future<void> _until(Future<bool> Function() condition) async {
  final deadline = Stopwatch()..start();
  while (!await condition()) {
    if (deadline.elapsed > const Duration(seconds: 5)) {
      fail('Native fixture did not reach the expected request barrier');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });

  test('shared reads cache successes; refresh fences an older read', () async {
    const provider = 'fixture.unified-read';
    await bridge.importPlugin(
      'unified-read.js',
      v2Fixture(
        id: provider,
        capabilities: ['search', 'auth.status'],
        prelude: 'let searches=0,version=1,pending=[];',
        handlers: r'''
          search:async({query})=>{
            searches++;const selected=version;
            if(query==='held')await new Promise(r=>pending.push(r));
            if(query==='failure')throw Error('transient failure');
            return {items:[{id:1,title:String(selected)}],nextCursor:null};
          },
          auth:{status:({action}={})=>{
            if(action==='upgrade')version++;
            if(action==='latest')pending.pop()?.();
            if(action==='release')pending.splice(0).forEach(r=>r());
            return {searches,version,pending:pending.length};
          }}
        ''',
      ),
    );
    addTearDown(() => bridge.removePlugin(provider));
    Future<Map> command([String? action]) async =>
        await bridge.callProviderCapability(provider, 'auth.status', {
          'action': ?action,
        }) as Map;

    final first = await bridge.search(provider, 'ordinary', null);
    expect(first.$1.single.title, '1');
    await command('upgrade');
    expect(
      (await bridge.search(provider, 'ordinary', null)).$1.single.title,
      '1',
    );
    expect((await command())['searches'], 1);
    expect(
      (await bridge.search(
        provider,
        'ordinary',
        null,
        cachePolicy: CachePolicy.refresh,
      )).$1.single.title,
      '2',
    );
    expect((await command())['searches'], 2);

    final old = bridge.search(provider, 'held', null);
    final rejected = expectLater(old, throwsA(isA<RustBridgeException>()));
    await _until(() async => (await command())['pending'] == 1);
    await command('upgrade');
    final refresh = bridge.search(
      provider,
      'held',
      null,
      cachePolicy: CachePolicy.refresh,
    );
    await _until(() async => (await command())['pending'] == 2);
    await command('latest');
    expect((await refresh).$1.single.title, '3');
    await command('release');
    await rejected;
    expect((await bridge.search(provider, 'held', null)).$1.single.title, '3');
    expect((await command())['searches'], 4);

    for (var retry = 0; retry < 2; retry++) {
      await expectLater(
        bridge.search(provider, 'failure', null),
        throwsA(isA<RustBridgeException>()),
      );
    }
    expect((await command())['searches'], 6);
    await expectLater(
      bridge.callEntry(provider, '__remoteRead', [
        {
          'entry': 'auth.status',
          'args': [{}],
          'cachePolicy': 'refresh',
        },
      ]),
      throwsA(isA<RustBridgeException>()),
    );
  });

  test(
    'quality refresh updates old SQ snapshots across resolver choices',
    () async {
      const provider = 'cc.baka.qq';
      await bridge.importPlugin(
        'quality-owner.js',
        v2Fixture(
          id: provider,
          capabilities: [
            'entities.get',
            'media.prepare',
            'media.resolve',
            'auth.status',
          ],
          metadata: {
            'sourceId': 'qq.v1',
            'supportedQualities': ['master', 'flac'],
          },
          prelude: 'let upgraded=false,details=0;',
          handlers: r'''
          entities:{get:({entity})=>{
            details++;
            return {qualities:{flac:{size:1024},...(upgraded?{master:{size:2048}}:{})}};
          }},
          media:{prepare:({entity})=>({id:entity.id}),
            resolve:({quality})=>({url:'https://example.test/'+quality})},
          auth:{status:({upgrade}={})=>{if(upgrade)upgraded=true;return {details}}}
        ''',
        ),
      );
      String resolver(String id, List<String> qualities) =>
          '''// @baka-provider 2
module.exports={manifest:${jsonEncode({
            'apiVersion': 2,
            'kind': 'resolver',
            'id': id,
            'name': 'Quality resolver',
            'author': 'Tests',
            'version': '1.0.0',
            'sources': ['qq.v1'],
            'capabilities': ['media.resolve'],
            'supportedQualities': qualities,
          })},handlers:{media:{resolve:({quality,entity})=>{
          if(!entity.qualities?.[quality])throw Error("missing refreshed quality");
          return {url:"https://example.test/"+quality};
        }}}};''';
      await bridge.importPlugin('sq.js', resolver('fixture.sq', ['flac']));
      await bridge.importPlugin(
        'master.js',
        resolver('fixture.master', ['master', 'flac']),
      );
      addTearDown(() async {
        await bridge.bindResolver(provider, null);
        await bridge.removePlugins([provider, 'fixture.sq', 'fixture.master']);
      });
      final old = Track(
        providerId: provider,
        id: 42,
        title: 'Saved SQ song',
        raw: {
          'qualities': {
            'flac': {'hash': 'keep'},
          },
        },
      );
      await bridge.bindResolver(provider, 'fixture.sq');
      expect((await bridge.qualityChoicesFor(old)).$2.map((q) => q.value), [
        'flac',
      ]);
      await bridge.bindResolver(provider, 'fixture.master');
      // Registry activation creates a new host; apply the simulated upstream
      // change to that host, rather than to the one just retired by binding.
      await bridge.callProviderCapability(provider, 'auth.status', {
        'upgrade': true,
      });
      final playback = await bridge.qualityChoicesFor(old);
      expect(playback.$2.map((q) => q.value), ['master', 'flac']);
      expect((playback.$1.raw['qualities'] as Map)['flac']['hash'], 'keep');
      final download = await bridge.qualityChoicesFor(old);
      expect(download.$2.map((q) => q.value), playback.$2.map((q) => q.value));
      final resolved = await bridge.getMediaSource(
        playback.$1,
        quality: 'master',
      );
      expect(resolved.url, endsWith('/master'));
      final before = (await bridge.callProviderCapability(
        provider,
        'auth.status',
        {},
      ) as Map)['details'];
      await bridge.qualityChoicesFor(old, cachePolicy: CachePolicy.refresh);
      expect(
        (await bridge.callProviderCapability(provider, 'auth.status', {})
            as Map)['details'],
        before + 1,
      );
      // Saved user records remain valid seeds and are never mutated in place.
      expect((old.raw['qualities'] as Map).keys, ['flac']);
      final stringId = Track(
        providerId: provider,
        id: '42',
        title: 'String ID',
      );
      expect((await bridge.getMusicInfo(stringId)).id, '42');
      expect((await bridge.getMusicInfo(old)).id, 42);
    },
  );
}
