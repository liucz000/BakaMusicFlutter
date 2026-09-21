import 'package:flutter/services.dart';

import 'local_music_session.dart';

/// Android SAF copies one selected audio file into private managed storage.
/// Provider streams are not passed to Rust as filesystem paths.
class AndroidLocalAudioImport {
  static const _channel = MethodChannel('cc.baka.music/local_music');

  /// Cancellation does not register a source or start scanning. A successful
  /// copy followed by a failed scan stays on disk for a later rescan.
  static Future<bool> chooseAndImport(LocalMusicSession session) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'pickAudioCopy',
    );
    if (result == null) return false;
    final directory = result['directory'];
    final grantRef = result['grantRef'];
    if (directory is! String ||
        directory.isEmpty ||
        grantRef != 'android-managed-audio-v1') {
      throw const FormatException('invalid_local_audio_import_response');
    }
    await session.importDirectory(
      label: '导入的音频',
      grantRef: grantRef as String,
      directory: directory,
    );
    return true;
  }
}
