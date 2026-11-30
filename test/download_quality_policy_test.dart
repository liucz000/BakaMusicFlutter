import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/rust/download_quality.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/rust/bridge.dart';

void main() {
  final track = Track(providerId: 'test', id: 1, title: '测试歌曲');
  test('policy labels and default preserve explicit quality', () {
    expect(DownloadQualityPolicy.values.map((p) => p.label), [
      '优先下载较低音质',
      '优先下载较高音质',
      '标记下载失败',
    ]);
    expect(const DownloadSettings().qualityPolicy, DownloadQualityPolicy.skip);
    expect(
      const DownloadSettings()
          .copyWith(qualityPolicy: DownloadQualityPolicy.higher)
          .copyWith(fileNameTemplate: '{title}')
          .qualityPolicy,
      DownloadQualityPolicy.higher,
    );
  });
  for (final policy in [
    DownloadQualityPolicy.lower,
    DownloadQualityPolicy.higher,
  ]) {
    test(
      '${policy.name} uses native order and records actual quality',
      () async {
        final tried = <String>[];
        final target = policy == DownloadQualityPolicy.lower
            ? '128k'
            : 'flac24bit';
        final result = await resolveDownloadMedia(
          track: track,
          preferred: '320k',
          policy: policy,
          checkCancelled: () {},
          resolve: (_, quality) async {
            tried.add(quality);
            if (quality != target) {
              throw RustBridgeException('plugin_failure:quality_unavailable');
            }
            return MediaSource(url: 'https://example.test/audio');
          },
        );
        expect(
          tried,
          policy == DownloadQualityPolicy.lower
              ? ['320k', '192k', '128k']
              : ['320k', 'flac', 'flac24bit'],
        );
        expect(result.quality, target);
      },
    );
  }
  test('mark failed attempts only selected quality', () async {
    final tried = <String>[];
    await expectLater(
      resolveDownloadMedia(
        track: track,
        preferred: 'flac',
        policy: DownloadQualityPolicy.skip,
        checkCancelled: () {},
        resolve: (_, quality) async {
          tried.add(quality);
          throw RustBridgeException('plugin_failure:quality_unavailable');
        },
      ),
      throwsStateError,
    );
    expect(tried, ['flac']);
  });
  test('cancellation stops subsequent quality attempts', () async {
    var cancelled = false;
    var calls = 0;
    await expectLater(
      resolveDownloadMedia(
        track: track,
        preferred: 'flac',
        policy: DownloadQualityPolicy.lower,
        checkCancelled: () {
          if (cancelled) throw StateError('cancelled');
        },
        resolve: (_, quality) async {
          calls++;
          cancelled = true;
          throw RustBridgeException('plugin_failure:quality_unavailable');
        },
      ),
      throwsStateError,
    );
    expect(calls, 1);
  });
  test('preferred direction exhausted tries the opposite direction', () {
    expect(
      NativeDownloadQuality.order(
        '320k',
        DownloadQualityPolicy.lower,
      ).sublist(0, 5),
      ['320k', '192k', '128k', '96k', 'flac'],
    );
    expect(
      NativeDownloadQuality.order('custom', DownloadQualityPolicy.higher),
      ['custom'],
    );
  });
  for (final code in [
    'authentication_required',
    'permission_denied',
    'temporary_unavailable',
    'rate_limited',
    'track_unavailable',
    'signature_expired',
  ]) {
    test('$code never advances the quality fallback cursor', () async {
      final error = RustBridgeException('plugin_failure:$code');
      final tried = <String>[];
      await expectLater(
        resolveDownloadMedia(
          track: track,
          preferred: '320k',
          policy: DownloadQualityPolicy.lower,
          checkCancelled: () {},
          resolve: (_, quality) async {
            tried.add(quality);
            throw error;
          },
        ),
        throwsA(same(error)),
      );
      expect(tried, ['320k']);
    });
  }
  test('untyped resolver errors never trigger a quality retry storm', () async {
    var calls = 0;
    await expectLater(
      resolveDownloadMedia(
        track: track,
        preferred: 'flac',
        policy: DownloadQualityPolicy.lower,
        checkCancelled: () {},
        resolve: (_, quality) async {
          calls++;
          throw StateError('quality_unavailable');
        },
      ),
      throwsStateError,
    );
    expect(calls, 1);
  });
}
