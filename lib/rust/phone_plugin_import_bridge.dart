part of 'bridge.dart';

/// Volatile, panel-owned transfer state. URLs and downloaded bodies never enter
/// the UI model, logs or preferences until the user explicitly installs them.
class _RustPhonePluginImportClient implements PhonePluginImportClient {
  _RustPhonePluginImportClient(this.bridge);
  final RustBridge bridge;
  Map<String, dynamic>? _permit;
  PhoneImportStatus? _status;
  PhoneImportPreview? _preview;
  List<Map<String, String>> _records = [];
  Map<String, Object?> _manifests = {};
  String? _pendingUrl;
  int _epoch = 0;
  int _previewRevision = -1;
  bool _busy = false;
  bool _stopped = true;

  void _check(int epoch) {
    if (_stopped || epoch != _epoch) {
      throw StateError('phone_import_session_closed');
    }
    bridge._requirePluginPermit(_permit);
  }

  Future<Map> _command(
    String op, {
    String? sessionId,
    String? submissionId,
  }) async {
    return await bridge.callEntry('', '__pluginPhoneImport', [
      {
        'op': op,
        'sessionId': ?sessionId ?? _status?.sessionId,
        'submissionId': ?submissionId,
        if (op != 'stop') 'workspacePermit': ?_permit,
      },
    ]) as Map;
  }

  PhoneImportStatus _adopt(Map value) {
    final pending = value['pending'] as Map?;
    _pendingUrl = pending?['url'] as String?;
    return _status = PhoneImportStatus(
      sessionId: value['sessionId'] as String,
      state: value['state'] as String,
      addresses: List.unmodifiable([
        for (final address in value['addresses'] as List? ?? const [])
          PhoneImportAddress(
            name: (address as Map)['name'] as String,
            url: address['url'] as String,
          ),
      ]),
      expiresInSeconds: (value['expiresInSeconds'] as num? ?? 0).toInt(),
      submissionId: pending?['submissionId'] as String?,
      sourceHost: pending?['host'] as String?,
    );
  }

  void _clearPreview() {
    _preview = null;
    _records = [];
    _manifests = {};
    _previewRevision = -1;
  }

  @override
  Future<PhoneImportStatus> start() async {
    await stop();
    final epoch = ++_epoch;
    _stopped = false;
    try {
      _permit = await bridge._capturePluginPermit();
      _check(epoch);
      final result = await _command('start');
      if (_stopped || epoch != _epoch) {
        await _command('stop', sessionId: result['sessionId'] as String);
        throw StateError('phone_import_session_closed');
      }
      _check(epoch);
      return _adopt(result);
    } catch (_) {
      if (epoch == _epoch) await stop();
      throw StateError('phone_import_start_failed');
    }
  }

  @override
  Future<PhoneImportStatus> poll() async {
    final epoch = _epoch;
    _check(epoch);
    if (_status == null) throw StateError('phone_import_not_started');
    final value = await _command('status');
    _check(epoch);
    final status = _adopt(value);
    if (!const {'waiting', 'pending'}.contains(status.state)) {
      _pendingUrl = null;
      _clearPreview();
    }
    return status;
  }

  Future<void> _requirePending(int epoch, String submissionId) async {
    final status = await poll();
    _check(epoch);
    if (status.state != 'pending' || status.submissionId != submissionId) {
      throw StateError('phone_import_submission_expired');
    }
  }

