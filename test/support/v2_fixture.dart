import 'dart:convert';

/// Produces a real V2 source; handlers use the production request/SDK contract.
String v2Fixture({
  required String id,
  required List<String> capabilities,
  required String handlers,
  String name = 'Fixture',
  String prelude = '',
  Map<String, Object?> metadata = const {},
}) =>
    '''// @baka-provider 2
$prelude
module.exports = {
  manifest: ${jsonEncode({'apiVersion': 2, 'id': id, 'kind': 'provider', 'sourceId': 'fixture.v1', 'name': name, 'version': '1.0.0', 'author': 'Test fixture', 'capabilities': capabilities, ...metadata})},
  handlers: {$handlers}
};
''';
