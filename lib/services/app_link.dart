enum AppLinkTarget { search, favorites, history, settings }

/// Internal launcher navigation. Public deep links have a separate contract.
class AppLink {
  const AppLink({required this.target});

  final AppLinkTarget target;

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
    return target == null ? null : AppLink(target: target);
  }
}
