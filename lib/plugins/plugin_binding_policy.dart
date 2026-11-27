/// Application policy for the public V2 providers that support LX resolvers.
/// Protocol compatibility alone does not identify a public provider package.
const publicResolverProviderIds = <String>{
  'cc.baka.am',
  'cc.baka.wy',
  'cc.baka.qq',
  'cc.baka.kg',
  'cc.baka.kw',
  'cc.baka.mg',
  'cc.baka.bilibili',
};

bool supportsPublicResolverBinding({
  required String providerId,
  required String? sourceId,
  required Iterable<String> capabilities,
}) =>
    publicResolverProviderIds.contains(providerId) &&
    sourceId == '${providerId.split('.').last}.v1' &&
    capabilities.contains('media.prepare');
