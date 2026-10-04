// 备份 v3 兼容性测试：标量类型保留、v2/v1 兼容、限额。

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/data/backup/backup_v3.dart';

void main() {
  group('createBackupPayload / parseBackupPayload round trip', () {
    test('preserves id scalar types (fix: v3 存在的原因)', () {
      final sheets = [
        {
          'id': 'sheet-1',
          'platform': 'baka',
          'title': '我的歌单',
          'musicList': [
            {'id': 33894312, 'platform': 'wy', 'title': '网易云曲'}, // number
            {
              'id': '003OUlho2HcRHC',
              'platform': 'qq',
              'title': 'QQ曲',
            }, // string
          ],
        },
      ];
      final payload = createBackupPayload(sheets);
      final parsed = parseBackupPayload(payload);
      expect(parsed.musicSheets.single['musicList'][0]['id'], 33894312);
      expect(parsed.musicSheets.single['musicList'][0]['id'], isA<int>());
      expect(parsed.musicSheets.single['musicList'][1]['id'], '003OUlho2HcRHC');
      expect(parsed.musicSheets.single['musicList'][1]['id'], isA<String>());
    });

    test('exported plugin records survive payload round trip', () {
      final parsed = parseBackupPayload(
        createBackupPayload(
          [],
          plugins: [
            BackupPlugin(srcUrl: 'https://fixture/plugin.js', version: '1.2.3'),
          ],
        ),
      );
      expect(parsed.plugins.single.srcUrl, 'https://fixture/plugin.js');
      expect(parsed.plugins.single.version, '1.2.3');
    });
    test('envelope shape matches v3', () {
      final payload = createBackupPayload(const [], createdAt: 12345);
      final json = jsonDecode(payload) as Map<String, dynamic>;
      expect(json['schema'], 'bakamusic.music-sheet-backup');
      expect(json['version'], 4);
      expect(json['createdAt'], 12345);
      expect(json['data']['musicSheets'], isEmpty);
      expect(json['data']['plugins'], isEmpty);
    });

    test('extra fields on tracks survive round trip', () {
      final sheets = [
        {
          'id': 's',
          'platform': 'baka',
          'title': 't',
          'musicList': [
            {
              'id': 'x1',
              'platform': 'kg',
              'title': 'song',
              'albumId': 'album-9', // 插件私有字段
            },
          ],
        },
      ];
      final parsed = parseBackupPayload(createBackupPayload(sheets));
      expect(
        parsed.musicSheets.single['musicList'].single['albumId'],
        'album-9',
      );
    });
  });

  group('legacy compatibility', () {
    test('v2: stringified numeric ids restore to numbers', () {
      final v2 = {
        'schema': 'bakamusic.music-sheet-backup',
        'version': 2,
        'data': {
          'musicSheets': [
            {
              'id': 's1',
              'platform': 'baka',
              'title': 't',
              'musicList': [
                {'id': '33894312', 'platform': 'wy', 'title': 'x'},
              ],
            },
          ],
        },
      };
      final parsed = parseBackupPayload(v2);
      expect(parsed.musicSheets.single['musicList'].single['id'], 33894312);
      expect(parsed.musicSheets.single['musicList'].single['id'], isA<int>());
    });

    test('v2: non-numeric-string ids stay strings', () {
      final v2 = {
        'schema': 'bakamusic.music-sheet-backup',
        'version': 2,
        'data': {
          'musicSheets': [
            {
              'id': 's1',
              'platform': 'baka',
              'title': 't',
              'musicList': [
                {'id': '003OUlho2HcRHC', 'platform': 'qq', 'title': 'x'},
              ],
            },
          ],
        },
      };
      final parsed = parseBackupPayload(v2);
      expect(
        parsed.musicSheets.single['musicList'].single['id'],
        '003OUlho2HcRHC',
      );
    });

    test('MusicFree v1: root-level sheets with 本地 platform fallback', () {
      final v1 = {
        'musicSheets': [
          {
            'id': 'local-1',
            'title': '默认歌单',
            'musicList': [
              {'id': 7, 'platform': 'wy', 'title': 'x'},
            ],
          },
        ],
      };
      final parsed = parseBackupPayload(v1);
      expect(parsed.musicSheets.single['platform'], '本地');
      expect(parsed.musicSheets.single['musicList'].single['id'], 7);
    });
  });

  group('validation limits', () {
    test('rejects unsupported schema/version', () {
      expect(
        () => parseBackupPayload({
          'schema': 'other',
          'version': 3,
          'data': {'musicSheets': []},
        }),
        throwsBackupFormat,
      );
      expect(
        () => parseBackupPayload({
          'schema': backupSchema,
          'version': 99,
          'data': {'musicSheets': []},
        }),
        throwsBackupFormat,
      );
    });

    test('drops plugins with non-http srcUrl', () {
      final payload = {
        'schema': backupSchema,
        'version': 3,
        'data': {
          'musicSheets': [],
          'plugins': [
            {'srcUrl': 'ftp://evil/x.js', 'version': '1.0'},
            {'srcUrl': 'https://good/a.js', 'version': '2.0'},
          ],
        },
      };
      final parsed = parseBackupPayload(payload);
      expect(parsed.plugins.length, 1);
      expect(parsed.plugins.single.srcUrl, 'https://good/a.js');
    });

    test('bad track entries are dropped, sheet survives', () {
      final payload = {
        'schema': backupSchema,
        'version': 3,
        'data': {
          'musicSheets': [
            {
              'id': 's',
              'platform': 'baka',
              'title': 't',
              'musicList': [
                {'platform': 'wy', 'title': 'no-id'}, // 缺 id → 丢弃
                {'id': 1, 'platform': 'wy', 'title': 'ok'},
              ],
            },
          ],
        },
      };
      final parsed = parseBackupPayload(payload);
      final list = parsed.musicSheets.single['musicList'] as List;
      expect(list.length, 1);
      expect(list.single['id'], 1);
    });
  });

  group('createBackupFileName', () {
    test('uses BakaMusic branding with a filesystem-safe UTC timestamp', () {
      final name = createBackupFileName(
        DateTime.parse('2026-09-13T00:51:17.123+08:00').millisecondsSinceEpoch,
      );
      expect(name, 'BakaMusicBackup-2026-09-12T16-51-17Z.json');
      expect(name, isNot(contains(':')));
    });
  });
}

Matcher get throwsBackupFormat => throwsA(isA<BackupFormatException>());
