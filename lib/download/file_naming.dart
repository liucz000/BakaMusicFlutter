// Download filename templates. Ported from the Electron implementation named
// in PLAN M6, with the same variables, separator cleanup and UTF-8 byte cap.

import 'package:baka_music/l10n/strings.dart';

import 'dart:convert';

import 'package:characters/characters.dart';

import '../data/model/models.dart';

const defaultDownloadFileTemplate = '{title} - {artist}';
const downloadFileTemplateVariables = <String>{
  'title',
  'artist',
  'album',
  'quality',
  'platform',
  'id',
};

const downloadFileTemplatePresets = <String, String>{
  '歌手 - 标题': '{artist} - {title}',
  '标题 - 歌手': '{title} - {artist}',
  '仅标题': '{title}',
  '歌手 - 专辑 - 标题': '{artist} - {album} - {title}',
  '标题 - 歌手 - 音质': '{title} - {artist} - {quality}',
};

class FileTemplateValidation {
  const FileTemplateValidation({required this.valid, this.error});
  final bool valid;
  final String? error;
}

FileTemplateValidation validateDownloadFileTemplate(String template) {
  final value = template.trim();
  if (value.isEmpty) {
    return FileTemplateValidation(valid: false, error: tr("模板不能为空"));
  }
  if (!downloadFileTemplateVariables.any((name) => value.contains('{$name}'))) {
    return FileTemplateValidation(
      valid: false,
      error: tr("模板至少需要一个变量，例如 {title}"),
    );
  }
  final literal = value.replaceAll(RegExp(r'\{[a-zA-Z]+\}'), '');
  if (RegExp(r'[/|\\?*"<>:]').hasMatch(literal)) {
    return FileTemplateValidation(valid: false, error: tr("模板固定文字含文件名保留字符"));
  }
  return const FileTemplateValidation(valid: true);
}

String formatDownloadFileName({
  required String template,
  required Track track,
  String quality = '',
  String? providerName,
  int maxCharacters = 200,
  int maxUtf8Bytes = 200,
}) {
  final values = <String, String>{
    'title': track.title.trim().isEmpty ? 'Unknown' : track.title.trim(),
    'artist': track.artists.where((value) => value.trim().isNotEmpty).join('、'),
    'album': track.album?.trim() ?? '',
    'quality': quality.trim(),
    'platform': providerName?.trim().isNotEmpty == true
        ? providerName!.trim()
        : track.isLocal
        ? tr('本地音乐')
        : tr('音乐插件'),
    'id': track.id?.toString() ?? '',
  };
  if (values['artist']!.isEmpty) values['artist'] = 'Unknown';

  var result = template.trim();
  for (final entry in values.entries) {
    result = result.replaceAll('{${entry.key}}', entry.value);
  }
  result = result
      .replaceAll(RegExp(r'\{[a-zA-Z]+\}'), '')
      .replaceAllMapped(
        RegExp(r'(\s*-\s*){2,}'),
        (match) => match.group(0)!.contains(RegExp(r'\s')) ? ' - ' : '-',
      )
      .replaceAll(RegExp(r'(\s*_\s*){2,}'), '_')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .replaceAll(RegExp(r'^[-_\s]+|[-_\s]+$'), '')
      .replaceAll(RegExp(r'[/|\\?*"<>:]'), '_')
      .trim();
  if (result.isEmpty) {
    result = '${values['artist']} - ${values['title']}';
  }

  final buffer = StringBuffer();
  var characters = 0;
  var bytes = 0;
  for (final grapheme in result.characters) {
    final nextBytes = utf8.encode(grapheme).length;
    if (characters + 1 > maxCharacters || bytes + nextBytes > maxUtf8Bytes) {
      break;
    }
    buffer.write(grapheme);
    characters++;
    bytes += nextBytes;
  }
  final truncated = buffer.toString().trim();
  return truncated.isEmpty ? 'Unknown' : truncated;
}

String previewDownloadFileName(String template) {
  return formatDownloadFileName(
    template: template,
    quality: '320k',
    providerName: tr('音乐插件'),
    track: Track(
      providerId: 'qq',
      id: '204422126',
      title: '烟火里的尘埃',
      artists: const ['郁欢'],
      album: '烟火里的尘埃',
    ),
  );
}
