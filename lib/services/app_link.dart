import '../rust/bridge.dart';

enum AppLinkTarget {
  home,
  library,
  search,
  favorites,
  history,
  settings,
  player,
  queue,
  downloads,
  plugins,
  entity,
  link,
}

typedef AppLinkDecoder = Future<AppLink?> Function(String value);

/// Public links are validated and normalized by the native application contract.
class AppLink {
  const AppLink({
    required this.target,
    this.platform,
    this.kind,
    this.keyword,
    this.entity,
    this.providerId,
    this.url,
  });
  final AppLinkTarget target;
  final String? platform, kind, keyword, providerId, url;
  final Map<String, dynamic>? entity;
  bool get requiresOnline =>
      target == AppLinkTarget.entity ||
      target == AppLinkTarget.link ||
      target == AppLinkTarget.plugins ||
      target == AppLinkTarget.downloads ||
      (target == AppLinkTarget.search &&
          (platform != null || kind != null || keyword != null));

  static Future<AppLink?> decode(String value) async {
    final result = await RustBridge.instance.callEntry('', '__appLink', [
      {'uri': value},
    ]);
    if (result == null) return null;
    final data = (result as Map).cast<String, dynamic>();
    final target = AppLinkTarget.values
        .where((v) => v.name == data['target'])
        .firstOrNull;
    if (target == null) throw const FormatException('Unknown app destination');
    return AppLink(
      target: target,
      platform: data['platform'] as String?,
      kind: data['kind'] as String?,
      keyword: data['keyword'] as String?,
      providerId: data['providerId'] as String?,
      url: data['url'] as String?,
      entity: (data['entity'] as Map?)?.cast<String, dynamic>(),
    );
  }

  /// Strict bare shortcut parser; public parameters always use [decode].
  static AppLink? parse(String value) {
    if (value.length > 8192) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'bakamusic' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.path.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment)
      return null;
    final target = AppLinkTarget.values
        .where((v) => v.name == uri.host)
        .firstOrNull;
    if (target == null ||
        target == AppLinkTarget.entity ||
        target == AppLinkTarget.link)
      return null;
    return AppLink(target: target);
  }
}
