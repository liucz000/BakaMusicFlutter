import 'dart:async';
import 'dart:convert';

import 'package:baka_music/data/backup/backup_v3.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> song(Object id, [String owner = 'org.example.music']) => {
  'providerId': owner,
  'kind': 'music',
  'id': id,
};
Map<String, dynamic> sheet(List<Map<String, dynamic>> tracks) => {
  'ownerId': 'baka',
  'id': 'list',
  'title': 'List',
  'musicList': tracks,
};
Map<String, dynamic> legacy(int version, List<Object> tracks) => {
  'schema': backupSchema,
  'version': version,
  'data': {
    'musicSheets': [
      {'platform': 'baka', 'id': 'list', 'title': 'List', 'musicList': tracks},
    ],
  },
};

void main() {
  group('canonical V5 backup', () {
    test(
      'async worker output matches synchronous codec and stays responsive',
      () async {
        final input = [
          sheet([
            for (var index = 0; index < 2500; index++)
              {
                ...song(index.isEven ? index : '$index'),
                'title': 'Song $index',
                'opaque': List.filled(20, 'metadata-$index'),
              },
          ]),
        ];
        final expected = createBackupPayload(input, createdAt: 123);
        var ticks = 0;
        final timer = Timer.periodic(
          const Duration(milliseconds: 1),
          (_) => ticks++,
        );
        try {
          final actual = await createBackupPayloadAsync(input, createdAt: 123);
          expect(actual, expected);
          expect((await parseBackupPayloadAsync(actual)).musicSheets, input);
          expect(ticks, greaterThan(0));
        } finally {
          timer.cancel();
        }
      },
    );
    test('writes one typed identity without storage aliases', () {
      final input = [
        sheet([song(7), song('7'), song('003OUlho2HcRHC')]),
      ];
      final payload = createBackupPayload(input, createdAt: 12345);
      final envelope = jsonDecode(payload) as Map;
      expect(envelope['schema'], backupSchema);
      expect(envelope['version'], 5);
      expect(envelope['createdAt'], 12345);
      final parsed = parseBackupPayload(payload);
      expect(parsed.musicSheets, input);
      expect(parsed.musicSheets.single.containsKey('platform'), false);
      expect(parsed.musicSheets.single['musicList'][0]['id'], isA<int>());
      expect(parsed.musicSheets.single['musicList'][1]['id'], isA<String>());
      expect(envelope['data']['plugins'], isEmpty);
    });
    test('retains complete opaque metadata with similar key names', () {
      final metadata = {
        'platform': 'business-label',
        'providerId': 'business-owner',
        'id': null,
        'nested': [
          {'source': 'opaque'},
        ],
      };
      final input = [
        sheet([
          {...song(7), 'albumId': 9, 'custom': metadata, 'raw': metadata},
        ]),
      ];
      expect(parseBackupPayload(createBackupPayload(input)).musicSheets, input);
    });
    test('preserves internal local identity and source asset separately', () {
      final input = [
        sheet([
          {...song('track-id', '__local_library__'), 'assetId': 'asset-id'},
        ]),
      ];
      expect(parseBackupPayload(createBackupPayload(input)).musicSheets, input);
    });
    test('normalizes safe integral numbers while preserving string IDs', () {
      final tracks =
          parseBackupPayload(
                createBackupPayload([
                  sheet([song(7.0), song(-0.0), song('7')]),
                ]),
              ).musicSheets.single['musicList']
              as List;
      expect(tracks.map((track) => track['id']), [7, 0, '7']);
      expect(tracks[0]['id'], isA<int>());
    });
    test(
      'rejects aliases, invalid IDs and wrong kinds without dropping records',
      () {
        for (final record in [
          {...song(7), 'platform': 'org.example.music'},
          {...song(7)}..remove('kind'),
          {...song(7), 'kind': 'album'},
          song(1.5),
          song(''),
          song(9007199254740992),
        ]) {
          expect(
            () => createBackupPayload([
              sheet([record]),
            ]),
            throwsBackupFormat,
          );
        }
        expect(
          () => createBackupPayload([
            {...sheet([]), 'platform': 'baka'},
          ]),
          throwsBackupFormat,
        );
      },
    );
    test('preserves plugin URL and recorded version', () {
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
  });

  group('explicit legacy readers', () {
    test('worker retains legacy projections and format error types', () async {
      for (final version in [1, 2, 3, 4]) {
        final source = version == 1
            ? {'musicSheets': legacy(2, [])['data']['musicSheets']}
            : legacy(version, [
                {
                  'platform': 'wy',
                  'id': '7',
                  'opaque': {'id': null},
                },
              ]);
        final expected = parseBackupPayload(source);
        final actual = await parseBackupPayloadAsync(source);
        expect(actual.musicSheets, expected.musicSheets);
      }
      for (final source in <Object>[
        '{broken',
        {'version': 99},
      ]) {
        String? expected;
        try {
          parseBackupPayload(source);
        } on BackupFormatException catch (error) {
          expected = error.message;
        }
        expect(expected, isNotNull);
        await expectLater(
          parseBackupPayloadAsync(source),
          throwsA(
            isA<BackupFormatException>().having(
              (error) => error.message,
              'message',
              expected,
            ),
          ),
        );
      }
      await expectLater(
        createBackupPayloadAsync([
          sheet([song(1.5)]),
        ]),
        throwsBackupFormat,
      );
    });
    for (final version in [2, 3, 4]) {
      test('V$version converts aliases and retains opaque payload', () {
        final parsed = parseBackupPayload(
          legacy(version, [
            {'platform': 'org.example.music', 'id': 7, 'title': 'Legacy'},
            {
              'platform': 'org.example.music',
              'providerId': 'org.example.music',
              'id': '7',
              'context': {'platform': 'opaque'},
            },
          ]),
        );
        final value = parsed.musicSheets.single;
        expect(value['ownerId'], 'baka');
        expect(value.containsKey('platform'), false);
        final tracks = value['musicList'] as List;
        expect(tracks[0]['providerId'], 'org.example.music');
        expect(tracks[0]['kind'], 'music');
        expect(tracks[0].containsKey('platform'), false);
        expect(tracks[1]['id'], version == 2 ? 7 : '7');
        expect(tracks[1]['context'], {'platform': 'opaque'});
        expect(
          parseBackupPayload(createBackupPayload(parsed.musicSheets))
              .musicSheets,
          parsed.musicSheets,
        );
      });
    }
    test('V2 preserves opaque numeric-looking strings', () {
      final parsed = parseBackupPayload(
        legacy(2, [
          {'platform': 'qq', 'id': '003OUlho2HcRHC'},
          {'platform': 'qq', 'id': '007'},
        ]),
      );
      expect(
        (parsed.musicSheets.single['musicList'] as List).map(
          (track) => track['id'],
        ),
        ['003OUlho2HcRHC', '007'],
      );
    });
    test('V1 root-level sheets default to local collection ownership', () {
      final parsed = parseBackupPayload({
        'musicSheets': [
          {
            'id': 'local-list',
            'musicList': [
              {'platform': 'wy', 'id': 7},
            ],
          },
        ],
      });
      expect(parsed.musicSheets.single['ownerId'], '本地');
      expect(parsed.musicSheets.single['musicList'].single, song(7, 'wy'));
    });
    test(
      'V4 accepts provider-only records and rejects conflicting aliases',
      () {
        expect(
          parseBackupPayload(legacy(4, [song(7)]))
              .musicSheets
              .single['musicList'],
          [song(7)],
        );
        expect(
          () => parseBackupPayload(
            legacy(4, [
              {
                'platform': 'org.example.a',
                'providerId': 'org.example.b',
                'id': 7,
              },
            ]),
          ),
          throwsBackupFormat,
        );
      },
    );
    test('V4 mixed legacy and duplicate identity records all survive', () {
      final parsed = parseBackupPayload(
        legacy(4, [
          for (var i = 0; i < 75; i++)
            {
              'platform': 'org.example.music',
              'id': i,
              if (i < 39) 'providerId': 'org.example.music',
            },
        ]),
      );
      final current =
          jsonDecode(createBackupPayload(parsed.musicSheets)) as Map;
      final tracks = current['data']['musicSheets'][0]['musicList'] as List;
      expect(tracks, hasLength(75));
      expect(
        tracks.every(
          (track) =>
              track['kind'] == 'music' &&
              track['providerId'] == 'org.example.music' &&
              !track.containsKey('platform'),
        ),
        true,
      );
    });
    test(
      'V4 normalizes import ownership without changing source provenance',
      () {
        final input = legacy(4, [
          {'platform': 'org.example.music', 'id': '7'},
        ]);
        final value = (input['data'] as Map)['musicSheets'][0] as Map;
        value['importOwnership'] = [
          {
            'platform': 'org.example.music',
            'id': '7',
            'manual': false,
            'sourceKeys': ['source-key'],
          },
        ];
        value['importSources'] = [
          {'providerId': 'org.example.music', 'input': 'source'},
        ];
        final parsed = parseBackupPayload(input).musicSheets.single;
        expect(parsed['importOwnership'].single, {
          ...song('7'),
          'manual': false,
          'sourceKeys': ['source-key'],
        });
        expect(parsed['importSources'], value['importSources']);
      },
    );
    test(
      'legacy malformed tracks are ignored without losing the collection',
      () {
        final parsed = parseBackupPayload(
          legacy(3, [
            {'platform': 'wy', 'title': 'Missing ID'},
            {'platform': 'wy', 'id': 1},
          ]),
        );
        expect(parsed.musicSheets.single['musicList'], [song(1, 'wy')]);
      },
    );
  });

  group('bounds and format', () {
    test('rejects unsupported schemas and versions', () {
      for (final input in [
        {
          'schema': 'other',
          'version': 5,
          'data': {'musicSheets': []},
        },
        {
          'schema': backupSchema,
          'version': 99,
          'data': {'musicSheets': []},
        },
      ]) {
        expect(() => parseBackupPayload(input), throwsBackupFormat);
      }
    });
    test('rejects excessive collection and track counts', () {
      expect(
        () => createBackupPayload(
          List.generate(maxBackupSheets + 1, (_) => sheet([])),
        ),
        throwsBackupFormat,
      );
      expect(
        () => createBackupPayload([
          sheet(List.generate(maxBackupTracks + 1, (i) => song(i))),
        ]),
        throwsBackupFormat,
      );
    });
    test('only restores HTTP plugin locations', () {
      final parsed = parseBackupPayload({
        ...legacy(4, []),
        'data': {
          'musicSheets': [],
          'plugins': [
            {'srcUrl': 'ftp://evil/x.js', 'version': '1.0'},
            {'srcUrl': 'https://good/a.js', 'version': '2.0'},
          ],
        },
      });
      expect(parsed.plugins.single.srcUrl, 'https://good/a.js');
    });
    test('uses a filesystem-safe UTC filename', () {
      expect(
        createBackupFileName(
          DateTime.parse('2026-09-13T00:51:17.123+08:00')
              .millisecondsSinceEpoch,
        ),
        'BakaMusicBackup-2026-09-12T16-51-17Z.json',
      );
    });
  });
}

Matcher get throwsBackupFormat => throwsA(isA<BackupFormatException>());
