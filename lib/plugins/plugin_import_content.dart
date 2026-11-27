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
    // Let the actual V2 loader report invalid JavaScript or manifest content.
  }
  return null;
}

bool isPluginImportContent(String source) =>
    source.replaceFirst('\uFEFF', '').startsWith('// @baka-provider 2') ||
    pluginSubscriptionEntries(source) != null;