  @override
  Future<PhoneImportPreview> preview(
    String submissionId, {
    String kind = 'auto',
  }) async {
    if (_busy) throw StateError('phone_import_busy');
    _busy = true;
    final epoch = _epoch;
    _clearPreview();
    try {
      await _requirePending(epoch, submissionId);
      final revision = bridge.pluginContextRevision;
      final records = <Map<String, String>>[];
      final items = <PhoneImportPreviewItem>[];
      final manifests = <String, Object?>{};
      final ids = <String>{};
      Future<void> fetch(String url, {bool subscription = true}) async {
        _check(epoch);
        final session = _status!.sessionId;
        final result = await bridge.callEntry('', '__pluginPhoneSource', [
          {'version': 1, 'url': url, 'permit': ?_permit, 'sessionId': session},
        ]) as Map;
        _check(epoch);
        final source = result['source'] as String;
        // Subscription children have independent source budgets, just like
        // ordinary URL imports. The subscription is not one combined script.
        if (utf8.encode(source).length > contract.pluginSourceByteLimit) {
          throw StateError('phone_import_source_size_limit');
        }
        final entries = pluginSubscriptionEntries(source);
        if (entries != null) {
          if (!subscription || entries.isEmpty || entries.length > 20) {
            throw StateError('phone_import_subscription_limit');
          }
          for (final entry in entries) {
            final child = entry is Map
                ? entry['url'] ?? entry['srcUrl']
                : entry;
            if (child is! String) {
              throw StateError('phone_import_invalid_child');
            }
            await fetch(
              Uri.parse(url).resolve(child).toString(),
              subscription: false,
            );
          }
          return;
        }
        final uri = Uri.parse(url);
        final record = await bridge._preparePluginRecord(
          uri.pathSegments.lastOrNull ?? 'plugin.js',
          source,
          srcUrl: url,
          kind: kind,
          expectedId: bridge._installed
              .where((row) => row['srcUrl'] == url)
              .firstOrNull?['id'],
          workspacePermit: _permit,
          acquirePermit: false,
          phoneSessionId: session,
        );
        _check(epoch);
        if (!ids.add(record['id']!)) {
          throw StateError('phone_import_duplicate_package');
        }
        final manifest = contract.PluginManifest.fromJson(
          Map<String, Object?>.from(
            await bridge.callEntry('', '__pluginInspect', [
              {
                'source': record['source'],
                'variables': <String, Object?>{},
                'workspacePermit': ?_permit,
                'phoneSessionId': session,
              },
            ]) as Map,
          ),
        );
        _check(epoch);
        final metadata = PluginCatalogItem._(manifest, '');
        records.add(record);
        manifests[record['id']!] = manifest.toJson();
        items.add(
          PhoneImportPreviewItem(
            name: metadata.displayName,
            author: metadata.author,
            version: metadata.displayVersion,
            kind: metadata.kind,
            format: record['legacyLxId'] == null ? 'v2' : 'lx',
          ),
        );
      }

      await fetch(_pendingUrl!);
      await _requirePending(epoch, submissionId);
      if (revision != bridge.pluginContextRevision) {
        throw StateError('phone_import_registry_changed');
      }
      _records = records;
      _manifests = manifests;
      _previewRevision = revision;
      return _preview = PhoneImportPreview(
        id: '${_status!.sessionId}:$submissionId:$epoch',
        items: List.unmodifiable(items),
      );
    } catch (_) {
      _clearPreview();
      throw StateError('phone_import_preview_failed');
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> install(PhoneImportPreview preview) async {
    if (_busy) throw StateError('phone_import_busy');
    _busy = true;
    final epoch = _epoch;
    try {
      _check(epoch);
      if (!identical(preview, _preview) ||
          _records.isEmpty ||
          _previewRevision != bridge.pluginContextRevision) {
        throw StateError('phone_import_preview_expired');
      }
      await _requirePending(epoch, _status!.submissionId!);
      _check(epoch);
      if (_previewRevision != bridge.pluginContextRevision) {
        throw StateError('phone_import_preview_expired');
      }
      // All children publish in one registry transaction. No second download or
      // source initialization can substitute content after the preview.
      final replacements = {for (final row in _records) row['id']!: row};
      final existing = bridge._installed.map((row) => row['id']).toSet();
      await bridge._commit(
        [
          for (final row in bridge._installed) replacements[row['id']] ?? row,
          for (final row in _records)
            if (!existing.contains(row['id'])) row,
        ],
        workspacePermit: _permit,
        acquirePermit: false,
        activation: {
          'phoneSessionId': _status!.sessionId,
          'phoneManifests': _manifests,
        },
        checkCurrent: () => _check(epoch),
      );
      await bridge._applyPendingLegacyLxSelection(
        _permit,
        phoneSessionId: _status!.sessionId,
        phoneManifests: _manifests,
        checkCurrent: () => _check(epoch),
      );
      await stop();
    } catch (_) {
      throw StateError('phone_import_install_failed');
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> reject(String submissionId) async {
    if (_busy) throw StateError('phone_import_busy');
    final epoch = _epoch;
    _check(epoch);
    final value = await _command('reject', submissionId: submissionId);
    _check(epoch);
    _clearPreview();
    _adopt(value);
  }

  @override
  Future<void> stop() async {
    final session = _status?.sessionId;
    _epoch++;
    _stopped = true;
    _status = null;
    _pendingUrl = null;
    _clearPreview();
    if (session != null) await _command('stop', sessionId: session);
  }
}
