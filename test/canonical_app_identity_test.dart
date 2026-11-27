import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/services/collection_sort_preferences.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/provider_selection_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'track snapshots reserve identity and preserve nested provider data',
    () {
      final nested = {
        'platform': 'opaque platform',
        'providerId': 'opaque owner',
        'kind': 'opaque kind',
        'id': {'not': 'an entity'},
      };
      final track = Track.fromJson({
        'providerId': 'test.provider',
        'kind': 'music',
        'id': 42.0,
        'title': 'A song',
        'providerData': nested,
      }, providerId: 'test.provider');
      expect(track.id, isA<int>());
      expect(track.raw.keys, unorderedEquals(['title', 'providerData']));
      expect(track.toPluginJson(), {
        'title': 'A song',
        'artist': '',
        'providerData': nested,
        'providerId': 'test.provider',
        'kind': 'music',
        'id': 42,
      });
      expect(Track.fromSnapshot(track.toPluginJson()).id, 42);
      expect(
        Track.fromSnapshot({...track.toPluginJson(), 'id': '42'}).id,
        '42',
      );
      expect(
        () => Track.fromJson({
          ...track.toPluginJson(),
          'providerId': 'other.provider',
        }, providerId: 'test.provider'),
        throwsFormatException,
      );
      expect(
        () => Track.fromSnapshot({
          ...track.toPluginJson(),
          'platform': 'test.provider',
        }),
        throwsFormatException,
      );
      expect(
        () => Track(providerId: 'test.provider', id: true, title: 'Invalid'),
        throwsFormatException,
      );
      expect(
        Track.fromSnapshot({
          'providerId': Track.localProviderId,
          'kind': 'music',
          'id': 'local',
          'assetId': 'original',
        }).isLocal,
        isTrue,
      );
    },
  );

  test(
    'versioned selections migrate root ownership and retain old input',
    () async {
      final opaque = {'pluginId': 'nested', 'providerId': 'nested provider'};
      final legacy = jsonEncode({
        'kind': 'album',
        'pluginId': 'test.provider',
        'extra': opaque,
      });
      SharedPreferences.setMockInitialValues({
        'home.platform.v1': 'test.provider',
        'musicInput.importPlugin': 'test.provider',
        'search.selection.v1': legacy,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(
        await readProviderPreference(
          prefs,
          homeProviderPreferenceKey,
          'home.platform.v1',
        ),
        'test.provider',
      );
      expect(
        await readProviderPreference(
          prefs,
          importProviderPreferenceKey,
          'musicInput.importPlugin',
        ),
        'test.provider',
      );
      expect(await readSearchProviderPreference(prefs, lyrics: false), {
        'kind': 'album',
        'providerId': 'test.provider',
        'extra': opaque,
      });
      expect(prefs.getString('search.selection.v1'), legacy);
      await prefs.setString(
        searchProviderPreferenceKey,
        jsonEncode({'kind': 'music', 'providerId': 'other.provider'}),
      );
      expect(
        (await readSearchProviderPreference(
          prefs,
          lyrics: false,
        ))['providerId'],
        'other.provider',
      );
    },
  );

  test('collection keys and migrated members retain typed IDs and old input', () async {
    String key(Object id) => collectionSortKey(
      local: false,
      ownerId: 'test.provider',
      kind: SearchKind.sheet,
      id: id,
    );
    expect(key(42), isNot(key('42')));
    expect(key(42.0), key(42));
    final legacyKey =
        'collection.sort.v1.${jsonEncode(['remote', 'test.provider', 'sheet', '42'])}';
    final oldOrder = [
      jsonEncode(['test.provider', 1]),
      jsonEncode(['test.provider', '1']),
      'malformed recovery input',
    ];
    SharedPreferences.setMockInitialValues({
      legacyKey: 'custom',
      '$legacyKey.custom': oldOrder,
    });
    final prefs = await SharedPreferences.getInstance();
    await migrateCollectionSortPreference(
      prefs,
      local: false,
      ownerId: 'test.provider',
      kind: SearchKind.sheet,
      id: 42,
    );
    expect(prefs.getString(key(42)), 'custom');
    expect(prefs.getStringList('${key(42)}.custom'), [
      jsonEncode(['test.provider', 'music', 1]),
      jsonEncode(['test.provider', 'music', '1']),
    ]);
    expect(prefs.getStringList('$legacyKey.custom'), oldOrder);
    await prefs.setString(key(42), 'default');
    await migrateCollectionSortPreference(
      prefs,
      local: false,
      ownerId: 'test.provider',
      kind: SearchKind.sheet,
      id: 42,
    );
    expect(prefs.getString(key(42)), 'default');
  });

  test('backup order honors explicit v2 default over retained legacy custom', () async {
    final key = collectionSortKey(
      local: true,
      ownerId: 'baka',
      kind: SearchKind.sheet,
      id: 'list',
    );
    final oldKey =
        'collection.sort.v1.${jsonEncode(['local', 'baka', 'sheet', 'list'])}';
    SharedPreferences.setMockInitialValues({key: 'default', oldKey: 'custom'});
    final prefs = await SharedPreferences.getInstance();
    final tracks = [Track(providerId: 'test.provider', id: 1, title: 'One')];
    expect(
      backupCustomOrder(prefs, tracks, ownerId: 'baka', id: 'list'),
      same(tracks),
    );
  });

  test(
    'malformed current preferences never reactivate legacy selections',
    () async {
      SharedPreferences.setMockInitialValues({
        homeProviderPreferenceKey: false,
        'home.platform.v1': 'old.provider',
        searchProviderPreferenceKey: false,
        'search.selection.v1': jsonEncode({'pluginId': 'old.provider'}),
      });
      final prefs = await SharedPreferences.getInstance();
      expect(
        await readProviderPreference(
          prefs,
          homeProviderPreferenceKey,
          'home.platform.v1',
        ),
        isNull,
      );
      expect(await readSearchProviderPreference(prefs, lyrics: false), isEmpty);
      expect(prefs.get(homeProviderPreferenceKey), false);
      expect(prefs.get(searchProviderPreferenceKey), false);
      expect(prefs.getString('home.platform.v1'), 'old.provider');
    },
  );
  test('application collection owners cannot route as provider references', () {
    const local = MusicEntity.local(
      ownerId: 'baka',
      kind: SearchKind.sheet,
      raw: {'id': 'favorites'},
    );
    expect(local.isLocal, isTrue);
    expect(local.toPluginJson, throwsStateError);
    expect(
      const MusicEntity(
        providerId: 'test.provider',
        kind: SearchKind.album,
        raw: {'id': 7},
      ).toPluginJson(),
      {'providerId': 'test.provider', 'kind': 'album', 'id': 7},
    );
  });
  test(
    'current search selections reject legacy aliases without rewriting them',
    () async {
      final original = jsonEncode({
        'kind': 'music',
        'providerId': 'test.one',
        'pluginId': 'test.two',
      });
      SharedPreferences.setMockInitialValues({
        searchProviderPreferenceKey: original,
      });
      final prefs = await SharedPreferences.getInstance();
      await expectLater(
        readSearchProviderPreference(prefs, lyrics: false),
        throwsFormatException,
      );
      expect(prefs.getString(searchProviderPreferenceKey), original);
    },
  );
}
