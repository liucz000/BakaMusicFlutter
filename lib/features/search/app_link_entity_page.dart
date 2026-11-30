import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/model/models.dart';
import '../../l10n/strings.dart';
import '../../plugins/plugin_contract.dart' show normalizeEntityId;
import '../../rust/bridge.dart';
import '../../services/app_link.dart';
import '../../services/player_service.dart';
import '../../services/plugin_discovery.dart';
import '../../services/workspace_application.dart';
import '../../services/workspace_page_requests.dart';
import '../../widgets/music_track_tile.dart';
import '../../widgets/track_actions.dart';
import '../collections/collection_page.dart';

/// Opens one provider-owned reference without importing a collection or playing.
class AppLinkEntityPage extends StatefulWidget {
  const AppLinkEntityPage({super.key, required this.link});
  final AppLink link;
  @override
  State<AppLinkEntityPage> createState() => _AppLinkEntityPageState();
}

class _AppLinkEntityPageState extends State<AppLinkEntityPage> {
  final _bridge = RustBridge.instance;
  late final WorkspacePageRequests _requests;
  Map<String, dynamic>? _entity;
  String? _error;
  int _generation = 0;
  bool _loading = false;
  bool get _actionable =>
      mounted &&
      _requests.active &&
      (ModalRoute.of(context)?.isCurrent ?? true) &&
      _entity != null;

  @override
  void initState() {
    super.initState();
    _requests = WorkspacePageRequests(
      bridge: _bridge,
      runtime: WorkspaceApplication.current?.runtime,
      onChanged: (_) => _retire(),
    );
    _bridge.catalogRevision.addListener(_retire);
    unawaited(_load());
  }

  void _retire() {
    _generation++;
    if (mounted)
      setState(() {
        _entity = null;
        _loading = false;
        _error = tr('音乐来源已变更，请重试。');
      });
  }

  Map<String, dynamic> _validate(Object? value, String providerId) {
    if (value is! Map) throw const FormatException('Missing entity');
    final entity = value.cast<String, dynamic>();
    final kind = entity['kind'] ?? entity['type'];
    if ((entity.containsKey('providerId') &&
            entity['providerId'] != providerId) ||
        (entity.containsKey('platform') && entity['platform'] != providerId) ||
        !const {'music', 'album', 'artist', 'sheet', 'chart'}.contains(kind) ||
        (entity.containsKey('type') && entity['type'] != kind)) {
      throw const FormatException('Invalid entity ownership or type');
    }
    final id = normalizeEntityId(entity['id']);
    final plugin = _bridge.pluginFor(providerId);
    final supported = kind == 'music'
        ? plugin?.capabilities.any(
                const {
                  'media.prepare',
                  'media.resolve',
                  'entities.get',
                }.contains,
              ) ==
              true
        : plugin?.capabilities.contains('collections.members') == true;
    if (plugin?.kind != 'provider' || !supported) {
      throw StateError('provider_unavailable');
    }
    return {
      ...entity,
      'providerId': providerId,
      'kind': kind,
      'id': id,
      'type': kind,
    };
  }

  Future<void> _load() async {
    final request = _requests.capture();
    if (request == null) return;
    final gen = ++_generation;
    final catalog = _bridge.catalogRevision.value;
    setState(() {
      _loading = true;
      _error = null;
      _entity = null;
    });
    try {
      final link = widget.link;
      final providerId =
          link.providerId ?? link.entity?['providerId'] as String?;
      if (providerId == null) throw const FormatException('Missing provider');
      Object? entity = link.entity;
      if (link.target == AppLinkTarget.link) {
        final permit = await request.permit();
        if (!mounted || !request.current || gen != _generation) return;
        final result = await _bridge.callProviderCapability(
          providerId,
          'links.resolve',
          {'url': link.url},
          workspacePermit: permit,
        );
        if (!mounted ||
            !request.current ||
            gen != _generation ||
            catalog != _bridge.catalogRevision.value)
          return;
        entity = result;
      }
      var validated = _validate(entity, providerId);
      if (validated['kind'] == 'music' &&
          _bridge
              .pluginFor(providerId)!
              .capabilities
              .contains('entities.get')) {
        final permit = await request.permit();
        if (!mounted || !request.current || gen != _generation) return;
        final metadata = await _bridge.callProviderCapability(
          providerId,
          'entities.get',
          {'entity': validated},
          workspacePermit: permit,
        );
        if (!mounted ||
            !request.current ||
            gen != _generation ||
            catalog != _bridge.catalogRevision.value)
          return;
        if (metadata is Map) {
          // Enrichment cannot replace the reference or discard share authorization.
          for (final key in ['providerId', 'platform', 'kind', 'type', 'id']) {
            if (metadata.containsKey(key) &&
                metadata[key] !=
                    (key == 'platform' ? providerId : validated[key])) {
              throw const FormatException('Conflicting entity metadata');
            }
          }
          validated = {...validated, ...metadata.cast<String, dynamic>()};
        }
      }
      if (!mounted ||
          !request.current ||
          gen != _generation ||
          catalog != _bridge.catalogRevision.value)
        return;
      setState(() => _entity = validated);
    } catch (_) {
      if (mounted && request.current && gen == _generation)
        setState(() {
          _error = tr('无法打开此音乐链接。请检查音乐插件是否已安装、启用并支持此内容，然后重试。');
        });
    } finally {
      if (mounted && request.current && gen == _generation)
        setState(() => _loading = false);
    }
  }

  Future<void> _play(Track track) async {
    if (!_actionable) return;
    try {
      await PlayerService.instance.playFromList([track]);
    } catch (_) {
      if (mounted) setState(() => _error = tr('播放失败，请检查音乐来源后重试。'));
    }
  }

  @override
  void dispose() {
    _generation++;
    _bridge.catalogRevision.removeListener(_retire);
    _requests.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entity = _entity;
    if (entity != null && entity['kind'] != 'music') {
      return CollectionPage(
        key: ValueKey(_generation),
        entity: MusicEntity(
          providerId: entity['providerId'] as String,
          kind:
              SearchKind.values
                  .where((k) => k.key == entity['kind'])
                  .firstOrNull ??
              SearchKind.sheet,
          raw: entity,
        ),
      );
    }
    final track = entity == null
        ? null
        : Track.fromJson(entity, providerId: entity['providerId'] as String);
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(tr('音乐链接')),
        backgroundColor: Colors.transparent,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  if (_error != null) Text(_error!),
                  if (track != null) ...[
                    MusicTrackTile(
                      track: track,
                      onTap: null,
                      onMore: () {
                        if (_actionable)
                          unawaited(showTrackActions(context, track));
                      },
                    ),
                    FilledButton.icon(
                      onPressed: () => _play(track),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(tr('播放')),
                    ),
                  ],
                  if (track == null)
                    TextButton(onPressed: _load, child: Text(tr('重试'))),
                ],
              ),
            ),
    );
  }
}
