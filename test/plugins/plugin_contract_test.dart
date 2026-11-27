import 'dart:convert';
import 'dart:io';

import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> provider({
  String id = 'org.test.provider',
  String source = 'test',
}) => {
  'apiVersion': 2,
  'kind': 'provider',
  'id': id,
  'sourceId': source,
  'name': 'Display name',
  'author': 'Original author',
  'version': '1.2.3',
  'capabilities': ['search', 'media.prepare'],
};

Map<String, Object?> resolver({
  String id = 'org.test.resolver',
  String source = 'test',
}) => {
  'apiVersion': 2,
  'kind': 'resolver',
  'id': id,
  'sources': [source],
  'name': 'Resolver',
  'author': 'Resolver author',
  'version': '1.2.3',
  'capabilities': ['media.resolve'],
};

PluginPackage package(Map<String, Object?> json, {bool enabled = true}) =>
    PluginPackage(manifest: PluginManifest.fromJson(json), enabled: enabled);

Map<String, Object?> roundTrip(Map<String, Object?> json) =>
    (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>();

void main() {
  test('shared cross-language manifest vectors validate through JSON', () {
    final vectors = jsonDecode(
      File('docs/design/plugin-v2/authoring/contract-vectors.json')
          .readAsStringSync(),
    ) as Map;
    for (final json in vectors['validManifests'] as List) {
      final manifest = PluginManifest.fromJson(
        (json as Map).cast<String, Object?>(),
      );
      expect(
        PluginManifest.fromJson(roundTrip(manifest.toJson())).toJson(),
        json,
      );
    }
    for (final vector in vectors['invalidManifests'] as List) {
      expect(
        () => PluginManifest.fromJson(
          (vector['manifest'] as Map).cast<String, Object?>(),
        ),
        throwsFormatException,
        reason: vector['name'] as String,
      );
    }
  });

  test('complete metadata is recursively detached and immutable', () {
    final hints = <Object?>['original'];
    final variable = <String, Object?>{'key': 'token', 'hint': hints};
    final input = provider()..['userVariables'] = [variable];
    final manifest = PluginManifest.fromJson(input);
    hints[0] = 'changed';
    variable['key'] = 'changed';
    input['id'] = 'org.changed.provider';
    final output = manifest.toJson();
    expect(manifest.id, 'org.test.provider');
    expect(output['userVariables'], [
      {
        'key': 'token',
        'hint': ['original'],
      },
    ]);
    expect(() => output['id'] = 'org.changed.provider', throwsUnsupportedError);
    final variables = output['userVariables'] as List;
    expect(() => variables.add(null), throwsUnsupportedError);
    expect(
      () => (variables.single as Map)['key'] = 'changed',
      throwsUnsupportedError,
    );
    expect(
      () => ((variables.single as Map)['hint'] as List).clear(),
      throwsUnsupportedError,
    );
    expect(PluginManifest.fromJson(roundTrip(output)).toJson(), output);
  });

  test(
    'shared entity vectors preserve normalized number and string identity',
    () {
      final vectors = jsonDecode(
        File('docs/design/plugin-v2/authoring/contract-vectors.json')
            .readAsStringSync(),
      ) as Map;
      for (final json in vectors['validEntityRefs'] as List) {
        final entity = EntityRef.fromJson(
          (json as Map).cast<String, Object?>(),
        );
        expect(EntityRef.fromJson(roundTrip(entity.toJson())), entity);
        expect(entity.toJson(), json);
        if (json['id'] is num) expect(entity.id, isA<int>());
      }
      for (final vector in vectors['invalidEntityRefs'] as List) {
        expect(
          () => EntityRef.fromJson(
            (vector['entityRef'] as Map).cast<String, Object?>(),
          ),
          throwsFormatException,
          reason: vector['name'] as String,
        );
      }
    },
  );

  test('equivalent JSON API numbers normalize to integer version', () {
    final manifest = PluginManifest.fromJson(provider()..['apiVersion'] = 2.0);
    expect(manifest.toJson()['apiVersion'], isA<int>());
    expect(
      PluginManifest.fromJson(roundTrip(manifest.toJson())).toJson(),
      manifest.toJson(),
    );
  });

  test('cyclic metadata is rejected and acyclic shared subtrees are valid', () {
    final cyclicMap = <String, Object?>{};
    cyclicMap['self'] = cyclicMap;
    final cyclicList = <Object?>[];
    cyclicList.add(cyclicList);
    final mixedMap = <String, Object?>{};
    final mixedList = <Object?>[mixedMap];
    mixedMap['list'] = mixedList;
    for (final metadata in [cyclicMap, cyclicList, mixedMap]) {
      expect(
        () => PluginManifest.fromJson(provider()..['metadata'] = metadata),
        throwsFormatException,
      );
    }

    final sharedList = <Object?>['original'];
    final sharedMap = <String, Object?>{'items': sharedList};
    final input = provider()
      ..['first'] = sharedMap
      ..['second'] = sharedMap
      ..['third'] = sharedList;
    final manifest = PluginManifest.fromJson(input);
    sharedList[0] = 'changed';
    sharedMap['extra'] = true;
    expect(manifest.toJson()['first'], {
      'items': ['original'],
    });
    expect(manifest.toJson()['second'], manifest.toJson()['first']);
    expect(manifest.toJson()['third'], ['original']);
    expect(
      PluginManifest.fromJson(roundTrip(manifest.toJson())).toJson(),
      manifest.toJson(),
    );
  });

  test('semantic versions enforce prerelease numeric rules', () {
    for (final version in [
      '0.0.0',
      '1.2.3-alpha.1+001',
      '1.2.3-0',
      '1.2.3-a-01',
    ]) {
      expect(
        PluginManifest.fromJson(provider()..['version'] = version).version,
        version,
      );
    }
    for (final version in [
      '01.2.3',
      '1.2',
      '1.2.3-01',
      '1.2.3-alpha.00',
      'v1.2.3',
      '1.2.3\n',
    ]) {
      expect(
        () => PluginManifest.fromJson(provider()..['version'] = version),
        throwsFormatException,
      );
    }
  });

  test('manifest rejects aliases, invalid capabilities and kind confusion', () {
    final invalid = <Map<String, Object?>>[
      for (final alias in ['platform', 'providerId', 'legacyPlatforms'])
        provider()..[alias] = null,
      provider()..remove('author'),
      provider()..remove('kind'),
      provider()..['capabilities'] = [],
      provider()..['capabilities'] = ['search', 'search'],
      provider()..['capabilities'] = ['unknown'],
      provider()..['sources'] = ['test'],
      resolver()..['sourceId'] = 'test',
      resolver()..['sources'] = ['test', 'test'],
      resolver()..['capabilities'] = ['media.resolve', 'search'],
      resolver()..['capabilities'] = ['media.video'],
      provider()..['sourceId'] = 'Test',
      provider()..['sourceId'] = 'test--id',
      provider()..['id'] = 'Display name',
      provider()..['id'] = 'org.test.provider\n',
      provider()..['author'] = '   ',
      provider()..['name'] = List.filled(129, 'x').join(),
    ];
    for (final json in invalid) {
      expect(
        () => PluginManifest.fromJson(roundTrip(json)),
        throwsFormatException,
        reason: '$json',
      );
    }
  });

  test(
    'explicit binding checks exact identity, source, kind and availability',
    () {
      final binding = ResolverBinding.fromJson({
        'providerId': 'org.test.provider',
        'resolverId': 'org.test.resolver',
      });
      binding.validate([package(provider()), package(resolver())]);
      expect(ResolverBinding.fromJson(roundTrip(binding.toJson())), binding);
      final invalidRegistries = <List<PluginPackage>>[
        [package(provider())],
        [package(provider(), enabled: false), package(resolver())],
        [package(provider()), package(resolver(), enabled: false)],
        [package(provider(id: 'org.other.provider')), package(resolver())],
        [package(provider()), package(resolver(source: 'other'))],
        [package(resolver(id: 'org.test.provider')), package(resolver())],
        [package(provider()), package(provider(id: 'org.test.resolver'))],
        [
          package(provider()..['capabilities'] = ['search']),
          package(resolver()),
        ],
        [package(provider()), package(provider()), package(resolver())],
        [
          package(provider()),
          package(resolver()),
          package(provider(id: 'org.unrelated.provider')),
          package(provider(id: 'org.unrelated.provider')),
        ],
      ];
      for (final registry in invalidRegistries) {
        expect(() => binding.validate(registry), throwsFormatException);
      }
      expect(
        () =>
            ResolverBinding.fromJson({...binding.toJson(), 'platform': 'test'}),
        throwsFormatException,
      );
      expect(
        () => ResolverBinding.fromJson({
          'providerId': 'Display name',
          'resolverId': 'org.test.resolver',
        }),
        throwsFormatException,
      );
    },
  );

  test(
    'entity ownership preserves typed raw IDs and exact package identity',
    () {
      EntityRef ref(
        Object? id, {
        String providerId = 'org.test.provider',
        String kind = 'music',
      }) => EntityRef.fromJson(
        roundTrip({'providerId': providerId, 'kind': kind, 'id': id}),
      );
      final original = ref(123);
      expect(ref('123'), isNot(original));
      expect(ref(123, providerId: 'org.other.provider'), isNot(original));
      expect(ref(123, kind: 'album'), isNot(original));
      expect(EntityRef.fromJson(roundTrip(original.toJson())), original);
      expect({original, ref(123), ref('123')}, hasLength(2));
      for (final id in [
        '',
        null,
        true,
        1.5,
        9007199254740992,
        -9007199254740992,
        [],
        {},
      ]) {
        expect(() => ref(id), throwsFormatException);
      }
      for (final id in [
        0,
        -1,
        9007199254740991,
        -9007199254740991,
        ' ',
        'opaque',
      ]) {
        expect(ref(id).id, id);
      }
      for (final id in [1.0, 7.0, -0.0, -7.0, 9007199254740991.0]) {
        final normalized = ref(id);
        expect(normalized.id, isA<int>());
        expect(normalized, ref(id.toInt()));
        expect(EntityRef.fromJson(roundTrip(normalized.toJson())), normalized);
      }
      for (final id in [double.nan, double.infinity, double.negativeInfinity]) {
        expect(
          () => EntityRef.fromJson({
            'providerId': 'org.test.provider',
            'kind': 'music',
            'id': id,
          }),
          throwsFormatException,
        );
      }
      for (final kind in [
        'music',
        'album',
        'artist',
        'sheet',
        'lyric',
        'chart',
      ]) {
        expect(ref('id', kind: kind).kind, kind);
      }
      expect(() => ref('id', kind: 'video'), throwsFormatException);
      expect(
        () => EntityRef.fromJson({...original.toJson(), 'title': 'changed'}),
        throwsFormatException,
      );
    },
  );

  test(
    'display and locator changes do not change entity or binding ownership',
    () {
      final original = PluginManifest.fromJson(provider());
      final changed = PluginManifest.fromJson(
        provider()
          ..['name'] = 'Renamed'
          ..['homepage'] = 'https://new.example/source.js',
      );
      EntityRef ref(PluginManifest manifest) => EntityRef.fromJson({
        'providerId': manifest.id,
        'kind': 'music',
        'id': '123',
      });
      expect(ref(original), ref(changed));
      expect(
        ref(PluginManifest.fromJson(provider(id: 'org.other.provider'))),
        isNot(ref(original)),
      );
    },
  );
}
