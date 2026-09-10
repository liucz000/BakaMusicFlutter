import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// Netease weapi encryption (AES-CBC + RSA)
/// Mirrors wy.js: getParamsAndEnc()
class WyWeapiCrypto {
  static const _presetKey = '0CoJUm6Qyw8W8jud';
  static const _iv = '0102030405060708';
  static const _publicKey =
      '00e0b509f6259df8642dbc35662901477df22677ec152b5ff68ace615bb7b725152b3ab17a876aea8a5aa76d2e417629ec4ee341f56135fccf695280104e0312ecbda92557c93870114af6c9d05c4f7f0c3685b7a46bee255932575cce10b424d813cfe4875d3e82047b97ddef52741d546b8e289dc6935b3ece0462db0a22b8e7';
  static const _exponent = '010001';

  static Map<String, String> encrypt(String text) {
    final rand = _createKey(16);
    final params = _aesCbc(_aesCbc(text, _presetKey, _iv), rand, _iv);
    final encSecKey = _rsa(rand);
    return {'params': params, 'encSecKey': encSecKey};
  }

  static String _createKey(int length) {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rng = Random.secure();
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)])
        .join();
  }

  static String _aesCbc(String text, String key, String iv) {
    final keyBytes = Uint8List.fromList(utf8.encode(key));
    final ivBytes = Uint8List.fromList(utf8.encode(iv));
    final textBytes = Uint8List.fromList(utf8.encode(text));

    final cipher = CBCBlockCipher(AESEngine())
      ..init(true, ParametersWithIV(KeyParameter(keyBytes), ivBytes));

    final padded = _pkcs7Pad(textBytes, 16);
    final output = Uint8List(padded.length);
    for (var i = 0; i < padded.length; i += 16) {
      cipher.processBlock(padded, i, output, i);
    }
    return base64.encode(output);
  }

  static Uint8List _pkcs7Pad(Uint8List data, int blockSize) {
    final pad = blockSize - (data.length % blockSize);
    return Uint8List.fromList([...data, ...List.filled(pad, pad)]);
  }

  static String _rsa(String text) {
    // Reverse text, convert to hex, modpow
    final reversed = text.split('').reversed.join();
    final hexText = reversed.codeUnits
        .map((c) => c.toRadixString(16).padLeft(2, '0'))
        .join();

    final m = BigInt.parse(hexText, radix: 16);
    final e = BigInt.parse(_exponent, radix: 16);
    final n = BigInt.parse(_publicKey, radix: 16);

    final result = m.modPow(e, n);
    return result.toRadixString(16).padLeft(256, '0');
  }
}

/// Netease eapi encryption (AES-ECB)
/// Mirrors wy.js: eapiEncrypt()
class WyEapiCrypto {
  static const _eapiKey = 'e82ckenh8dichen8';

  static Map<String, String> encrypt(String url, Map<String, dynamic> data) {
    final text = jsonEncode(data);
    final message = 'nobody${url}use${text}md5forencrypt';
    final digest = md5.convert(utf8.encode(message)).toString();
    final raw = '$url-36cd479b6b5-$text-36cd479b6b5-$digest';

    final keyBytes = Uint8List.fromList(utf8.encode(_eapiKey));
    final dataBytes = Uint8List.fromList(utf8.encode(raw));

    final cipher = ECBBlockCipher(AESEngine())
      ..init(true, KeyParameter(keyBytes));

    final padded = _pkcs7Pad(dataBytes, 16);
    final output = Uint8List(padded.length);
    for (var i = 0; i < padded.length; i += 16) {
      cipher.processBlock(padded, i, output, i);
    }

    // Return as uppercase hex
    final hex = output.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return {'params': hex};
  }

  static Uint8List _pkcs7Pad(Uint8List data, int blockSize) {
    final pad = blockSize - (data.length % blockSize);
    return Uint8List.fromList([...data, ...List.filled(pad, pad)]);
  }
}
