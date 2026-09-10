import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// KRC lyric decryption for Kugou
/// XOR with key then zlib inflate
const _krcKey = [
  0x40, 0x47, 0x61, 0x77, 0x5e, 0x32, 0x74, 0x47,
  0x51, 0x36, 0x31, 0x2d, 0xce, 0xd2, 0x6e, 0x69,
];

String? decryptKrc(String base64Content) {
  try {
    final bytes = base64.decode(base64Content);
    if (bytes.length <= 4) return null;
    final xored = Uint8List(bytes.length - 4);
    for (var i = 0; i < xored.length; i++) {
      xored[i] = bytes[i + 4] ^ _krcKey[i % 16];
    }
    final decompressed = ZLibDecoder().convert(xored);
    return utf8.decode(decompressed);
  } catch (_) {
    return null;
  }
}
