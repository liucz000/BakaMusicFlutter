import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/l10n/app_locale.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/widgets/track_identity_menu.dart';
import 'package:baka_music/widgets/music_track_tile.dart';
import 'package:baka_music/widgets/quality_abbreviation.dart';
import 'package:flutter_test/flutter_test.dart';

class _QualityLibrary extends Fake implements LocalLibraryService {
  _QualityLibrary(this.quality);
  final String quality;

  @override
  Future<Map<String, dynamic>> trackDetails(String assetId) async => {
    'asset': {'trackId': 'local'},
    'metadata': {'quality': quality, 'fileName': 'song.flac'},
  };
}

void main() {
  for (final quality in ['LQ', 'MQ', 'HQ', 'SQ', 'HR']) {
    test('local $quality is shared by player and song rows', () {
      final track = Track(
        providerId: Track.localProviderId,
        id: 'local',
        title: 'Local song',
        raw: {'localQuality': quality},
      );
      expect(localQualityAbbreviation(quality), quality);
      expect(trackQualityBadge(track), quality);
    });
  }

  for (final quality in [null, '', 'standard', 'unknown', 'flac', 'hq', 320]) {
    test('unknown local quality $quality does not fabricate a badge', () {
      expect(localQualityAbbreviation(quality), isNull);
      expect(
        trackQualityBadge(
          Track(
            providerId: Track.localProviderId,
            id: 'unknown',
            title: 'Unknown',
            raw: {
              'localQuality': quality,
              'qualities': {'320k': true, 'flac': true},
            },
          ),
        ),
        isNull,
      );
    });
  }

  test('local file details recognize every native quality tier', () async {
    final track = Track(
      providerId: Track.localProviderId,
      id: 'local',
      title: 'Local song',
      raw: {'assetId': 'local-asset'},
    );
    final expected = {
      'LQ': 'LQ',
      'MQ': 'MQ',
      'HQ': tr('高品质'),
      'SQ': tr('无损'),
      'HR': tr('高解析无损'),
    };
    for (final entry in expected.entries) {
      final menu = await TrackIdentityMenu.load(
        track,
        localLibrary: _QualityLibrary(entry.key),
      );
      expect(menu.fileQualityDetails!.label, entry.value);
    }
  });

  test('online abbreviations retain their original mapping and fallback', () {
    const expected = {
      '96k': 'LQ',
      '128k': 'LQ',
      '192k': 'MQ',
      '320k': 'HQ',
      'flac': 'SQ',
      'flac24bit': 'HR',
      'hires': 'HR',
      'vinyl': 'VN',
      'dolby': 'DB',
      'dts': 'DX',
      'atmos': 'AT',
      'atmos_plus': 'AP',
      'atmos_pro': 'PR',
      'master': 'MS',
      'unknown': 'HQ',
    };
    for (final entry in expected.entries) {
      expect(qualityAbbreviation(entry.key), entry.value);
      expect(qualityAbbreviation(entry.key.toUpperCase()), entry.value);
    }
  });
}
