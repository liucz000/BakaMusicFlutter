/// Executable V2 package contract. This does not activate the V2-only runtime.
library;

/// UTF-8 source admission limit, matching the native plugin host.
const pluginSourceByteLimit = 10 * 1024 * 1024;

enum PluginKind { provider, resolver }

const _capabilities = <String>{
  'search',
  'entities.get',
  'collections.get',
  'collections.members',
  'discovery.charts',
  'discovery.chartTags',
  'discovery.playlistTags',
  'discovery.playlists',
  'discovery.hotSearch',
  'discovery.recommendations',
  'discovery.daily',
  'discovery.similar',
  'discovery.searchSuggestions',
  'media.prepare',
  'media.resolve',
  'media.video',
  'media.license',
  'lyrics.get',
  'comments.list',
  'links.resolve',
  'links.share',
  'recognition.identify',
  'auth.login',
  'auth.callback',
  'auth.logout',
  'auth.status',
};
const _resolverCapabilities = {'media.resolve', 'media.video', 'media.license'};
final _packagePattern = RegExp(r'^[a-z][a-z0-9-]*(\.[a-z][a-z0-9-]*)+$');
final _sourcePattern = RegExp(r'^[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*$');
final _versionPattern = RegExp(
  r'^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
  r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
  r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
);

Never _invalid(String message) => throw FormatException(message);

String _string(Object? value, String field, int maximum) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.runes.length > maximum) {
    _invalid('Invalid $field');
  }
  return value;
}

String _identity(Object? value, String field, RegExp pattern, int maximum) {
  final result = _string(value, field, maximum);
  final match = pattern.firstMatch(result);
  if (match == null ||
      match.end != result.length ||
      result.codeUnits.any((unit) => unit > 127)) {
    _invalid('Invalid $field');
  }
  return result;
}

List<String> _uniqueStrings(Object? value, String field) {
  if (value is! List || value.isEmpty) _invalid('$field must be nonempty');
  final result = <String>[];
  final seen = <String>{};
  for (final item in value) {
    if (item is! String || !seen.add(item)) _invalid('Invalid $field');
    result.add(item);
  }
  return List.unmodifiable(result);
}

/// Copies every JSON field, including provider-specific hints and variables.
/// Neither input mutation nor output mutation can change validated identity.
Object? _snapshot(Object? value, [Set<Object>? ancestors]) {
  if (value == null || value is String || value is bool || value is int) {
    return value;
  }
  if (value is double && value.isFinite) return value;
  if (value is! List && value is! Map) _invalid('Metadata must be JSON');
  final path = ancestors ?? Set<Object>.identity();
  if (!path.add(value)) _invalid('Metadata must not contain cycles');
  try {
    if (value is List) {
      return List<Object?>.unmodifiable(
        value.map((item) => _snapshot(item, path)),
      );
    }
    final result = <String, Object?>{};
    for (final entry in (value as Map).entries) {
      if (entry.key is! String) _invalid('JSON object keys must be strings');
      result[entry.key as String] = _snapshot(entry.value, path);
    }
    return Map<String, Object?>.unmodifiable(result);
  } finally {
    path.remove(value);
  }
}

/// Full immutable manifest; no aliases participate in identity lookup.
final class PluginManifest {
  PluginManifest._(this.metadata, this.kind, this.capabilities, this.sources);

  factory PluginManifest.fromJson(Map<String, Object?> json) {
    final snapshot = _snapshot(json) as Map<String, Object?>;
    if (snapshot['apiVersion'] is! num || snapshot['apiVersion'] != 2) {
      _invalid('apiVersion must be 2');
    }
    final data = Map<String, Object?>.unmodifiable({
      ...snapshot,
      'apiVersion': 2,
    });
    for (final alias in ['platform', 'providerId', 'legacyPlatforms']) {
      if (data.containsKey(alias)) _invalid('Obsolete manifest field: $alias');
    }
    final kind = switch (data['kind']) {
      'provider' => PluginKind.provider,
      'resolver' => PluginKind.resolver,
      _ => _invalid('kind must be provider or resolver'),
    };
    _identity(data['id'], 'id', _packagePattern, 128);
    _string(data['name'], 'name', 128);
    _string(data['author'], 'author', 256);
    final version = data['version'];
    final match = version is String
        ? _versionPattern.firstMatch(version)
        : null;
    if (match == null || match.end != (version as String).length) {
      _invalid('Invalid semantic version');
    }
    for (final part in match.group(4)?.split('.') ?? <String>[]) {
      if (RegExp(r'^[0-9]+$').hasMatch(part) &&
          part.length > 1 &&
          part.startsWith('0')) {
        _invalid('Numeric prerelease identifiers cannot have leading zeros');
      }
    }
    final capabilities = _uniqueStrings(data['capabilities'], 'capabilities');
    if (capabilities.any((item) => !_capabilities.contains(item))) {
      _invalid('Unknown capability');
    }
    var sources = const <String>[];
    if (kind == PluginKind.provider) {
      _identity(data['sourceId'], 'sourceId', _sourcePattern, 64);
      if (data.containsKey('sources')) {
        _invalid('Provider cannot declare sources');
      }
    } else {
      if (data.containsKey('sourceId')) {
        _invalid('Resolver cannot declare sourceId');
      }
      sources = _uniqueStrings(data['sources'], 'sources');
      for (final source in sources) {
        _identity(source, 'sources', _sourcePattern, 64);
      }
      if (!capabilities.contains('media.resolve') ||
          capabilities.any((item) => !_resolverCapabilities.contains(item))) {
        _invalid('Invalid resolver capabilities');
      }
    }
    return PluginManifest._(data, kind, capabilities, sources);
  }

