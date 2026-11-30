import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_service.dart';
import 'package:baka_music/download/download_integrity.dart';
import 'package:baka_music/download/ios_download_storage.dart';
import 'package:baka_music/download/workspace_download_session.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/rust/download_quality.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

Future<void> _waitForQueue(DownloadService service) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (service.tasksNotifier.value.any(
    (task) =>
        task.state == DownloadTaskState.queued ||
        task.state == DownloadTaskState.downloading,
  )) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'queue timed out: ${service.tasksNotifier.value.map((task) => '${task.track.id}:${task.state}:${task.error}')}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('real FFI batches apply saved fallback and retry requests independently of playback', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    SharedPreferences.setMockInitialValues({
      'download.writeMetadata': false,
      'download.writeCover': false,
      'download.writeLyrics': false,
      'download.writeLyricFile': false,
      'download.preferredQuality': 'hires',
    });
    final policy = await WorkspaceService.open();
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    final bridge = RustBridge.instance;
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    final root = await Directory.systemTemp.createTemp('baka-quality-');
    final support = await Directory('${root.path}/Library/Application Support')
        .create(recursive: true);
    final documents = await Directory('${root.path}/Documents').create();
    final storage = await IosDownloadStorage.load(
      supportDirectory: () async => support,
      documentsDirectory: () async => documents,
    );
    final attempts = <String, List<String>>{};
    final transfers = <String, List<String>>{};
    final partialRanges = <String?>[];
    final alternatePayload = [
      0x49,
      0x44,
      0x33,
      3,
      0,
      0,
      0,
      0,
      0,
      0,
      ...List.filled(1024, 0x5a),
    ];
    final payload = [
      0x49,
      0x44,
      0x33,
      3,
      0,
      0,
      0,
      0,
      0,
      0,
      ...List.filled(1024, 0),
    ];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final id = request.uri.queryParameters['id']!;
      final quality = request.uri.queryParameters['quality']!;
      if (request.uri.path == '/attempt') {
        attempts.putIfAbsent(id, () => []).add(quality);
        request.response.headers.contentType = ContentType.text;
        request.response.write('recorded');
      } else {
        transfers.putIfAbsent(id, () => []).add(quality);
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        if (id == 'partial-retry') {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          partialRanges.add(range);
          request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          if (quality == '128k') {
            final socket = await request.response.detachSocket(
              writeHeaders: false,
            );
            socket.add(
              ascii.encode(
                'HTTP/1.1 200 OK\r\n'
                'Content-Type: audio/mpeg\r\n'
                'Content-Length: ${payload.length}\r\n'
                'Connection: close\r\n\r\n',
              ),
            );
            socket.add(payload.take(64).toList());
            await socket.flush();
            await socket.close();
            return;
          }
          final start = range == null
              ? 0
              : int.parse(range.substring(6).split('-').first);
          if (start > 0) {
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${alternatePayload.length - 1}/${alternatePayload.length}',
            );
          }
          request.response.contentLength = alternatePayload.length - start;
          request.response.add(alternatePayload.sublist(start));
        } else {
          request.response.contentLength = payload.length;
          request.response.add(payload);
        }
      }
      await request.response.close();
    });
    final base = 'http://127.0.0.1:${server.port}';
    await bridge.importPlugin(
      'quality-fixture.js',
      v2Fixture(
        id: 'fixture.quality',
        capabilities: ['entities.get', 'media.resolve'],
        metadata: {
          'supportedQualities': QualityResolver.qualityChoices.keys.toList(),
        },
        handlers:
            '''entities: {get: async ({entity}) => ({...entity, id:'wrong', qualities:{flac:{fileSize:'20971520'},'128k':{size:'3.5 MB'}}})},
        media: {resolve: async ({entity: track, quality}, sdk) => {
          const query = '?id=' + encodeURIComponent(track.id) + '&quality=' + encodeURIComponent(quality);
          await sdk.http.request({url: '$base/attempt' + query, responseType:'text'});
          if (track.untypedFailure) throw Error('quality_unavailable');
          if (track.failureCode) {const error=Error('private upstream failure'); error.code=track.failureCode; throw error;}
          if (quality !== track.onlyQuality && !(track.id === 'partial-retry' && ['128k','flac'].includes(quality))) {
            const error=Error('selected quality unavailable');
            if (!track.metadataOnly) error.code='quality_unavailable';
            throw error;
          }
          return {url:'$base/audio' + query, quality};
        }}''',
      ),
    );
    final resolver = QualityResolver(bridge, preferredQuality: '96k');
    Future<DownloadService> open({bool managed = true}) async =>
        DownloadService.openForTesting(
          resolver,
          bridge,
          iosStorage: storage,
          startQueue: true,
          useIosBackgroundDownloads: false,
          workspace: managed
              ? await WorkspaceDownloadSession.open(
                  policy,
                  await policy.acquire(WorkspaceNetworkCapability.download),
                )
              : null,
        );
    var service = await open();
    addTearDown(() async {
      await service.suspendWorkspace();
      await service.closeForTesting();
      await bridge.removePlugin('fixture.quality');
      if (bridge.pluginCatalog.any(
        (plugin) => plugin.id == 'fixture.quality.narrow',
      )) {
        await bridge.removePlugin('fixture.quality.narrow');
      }
      await policy.restoreLocalOnly();
      binding.dispose();
      await server.close(force: true);
      await root.delete(recursive: true);
    });
    Track track(
      String id, {
      String? only,
      Map<String, dynamic> extra = const {},
    }) => Track(
      providerId: 'fixture.quality',
      id: id,
      title: id,
      raw: {'onlyQuality': only, ...extra},
    );
    DownloadTask task(String id) =>
        service.tasksNotifier.value.singleWhere((task) => task.track.id == id);

    final (detail, choices) = await bridge.qualityChoicesFor(
      track('metadata', only: 'flac'),
    );
    expect(detail.id, 'metadata');
    expect(choices.map((choice) => choice.value), ['flac', '128k']);
    expect(choices.first.sizeText, '20.00 MB');
    expect(choices.last.sizeText, '3.5 MB');

    for (final fallback in DownloadQualityPolicy.values) {
      await service.setQualityPolicy(fallback);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'download.whenQualityMissing',
        ),
        fallback.name,
      );
      final expectedQuality = fallback == DownloadQualityPolicy.higher
          ? 'flac24bit'
          : '128k';
      final result = await service.enqueueBatch([
        track('${fallback.name}-unavailable'),
        track(fallback.name, only: expectedQuality),
        track('${fallback.name}-next', only: '320k'),
      ], quality: '320k');
      expect(result, (queued: 3, skipped: 0, failed: 0));
      await _waitForQueue(service);
      expect(
        task('${fallback.name}-unavailable').state,
        DownloadTaskState.failed,
      );
      expect(
        attempts['${fallback.name}-unavailable'],
        NativeDownloadQuality.order('320k', fallback),
      );
      expect(task('${fallback.name}-next').state, DownloadTaskState.completed);
      expect(task('${fallback.name}-next').requestedQuality, '320k');
      expect(task('${fallback.name}-next').quality, '320k');
      expect(attempts['${fallback.name}-next'], ['320k']);
      expect(task(fallback.name).requestedQuality, '320k');
      expect(task(fallback.name).request['qualityPolicy'], fallback.name);
      if (fallback == DownloadQualityPolicy.skip) {
        expect(task(fallback.name).state, DownloadTaskState.failed);
        expect(attempts[fallback.name], ['320k']);
        expect(transfers[fallback.name], isNull);
      } else {
        expect(task(fallback.name).state, DownloadTaskState.completed);
        expect(task(fallback.name).quality, expectedQuality);
        expect(transfers[fallback.name], [expectedQuality]);
        expect(
          attempts[fallback.name],
          fallback == DownloadQualityPolicy.lower
              ? ['320k', '192k', '128k']
              : ['320k', 'flac', 'flac24bit'],
        );
        expect(await File(task(fallback.name).filePath).readAsBytes(), payload);
      }
    }

    // An old failed skip job must adopt this batch's saved policy after reopen.
    await service.setQualityPolicy(DownloadQualityPolicy.skip);
    final retryTrack = track('retry-policy', only: '128k');
    await service.enqueueBatch([retryTrack], quality: '320k');
    await _waitForQueue(service);
    final oldId = task('retry-policy').id;
    final oldGeneration = BigInt.parse(task('retry-policy').generation);
    expect(task('retry-policy').state, DownloadTaskState.failed);
    await service.suspendWorkspace();
    await service.closeForTesting();
    service = await open();
    await service.setQualityPolicy(DownloadQualityPolicy.lower);
    expect(await service.enqueueBatch([retryTrack], quality: '320k'), (
      queued: 1,
      skipped: 0,
      failed: 0,
    ));
    await _waitForQueue(service);
    expect(task('retry-policy').id, oldId);
    expect(
      BigInt.parse(task('retry-policy').generation),
      greaterThan(oldGeneration),
    );
    expect(task('retry-policy').request['qualityPolicy'], 'lower');
    expect(task('retry-policy').requestedQuality, '320k');
    expect(task('retry-policy').quality, '128k');
    expect(task('retry-policy').state, DownloadTaskState.completed);
    expect(attempts['retry-policy'], ['320k', '320k', '192k', '128k']);

    // Re-submitting a failed item also replaces its old explicit quality.
    await service.setQualityPolicy(DownloadQualityPolicy.skip);
    final qualityRetry = track('retry-quality', only: 'flac');
    await service.enqueueBatch([qualityRetry], quality: '128k');
    await _waitForQueue(service);
    final qualityId = task('retry-quality').id;
    expect(task('retry-quality').state, DownloadTaskState.failed);
    await service.enqueueBatch([qualityRetry], quality: 'flac');
    await _waitForQueue(service);
    expect(task('retry-quality').id, qualityId);
    expect(task('retry-quality').requestedQuality, 'flac');
    expect(task('retry-quality').quality, 'flac');
    expect(task('retry-quality').state, DownloadTaskState.completed);
    expect(attempts['retry-quality'], ['128k', 'flac']);

    // Manual retry refreshes policy while retaining the original request.
    final manualTrack = track('manual-retry', only: '128k');
    await service.enqueue(manualTrack, quality: '320k');
    await _waitForQueue(service);
    final manualId = task('manual-retry').id;
    await service.setQualityPolicy(DownloadQualityPolicy.lower);
    await service.retry(manualId);
    await _waitForQueue(service);
    expect(task('manual-retry').id, manualId);
    expect(task('manual-retry').requestedQuality, '320k');
    expect(task('manual-retry').request['qualityPolicy'], 'lower');
    expect(task('manual-retry').quality, '128k');
    expect(task('manual-retry').state, DownloadTaskState.completed);

    // Canonical per-track metadata proves absence without parsing plain errors.
    await service.enqueue(
      track(
        'metadata-only',
        only: '128k',
        extra: {
          'metadataOnly': true,
          'qualities': {'128k': {}},
        },
      ),
      quality: 'hires',
    );
    await _waitForQueue(service);
    expect(task('metadata-only').requestedQuality, 'hires');
    expect(task('metadata-only').quality, '128k');
    expect(task('metadata-only').state, DownloadTaskState.completed);
    expect(attempts['metadata-only'], ['128k']);

    // The real task-owned resolver must skip unsupported catalog qualities
    // before invoking a provider that reports only untyped quality errors.
    await bridge.importPlugin(
      'quality-narrow-fixture.js',
      v2Fixture(
        id: 'fixture.quality.narrow',
        capabilities: ['media.resolve'],
        metadata: {
          'supportedQualities': ['128k'],
        },
        handlers:
            '''media: {resolve: async ({entity: track, quality}, sdk) => {
          const query = '?id=' + encodeURIComponent(track.id) + '&quality=' + encodeURIComponent(quality);
          await sdk.http.request({url:'$base/attempt' + query, responseType:'text'});
          if (quality !== '128k') throw Error('unsupported selected quality');
          return {url:'$base/audio' + query, quality};
        }}''',
      ),
    );
    await service.enqueue(
      Track(
        providerId: 'fixture.quality.narrow',
        id: 'narrow-catalog',
        title: 'Narrow catalog',
      ),
      quality: 'hires',
    );
    await _waitForQueue(service);
    expect(task('narrow-catalog').state, DownloadTaskState.completed);
    expect(task('narrow-catalog').requestedQuality, 'hires');
    expect(task('narrow-catalog').quality, '128k');
    expect(attempts['narrow-catalog'], ['128k']);
    expect(transfers['narrow-catalog'], ['128k']);

    expect(await service.enqueue(track('default', only: 'hires')), isTrue);
    await service.enqueueBatch([
      track('temporary', only: 'flac'),
    ], quality: 'flac');
    await _waitForQueue(service);
    expect(task('default').state, DownloadTaskState.completed);
    expect(task('default').requestedQuality, 'hires');
    expect(task('default').quality, 'hires');
    expect(task('temporary').state, DownloadTaskState.completed);
    expect(task('temporary').requestedQuality, 'flac');
    expect(task('temporary').quality, 'flac');
    expect(service.settingsNotifier.value.preferredQuality, 'hires');
    expect(resolver.preferredQuality, '96k');

    // A restored unmanaged partial must never be appended after quality changes.
    await service.suspendWorkspace();
    await service.closeForTesting();
    service = await open(managed: false);
    await service.setQualityPolicy(DownloadQualityPolicy.skip);
    await service.enqueue(
      track('partial-retry', only: '128k'),
      quality: '128k',
    );
    await _waitForQueue(service);
    expect(task('partial-retry').state, DownloadTaskState.failed);
    expect(task('partial-retry').quality, '128k');
    final partialId = task('partial-retry').id;
    final partial = File(
      createDownloadPartPath(task('partial-retry').filePath, partialId),
    );
    expect(await partial.length(), 64);
    await service.closeForTesting();
    service = await open(managed: false);
    expect(task('partial-retry').url, isEmpty);
    await service.enqueue(
      track('partial-retry', only: 'flac'),
      quality: 'flac',
    );
    await _waitForQueue(service);
    expect(task('partial-retry').id, partialId);
    expect(task('partial-retry').requestedQuality, 'flac');
    expect(task('partial-retry').quality, 'flac');
    expect(task('partial-retry').state, DownloadTaskState.completed);
    expect(partialRanges, [null, null]);
    expect(
      await File(task('partial-retry').filePath).readAsBytes(),
      alternatePayload,
    );
    // Plain errors and authentication failures must never advance quality.
    await service.setQualityPolicy(DownloadQualityPolicy.lower);
    await service.enqueueBatch([
      track('untyped', extra: {'untypedFailure': true}),
      track('after-error', only: '320k'),
      track('auth', extra: {'failureCode': 'authentication_required'}),
    ], quality: '320k');
    await _waitForQueue(service);
    expect(task('untyped').state, DownloadTaskState.failed);
    expect(task('auth').state, DownloadTaskState.failed);
    expect(task('after-error').state, DownloadTaskState.completed);
    expect(attempts['untyped'], ['320k']);
    expect(attempts['auth'], ['320k']);
    expect(service.storageErrorNotifier.value, isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
