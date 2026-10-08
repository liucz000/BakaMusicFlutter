import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

/// Valid audio with synthetic tags; generated in a test-owned original folder.
Future<List<int>> localTaggedFlac() async {
  final original = await File(
    'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
  ).readAsBytes();
  var cursor = 4;
  final blocks = <List<int>>[];
  while (true) {
    final header = original[cursor];
    final size =
        (original[cursor + 1] << 16) |
        (original[cursor + 2] << 8) |
        original[cursor + 3];
    if ((header & 127) != 4) {
      blocks.add([
        header & 127,
        ...original.sublist(cursor + 1, cursor + 4 + size),
      ]);
    }
    cursor += 4 + size;
    if (header & 128 != 0) break;
  }
  List<int> number(int n) =>
      (ByteData(4)..setUint32(0, n, Endian.little)).buffer.asUint8List();
  final tags = [
    'TITLE=Fixture title',
    'ARTIST=Fixture artist',
    'ALBUM=Fixture album',
    'ALBUMARTIST=Fixture artist',
  ];
  final comments = <int>[
    ...number(4),
    ...ascii.encode('Baka'),
    ...number(tags.length),
  ];
  for (final tag in tags) {
    final bytes = utf8.encode(tag);
    comments.addAll([...number(bytes.length), ...bytes]);
  }
  blocks.add([
    0x84,
    (comments.length >> 16) & 255,
    (comments.length >> 8) & 255,
    comments.length & 255,
    ...comments,
  ]);
  return [
    ...ascii.encode('fLaC'),
    ...blocks.expand((b) => b),
    ...original.sublist(cursor),
  ];
}
