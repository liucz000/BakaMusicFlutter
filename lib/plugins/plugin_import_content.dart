import 'dart:convert';

/// Content identifies the document; file names and response MIME types do not.
List<Object?>? pluginSubscriptionEntries(String source) {
  final content = source.replaceFirst('\uFEFF', '').trimLeft();
  if (!content.startsWith('{')) return null;
  try {
    final document = jsonDecode(content);
    if (document is Map && document['plugins'] is List) {
      return List<Object?>.from(document['plugins'] as List);
    }
  } on FormatException {
    // Let the native importer report invalid script or manifest content.
  }
  return null;
}

/// Lightweight inbox classification only. Rust validates and initializes scripts.
/// Keep the historical LX hints so shared/open-in scripts reach confirmation;
/// obfuscated sources can still use the panel's explicit LX import option.
bool isPluginImportContent(String source) {
  final content = source.replaceFirst('\uFEFF', '').trimLeft();
  return content.startsWith('// @baka-provider 2') ||
      pluginSubscriptionEntries(content) != null ||
      const [
        'lx.',
        'window.lx',
        'globalThis.lx',
        'EVENT_NAMES',
        'currentScriptInfo',
      ].any(content.contains);
}
