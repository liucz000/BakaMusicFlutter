/// Application policy for public V2 providers that support external resolvers.
/// Protocol compatibility alone does not identify a public provider package.
final _publicProviderPattern = RegExp(r'^cc\.baka\.([a-z][a-z0-9-]*)$');

String? publicProviderSeries(String providerId) =>
    _publicProviderPattern.firstMatch(providerId)?.group(1);

bool supportsPublicResolverBinding({
  required String providerId,
  required String? sourceId,
  required Iterable<String> capabilities,
}) =>
    publicProviderSeries(providerId) != null &&
    sourceId != null &&
    capabilities.contains('media.prepare');
