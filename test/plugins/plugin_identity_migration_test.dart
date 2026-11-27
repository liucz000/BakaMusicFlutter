import 'dart:convert';

import 'package:baka_music/plugins/plugin_contract.dart';
import 'package:baka_music/plugins/plugin_identity_migration.dart';
import 'package:flutter_test/flutter_test.dart';

PluginManifest _provider(String id, String source) => PluginManifest.fromJson({
  'apiVersion': 2,
  'kind': 'provider',
  'id': id,
  'sourceId': source,
  'name': 'Renamed',
  'author': 'Original author',
  'version': '2.0.0',
  'capabilities': ['search'],
});

void main() {
  test(
    'one-time mapping uses stored metadata and rejects shared old names',
    () {
      final provider = _provider('cc.baka.qq', 'qq.v1');
      final a = <String, Object?>{
        'platform': 'old-install-A',
        'metadata': jsonEncode({'platform': 'QQ音乐'}),
      };
      expect(PluginIdentityMigration.mapping([a], [provider]), {
        'old-install-A': provider.id,
        'QQ音乐': provider.id,
      });
      expect(
        PluginIdentityMigration.mapping(
          [
            a,
            {...a, 'platform': 'old-install-B'},
          ],
          [provider],
        ),
        {'old-install-A': provider.id, 'old-install-B': provider.id},
      );
      expect(
        PluginIdentityMigration.mapping(
          [
            {'platform': 'untrusted-name-only', 'name': 'QQ音乐'},
          ],
          [provider],
        ),
        isEmpty,
      );
      expect(
        PluginIdentityMigration.mapping(
          [a],
          [_provider('org.other.qq', 'qq.v1')],
        ),
        isEmpty,
      );
      expect(
        PluginIdentityMigration.mapping(
          [a],
          [_provider('cc.baka.qq', 'incompatible.v2')],
        ),
        isEmpty,
      );
      expect(
        PluginIdentityMigration.mapping(
          [
            {
              'platform': 'internal-install',
              'metadata': {
                'platform': 'QQ音乐',
                'manifest': {'id': 'org.lyramesh.qq.l2'},
              },
            },
          ],
          [provider, _provider('lyra.mesh.qq', 'qq.v1')],
        ),
        isEmpty,
      );
    },
  );

  test(
    'automatic conversion never takes another installed package namespace',
    () {
      final public = _provider('cc.baka.qq', 'qq.v1');
      final internal = _provider('lyra.mesh.qq', 'qq.v1');
      expect(
        PluginIdentityMigration.mapping(
          [
            {
              'platform': public.id,
              'metadata': {
                'manifest': {'id': internal.id},
              },
            },
          ],
          [public, internal],
        ),
        isEmpty,
      );
    },
  );

  test(
    'declared stable IDs migrate without depending on display or locator',
    () {
      final provider = _provider('org.example.catalog', 'protocol.v1');
      expect(
        PluginIdentityMigration.mapping(
          [
            {
              'platform': 'old-install',
              'metadata': {
                'manifest': {'id': provider.id},
                'platform': 'Former display name',
                'srcUrl': 'https://old.invalid/plugin.js',
              },
            },
          ],
          [provider],
        ),
        {'old-install': provider.id, 'Former display name': provider.id},
      );
    },
  );

  test(
    'rewrite preserves typed IDs, titles, opaque data and unknown owners',
    () {
      final sourceKey = jsonEncode(['old-owner', 'link']);
      final data = {
        'tracks': [
          {
            'platform': 'old-owner',
            'id': 42,
            'title': 'old-owner',
            'metadata': {
              'platform': 'old-owner',
              'providerId': 'old-owner',
              'raw': {'providerId': 'old-owner'},
              'tracks': [
                {'platform': 'old-owner', 'id': 1},
              ],
              'source': {'providerId': 'old-owner', 'id': 2},
            },
          },
          {'platform': 'old-owner', 'id': '42', 'url': 'old-owner'},
          {'platform': 'unknown', 'id': 42},
        ],
        'importSources': [
          {'pluginHash': 'old-owner', 'platform': 'old-owner', 'input': 'link'},
          {'pluginHash': 'unknown', 'platform': 'unknown', 'input': 'other'},
        ],
        'source_keys': jsonEncode([sourceKey]),
      };
      final rewritten = PluginIdentityMigration.rewrite(data, {
        'old-owner': 'org.example.catalog',
      }) as Map;
      final tracks = rewritten['tracks'] as List;
      expect(tracks[0], {
        'platform': 'org.example.catalog',
        'id': 42,
        'title': 'old-owner',
        'metadata': {
          'platform': 'old-owner',
          'providerId': 'old-owner',
          'raw': {'providerId': 'old-owner'},
          'tracks': [
            {'platform': 'old-owner', 'id': 1},
          ],
          'source': {'providerId': 'old-owner', 'id': 2},
        },
      });
      expect(tracks[1], {
        'platform': 'org.example.catalog',
        'id': '42',
        'url': 'old-owner',
      });
      expect(tracks[2], {'platform': 'unknown', 'id': 42});
      expect((rewritten['importSources'] as List)[0], {
        'providerId': 'org.example.catalog',
        'input': 'link',
      });
      expect((rewritten['importSources'] as List)[1], {
        'providerId': 'unknown',
        'input': 'other',
      });
      expect(
        rewritten['source_keys'],
        jsonEncode([
          jsonEncode(['org.example.catalog', 'link']),
        ]),
      );
      expect(
        PluginIdentityMigration.rewrite(rewritten, {
          'old-owner': 'org.example.catalog',
        }),
        rewritten,
      );
      expect((data['tracks'] as List)[0]['platform'], 'old-owner');
    },
  );
}