  final Map<String, Object?> metadata;
  final PluginKind kind;
  final List<String> capabilities;
  final List<String> sources;
  int get apiVersion => 2;
  String get id => metadata['id']! as String;
  String get name => metadata['name']! as String;
  String get author => metadata['author']! as String;
  String get version => metadata['version']! as String;
  String? get sourceId => metadata['sourceId'] as String?;
  Map<String, Object?> toJson() => metadata;
}

/// A registry entry supplies availability independently of immutable metadata.
final class PluginPackage {
  const PluginPackage({required this.manifest, required this.enabled});
  final PluginManifest manifest;
  final bool enabled;
}

/// An explicit selection, validated against the current registry on every use.
final class ResolverBinding {
  ResolverBinding._(this.providerId, this.resolverId);

  factory ResolverBinding.fromJson(Map<String, Object?> json) {
    if (json.keys.any((key) => key != 'providerId' && key != 'resolverId')) {
      _invalid('Unknown binding field');
    }
    return ResolverBinding._(
      _identity(json['providerId'], 'providerId', _packagePattern, 128),
      _identity(json['resolverId'], 'resolverId', _packagePattern, 128),
    );
  }

  final String providerId;
  final String resolverId;

  void validate(Iterable<PluginPackage> packages) {
    final registry = <String, PluginPackage>{};
    for (final package in packages) {
      if (registry.containsKey(package.manifest.id)) {
        _invalid('Duplicate package identity');
      }
      registry[package.manifest.id] = package;
    }
    final provider = registry[providerId];
    final resolver = registry[resolverId];
    if (provider == null || resolver == null) {
      _invalid('Binding package missing');
    }
    if (!provider.enabled || !resolver.enabled) {
      _invalid('Binding package disabled');
    }
    if (provider.manifest.kind != PluginKind.provider ||
        resolver.manifest.kind != PluginKind.resolver) {
      _invalid('Binding package kind mismatch');
    }
    if (!provider.manifest.capabilities.contains('media.prepare')) {
      _invalid('Bound provider must declare media.prepare');
    }
    if (!resolver.manifest.sources.contains(provider.manifest.sourceId)) {
      _invalid('Incompatible resolver source');
    }
  }

  Map<String, Object?> toJson() => {
    'providerId': providerId,
    'resolverId': resolverId,
  };

  @override
  bool operator ==(Object other) =>
      other is ResolverBinding &&
      providerId == other.providerId &&
      resolverId == other.resolverId;
  @override
  int get hashCode => Object.hash(providerId, resolverId);
}

/// Provider ownership excludes mutable display metadata and transport URLs.
/// Canonical JSON identity: integral numbers coalesce, strings stay distinct.
Object normalizeEntityId(Object? id) {
  if (id is String && id.isNotEmpty) return id;
  if (id is num &&
      id.isFinite &&
      id >= -9007199254740991 &&
      id <= 9007199254740991 &&
      id == id.truncateToDouble()) {
    return id.toInt();
  }
  _invalid('id must be a nonempty string or safe JSON integer');
}

final class EntityRef {
  EntityRef._(this.providerId, this.kind, this.id);

  factory EntityRef.fromJson(Map<String, Object?> json) {
    if (json.keys.any(
      (key) => key != 'providerId' && key != 'kind' && key != 'id',
    )) {
      _invalid('Unknown entity reference field');
    }
    final providerId = _identity(
      json['providerId'],
      'providerId',
      _packagePattern,
      128,
    );
    final kind = json['kind'];
    if (!const {
      'music',
      'album',
      'artist',
      'sheet',
      'lyric',
      'chart',
    }.contains(kind)) {
      _invalid('Invalid entity kind');
    }
    final normalizedId = normalizeEntityId(json['id']);
    return EntityRef._(providerId, kind! as String, normalizedId);
  }

  final String providerId;
  final String kind;
  final Object id;
  Map<String, Object?> toJson() => {
    'providerId': providerId,
    'kind': kind,
    'id': id,
  };

  @override
  bool operator ==(Object other) =>
      other is EntityRef &&
      providerId == other.providerId &&
      kind == other.kind &&
      id == other.id &&
      id.runtimeType == other.id.runtimeType;
  @override
  int get hashCode => Object.hash(providerId, kind, id.runtimeType, id);
}
