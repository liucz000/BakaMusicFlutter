import 'catalog.dart';

/// Updated by the UI locale controller. Kept Flutter-free for native adapters
/// and background services; user/provider content is never translated.
String activeLanguage = 'zh-Hans';

final _placeholderPattern = RegExp(r'\{(\d+)\}');

String translate(
  String message,
  String language, [
  List<Object?> args = const [],
]) {
  final template = switch (language) {
    'en' => english[message] ?? message,
    'zh-Hant' => traditionalChinese[message] ?? message,
    _ => message,
  };
  if (!template.contains('{')) return template;
  // One pass: values containing braces must not become replacement templates.
  return template.replaceAllMapped(_placeholderPattern, (match) {
    final index = int.parse(match[1]!);
    return index < args.length ? '${args[index]}' : match[0]!;
  });
}

String tr(String message, [List<Object?> args = const []]) =>
    translate(message, activeLanguage, args);
