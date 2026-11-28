import '../data/model/models.dart';
import '../l10n/strings.dart';
import '../rust/bridge.dart';
import 'plugin_binding_policy.dart';

/// Resolve presentation without activating a disabled plugin or changing owners.
/// Missing metadata must never turn a package ID into a user-facing label.
String pluginDisplayName(String providerId, {String? fallbackName}) {
  if (RustBridge.isReady) {
    return RustBridge.instance.pluginDisplayName(
      providerId,
      fallbackName: fallbackName,
    );
  }
  if (providerId == Track.localProviderId) return tr('本地音乐');
  if (fallbackName != null &&
      fallbackName.trim().isNotEmpty &&
      fallbackName.trim() != providerId) {
    return fallbackName;
  }
  return tr('音乐插件');
}

/// Protocols identify compatibility, while the installed providers supply names.
/// Several providers can share a protocol; keep each distinct display name.
List<String> pluginSourceDisplayNames(PluginCatalogItem plugin) {
  if (plugin.kind == 'provider') return [plugin.displayName];
  final names = <String>{};
  if (RustBridge.isReady) {
    final bridge = RustBridge.instance;
    for (final row in bridge.installedPlugins) {
      final provider = bridge.installedPluginInfo(row['id']!);
      if (provider != null &&
          provider.kind == 'provider' &&
          plugin.sources.contains(provider.sourceId)) {
        names.add(provider.displayName);
      }
    }
  }
  return names.isEmpty ? [tr('音乐插件')] : names.toList();
}

/// Compatibility captions use main-series codes rather than mutable names.
/// Read disabled installations too, and admit future public series dynamically.
List<String> pluginSourceDisplayCodes(PluginCatalogItem resolver) {
  if (!RustBridge.isReady) return const [];
  final bridge = RustBridge.instance;
  final codes = <String>{};
  for (final source in resolver.sources) {
    for (final row in bridge.installedPlugins) {
      final provider = bridge.installedPluginInfo(row['id']!);
      if (provider?.supportsResolverBinding == true &&
          provider!.sourceId == source) {
        codes.add(publicProviderSeries(provider.id)!.toUpperCase());
      }
    }
  }
  return codes.toList();
}
